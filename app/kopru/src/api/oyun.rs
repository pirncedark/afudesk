use super::{afudesk, google};
use crate::frb_generated::StreamSink;
use afudesk_core::oyun::{moonlight, olcum, sunshine, Codec, Cozunurluk, OyunAyar, OyunHata};
use std::net::SocketAddr;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::time::Duration;

#[derive(Clone)]
pub struct OyunBilgi {
    pub moonlight_kurulu: bool,
    pub sunshine_kurulu: bool,
    pub yonetim_portu: Option<u16>,
    pub sunshine_yerel: bool,
    pub sunshine_kimlik_hazir: bool,
    pub kurulum_surumu: String,
    pub sunshine_surum: Option<String>,
    pub servis_calisiyor: Option<bool>,
    pub kodlayicilar: Vec<String>,
}

pub fn moonlight_kurulu() -> bool {
    moonlight::moonlight_bul().is_ok()
}

pub fn oyun_durum() -> anyhow::Result<OyunBilgi> {
    let durum = sunshine::durum().map_err(anyhow::Error::msg)?;
    Ok(OyunBilgi {
        moonlight_kurulu: moonlight_kurulu(),
        sunshine_kurulu: durum.kurulu,
        yonetim_portu: durum.yonetim_portu,
        sunshine_kimlik_hazir: durum.kimlik_hazir,
        sunshine_yerel: durum.yalniz_yerel == Some(true),
        kurulum_surumu: sunshine::SABIT_SURUM.into(),
        sunshine_surum: durum.surum,
        servis_calisiyor: durum.servis_calisiyor,
        kodlayicilar: durum.encoder_adaylari,
    })
}

fn link_local_mi(ip: &std::net::IpAddr) -> bool {
    match ip {
        std::net::IpAddr::V4(a) => a.is_link_local(),
        std::net::IpAddr::V6(a) => a.segments()[0] & 0xffc0 == 0xfe80,
    }
}

/// Gercek LAN (192.168/10) once; WSL/Hyper-V/Docker (172.16/12) ve Tailscale/CGNAT
/// (100.64/10) sanal arayuzleri son siraya.
fn lan_sirasi(ip: std::net::IpAddr) -> u8 {
    let std::net::IpAddr::V4(a) = ip else { return 1 };
    let o = a.octets();
    match (o[0], o[1]) {
        (192, 168) => 0,
        (10, _) => 1,
        (172, 16..=31) => 2,
        (100, 64..=127) => 3,
        _ => 1,
    }
}

/// Adres bu makinenin kendi arayuzuna ait mi (bind yalniz yerel IP'de basarili).
/// Host'un sanal adaptor gecidi (VirtualBox/Docker) izleyicide de ayni olabilir;
/// bu durumda yoklama izleyicinin kendi Sunshine portuna giderdi.
fn yerel_arayuz_mi(ip: &std::net::IpAddr) -> bool {
    std::net::UdpSocket::bind(SocketAddr::new(*ip, 0)).is_ok()
}

/// Uygun adaylar, LAN onceligine gore sirali (gercek LAN once).
fn aday_adresler(adresler: &[String]) -> Vec<std::net::IpAddr> {
    let mut adaylar: Vec<_> = adresler
        .iter()
        .filter_map(|a| a.parse::<SocketAddr>().ok())
        .map(|a| a.ip())
        .filter(|ip| {
            !ip.is_unspecified()
                && !ip.is_loopback()
                && !ip.is_multicast()
                && !link_local_mi(ip)
                && !yerel_arayuz_mi(ip)
        })
        .collect();
    adaylar.sort_by_key(|ip| (afudesk_core::ag::genel_mi(*ip), lan_sirasi(*ip), ip.is_ipv6()));
    adaylar.dedup();
    adaylar
}

fn akis_adresi(adresler: &[String]) -> Option<String> {
    aday_adresler(adresler).first().map(|ip| ip.to_string())
}

/// Adaylari verilen portta kisa sureyle paralel yoklar; ilk yanit vereni dondurur.
async fn ilk_yanit_veren(adaylar: Vec<std::net::IpAddr>, port: u16) -> Option<std::net::IpAddr> {
    let mut yoklamalar = tokio::task::JoinSet::new();
    for ip in adaylar {
        yoklamalar.spawn(async move {
            olcum::tcp_rtt_ms(SocketAddr::new(ip, port), Duration::from_millis(300))
                .await
                .map(|_| ip)
        });
    }
    while let Some(sonuc) = yoklamalar.join_next().await {
        if let Ok(Some(ip)) = sonuc {
            return Some(ip);
        }
    }
    None
}

/// Sunshine portunda ilk yanit veren aday; hicbiri yanit vermezse (host
/// uyuyor/kapali) LAN sirasi yedegi kullanilir.
async fn ulasilabilir_adres(adresler: &[String]) -> Option<String> {
    let adaylar = aday_adresler(adresler);
    let yedek = *adaylar.first()?;
    if adaylar.len() == 1 {
        return Some(yedek.to_string());
    }
    let secilen = ilk_yanit_veren(adaylar, olcum::SUNSHINE_PORT).await;
    Some(secilen.unwrap_or(yedek).to_string())
}

/// Ayni hesapta ayni host icin tek guncel kayit gerekir; birden fazlasi reddedilir.
fn tekil_kayit<'a>(
    liste: &'a [afudesk_core::google_drive::CihazKaydi],
    kimlik: &str,
    sub: &str,
    simdi: i64,
) -> Result<Option<&'a afudesk_core::google_drive::CihazKaydi>, ()> {
    let mut eslesen = liste
        .iter()
        .filter(|k| k.host == kimlik && k.erisim && k.guncel(sub, simdi));
    let ilk = eslesen.next();
    if eslesen.next().is_some() {
        return Err(());
    }
    Ok(ilk)
}

fn hedef_adresi(kimlik: &str) -> Option<String> {
    afudesk::rt().block_on(async {
        // Google oturumu aciksa guncel dizin adresleri bayat yerel kayittan once gelir.
        let guncel = async {
            let g = google::etkin_hesap().await.ok()?;
            let liste = g.dizin.liste().await.ok()?;
            Some(
                tekil_kayit(&liste, kimlik, g.hesap.sub(), afudesk_core::kod::simdi())
                    .map(|k| k.map(|k| k.adresler.clone())),
            )
        }
        .await;
        match guncel {
            // Kayit cakismasi: yanlis cihaza gitmemek icin hedef cozulmez.
            Some(Err(())) => return None,
            Some(Ok(Some(adresler))) => {
                if let Some(adres) = ulasilabilir_adres(&adresler).await {
                    return Some(adres);
                }
            }
            _ => {}
        }
        let adresler = afudesk::kayitlar()
            .izleyiciler
            .iter()
            .find(|k| k.host_kimlik == kimlik)
            .map(|k| k.son_adresler.clone())?;
        ulasilabilir_adres(&adresler).await
    })
}

static MOONLIGHT_ACIK: AtomicBool = AtomicBool::new(false);

/// Ikinci bir Moonlight baslatilmasin diye tek seferlik kilit.
fn kilitle(bayrak: &AtomicBool) -> bool {
    bayrak
        .compare_exchange(false, true, Ordering::SeqCst, Ordering::SeqCst)
        .is_ok()
}

fn baslat(argumanlar: &[String]) -> Option<String> {
    if !kilitle(&MOONLIGHT_ACIK) {
        return Some("Moonlight zaten açık.".into());
    }
    let sonuc = (|| {
        let ikili =
            moonlight::moonlight_bul().map_err(|_| "Moonlight bulunamadı, kurmak için dokun.")?;
        let mut komut = moonlight::komut_olustur(&ikili, argumanlar)
            .map_err(|_| "Oyun açılamadı, cihazı yeniden seç.")?;
        let mut cocuk = komut
            .spawn()
            .map_err(|_| "Moonlight açılamadı, kurulumu kontrol et.")?;
        let bekleme = afudesk::rt().spawn_blocking(move || {
            let durum = cocuk.wait();
            MOONLIGHT_ACIK.store(false, Ordering::SeqCst);
            durum
        });
        afudesk::rt().block_on(async {
            // Argumansiz acilis (eslesme) pencere acik kalir; erken cokme kontrolu kisa tutulur.
            let sure = if argumanlar.is_empty() { 1 } else { 10 };
            match tokio::time::timeout(std::time::Duration::from_secs(sure), bekleme).await {
                Ok(Ok(Ok(durum))) if durum.success() => Ok(()),
                Ok(_) => Err("Moonlight hemen kapandı, bilgisayarla eşleştirmeyi kontrol et."),
                Err(_) => Ok(()),
            }
        })?;
        Ok::<(), &str>(())
    })();
    if sonuc.is_err() {
        MOONLIGHT_ACIK.store(false, Ordering::SeqCst);
    }
    sonuc.err().map(str::to_owned)
}

pub fn oyun_eslesme_ac() -> Option<String> {
    baslat(&[])
}

pub fn oyun_baslat(
    hedef: String,
    genislik: u32,
    yukseklik: u32,
    fps: u32,
    codec: String,
    bitrate_kbps: Option<u32>,
    surround: bool,
    performans_katmani: bool,
) -> Option<String> {
    let codec = match codec.as_str() {
        "auto" => Codec::Auto,
        "h264" => Codec::H264,
        "hevc" => Codec::Hevc,
        "av1" => Codec::Av1,
        _ => return Some("Geçerli bir codec seç.".into()),
    };
    let cozunurluk = match (genislik, yukseklik) {
        (1280, 720) => Cozunurluk::Hd720,
        (1920, 1080) => Cozunurluk::Fhd1080,
        (2560, 1440) => Cozunurluk::Qhd1440,
        (3840, 2160) => Cozunurluk::Uhd4k,
        _ => Cozunurluk::Ozel {
            genislik,
            yukseklik,
        },
    };
    let ayar = OyunAyar {
        cozunurluk,
        fps,
        codec,
        bitrate_kbps,
        surround,
        performans_katmani,
        ..OyunAyar::default()
    };
    if let Err(OyunHata::GecersizGirdi(mesaj)) = ayar.dogrula() {
        return Some(mesaj);
    }
    let Some(adres) = hedef_adresi(&hedef) else {
        return Some("Bilgisayara ulaşılamadı, aynı ağa bağlanıp tekrar dene.".into());
    };
    match moonlight::stream_argumanlari(&adres, "Desktop", &ayar) {
        Ok(arglar) => baslat(&arglar),
        Err(_) => Some("Oyun ayarlarını kontrol edip tekrar dene.".into()),
    }
}

/// Canli olcum ornegi: `rtt_ms` yalniz gercekten olculduyse dolu, olculemezse `None`.
#[derive(Clone)]
pub struct OyunOlcum {
    pub rtt_ms: Option<u32>,
}

/// En yeni olcum oturumu ve o ana dek durdurulan en buyuk oturum (FRB cagrilari sirasiz gelebilir).
static OLCUM_NO: AtomicU64 = AtomicU64::new(0);
static OLCUM_DURDURULAN: AtomicU64 = AtomicU64::new(0);

fn olcum_suruyor(no: u64) -> bool {
    OLCUM_NO.load(Ordering::SeqCst) == no && OLCUM_DURDURULAN.load(Ordering::SeqCst) < no
}

/// Sunshine host portuna TCP baglanti suresini 2 sn'de bir olcer ve akitir.
/// `oturum_no` Dart tarafindan artan sayi olarak verilir.
pub fn oyun_olcum(hedef: String, oturum_no: u32, olaylar: StreamSink<OyunOlcum>) {
    let no = u64::from(oturum_no);
    OLCUM_NO.fetch_max(no, Ordering::SeqCst);
    afudesk::rt().spawn(async move {
        while olcum_suruyor(no) {
            let cozulen = hedef.clone();
            let adres = tokio::task::spawn_blocking(move || hedef_adresi(&cozulen))
                .await
                .ok()
                .flatten()
                .and_then(|a| a.parse().ok());
            let Some(adres) = adres else {
                // Hedef cozulemedi: "olculemedi" bildir, 5 sn sonra tekrar coz.
                if olaylar.add(OyunOlcum { rtt_ms: None }).is_err() {
                    return;
                }
                tokio::time::sleep(Duration::from_secs(5)).await;
                continue;
            };
            let mut basarisiz = 0;
            while olcum_suruyor(no) {
                let hedef = SocketAddr::new(adres, olcum::SUNSHINE_PORT);
                let rtt_ms = olcum::tcp_rtt_ms(hedef, Duration::from_secs(1)).await;
                if olaylar.add(OyunOlcum { rtt_ms }).is_err() {
                    return;
                }
                // Art arda 3 basarisiz olcumde adresi bastan coz (baglanti/IP degismis olabilir).
                basarisiz = if rtt_ms.is_none() { basarisiz + 1 } else { 0 };
                if basarisiz >= 3 {
                    break;
                }
                tokio::time::sleep(Duration::from_secs(2)).await;
            }
        }
    });
}

/// Yalniz verilen oturumu (ve eskilerini) durdurur; daha yeni oturuma dokunmaz.
pub fn oyun_olcum_durdur(oturum_no: u32) {
    OLCUM_DURDURULAN.fetch_max(u64::from(oturum_no), Ordering::SeqCst);
}

pub fn sunshine_kur() -> anyhow::Result<()> {
    sunshine::kur().map_err(anyhow::Error::msg)
}

pub fn sunshine_baslat() -> anyhow::Result<()> {
    sunshine::baslat().map_err(anyhow::Error::msg)
}

pub fn sunshine_pin(
    pin: String,
    cihaz: String,
) -> Option<String> {
    afudesk::rt()
        .block_on(sunshine::pin_eslestir(&pin, &cihaz))
        .err()
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn izleyicinin_kendi_arayuz_adresi_aday_olmaz() {
        // Yonlendirme tablosundan bu makinenin gercek bir yerel IP'sini bul.
        let Some(yerel) = std::net::UdpSocket::bind("0.0.0.0:0")
            .and_then(|s| s.connect("192.0.2.1:9").map(|_| s))
            .and_then(|s| s.local_addr())
            .ok()
            .map(|a| a.ip())
            .filter(|ip| !ip.is_loopback() && !ip.is_unspecified())
        else {
            return; // agsiz ortam
        };
        assert!(yerel_arayuz_mi(&yerel));
        assert!(!yerel_arayuz_mi(&"203.0.113.77".parse().unwrap()));
        let adresler = [format!("{yerel}:4753"), "203.0.113.77:4753".to_string()];
        assert_eq!(aday_adresler(&adresler), vec!["203.0.113.77".parse::<std::net::IpAddr>().unwrap()]);
    }
    #[test]
    fn oyun_hedefi_kayitli_yerel_adresi_portsuz_kullanir() {
        let adresler = [
            "https://relay.example",
            "127.0.0.1:80",
            "8.8.8.8:1",
            "192.168.1.24:4753",
        ]
        .map(String::from);
        assert_eq!(akis_adresi(&adresler).as_deref(), Some("192.168.1.24"));
    }

    #[test]
    fn akis_adresi_link_local_adresleri_eler() {
        let adresler = ["169.254.3.4:1", "[fe80::1]:1", "10.0.0.5:1"].map(String::from);
        assert_eq!(akis_adresi(&adresler).as_deref(), Some("10.0.0.5"));
        let yalniz = ["169.254.3.4:1", "[fe80::1]:1"].map(String::from);
        assert_eq!(akis_adresi(&yalniz), None);
    }

    #[test]
    fn akis_adresi_gercek_lan_sanal_arayuzlerden_once() {
        let adresler = ["100.64.1.2:1", "172.20.0.1:1", "192.168.1.24:1"].map(String::from);
        assert_eq!(akis_adresi(&adresler).as_deref(), Some("192.168.1.24"));
        let sanal = ["100.64.1.2:1", "172.20.0.1:1"].map(String::from);
        assert_eq!(akis_adresi(&sanal).as_deref(), Some("172.20.0.1"));
    }

    fn kayit(host: &str, izleyici: &str) -> afudesk_core::google_drive::CihazKaydi {
        afudesk_core::google_drive::CihazKaydi {
            v: 1,
            sub: "hesap".into(),
            host: host.into(),
            izleyici: izleyici.into(),
            ad: "PC".into(),
            platform: "windows".into(),
            adresler: vec![],
            relaylar: vec![],
            son_gorulme: 1000,
            erisim: true,
        }
    }

    #[test]
    fn birden_fazla_guncel_kayit_reddedilir() {
        let tek = [kayit("h", "i1"), kayit("baska", "i2")];
        assert!(matches!(tekil_kayit(&tek, "h", "hesap", 1000), Ok(Some(_))));
        assert!(matches!(tekil_kayit(&tek, "yok", "hesap", 1000), Ok(None)));
        let cift = [kayit("h", "i1"), kayit("h", "i2")];
        assert!(tekil_kayit(&cift, "h", "hesap", 1000).is_err());
        // Eski (guncel olmayan) ikinci kayit cakisma sayilmaz.
        let mut eski = kayit("h", "i2");
        eski.son_gorulme = 0;
        assert!(matches!(
            tekil_kayit(&[kayit("h", "i1"), eski], "h", "hesap", 1_000_000),
            Ok(None)
        ));
    }

    #[tokio::test]
    async fn ulasilabilir_adres_yanit_vereni_secer_yoksa_lan_sirasina_doner() {
        // Sunshine portu bu testte kapali: yedek (gercek LAN) secilir.
        let adresler = ["192.168.56.1:1", "10.0.0.5:1"].map(String::from);
        let yedek = akis_adresi(&adresler);
        assert_eq!(ulasilabilir_adres(&adresler).await, yedek);
        assert_eq!(ulasilabilir_adres(&[]).await, None);
    }

    #[tokio::test]
    async fn ilk_yanit_veren_siralamada_geride_olsa_bile_secilir() {
        let dinleyici = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let port = dinleyici.local_addr().unwrap().port();
        let erisilemez: std::net::IpAddr = "192.0.2.1".parse().unwrap();
        let yanit: std::net::IpAddr = "127.0.0.1".parse().unwrap();
        assert_eq!(ilk_yanit_veren(vec![erisilemez, yanit], port).await, Some(yanit));
        assert_eq!(ilk_yanit_veren(vec![erisilemez], port).await, None);
    }

    #[test]
    fn olcum_durdur_yalniz_eslesen_oturumu_kapatir() {
        // Sirasiz gelen: yeni oturum (9) basladi, eski oturumun (8) durdur'u sonra geldi.
        OLCUM_NO.fetch_max(9, Ordering::SeqCst);
        oyun_olcum_durdur(8);
        assert!(olcum_suruyor(9));
        oyun_olcum_durdur(9);
        assert!(!olcum_suruyor(9));
    }

    #[test]
    fn moonlight_kilidi_ikinci_baslatmayi_engeller() {
        let bayrak = AtomicBool::new(false);
        assert!(kilitle(&bayrak));
        assert!(!kilitle(&bayrak));
        bayrak.store(false, Ordering::SeqCst);
        assert!(kilitle(&bayrak));
    }
}

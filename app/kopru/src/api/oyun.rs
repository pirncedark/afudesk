use super::{afudesk, google};
use afudesk_core::oyun::{moonlight, sunshine, Codec, Cozunurluk, OyunAyar, OyunHata};
use std::net::SocketAddr;

#[derive(Clone)]
pub struct OyunBilgi {
    pub moonlight_kurulu: bool,
    pub sunshine_kurulu: bool,
    pub yonetim_portu: Option<u16>,
    pub sunshine_yerel: bool,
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
        sunshine_yerel: durum.yalniz_yerel == Some(true),
        sunshine_surum: durum.surum,
        servis_calisiyor: durum.servis_calisiyor,
        kodlayicilar: durum.encoder_adaylari,
    })
}

fn akis_adresi(adresler: &[String]) -> Option<String> {
    adresler
        .iter()
        .filter_map(|a| a.parse::<SocketAddr>().ok())
        .map(|a| a.ip())
        .filter(|ip| !ip.is_unspecified() && !ip.is_loopback() && !ip.is_multicast())
        .min_by_key(|ip| (afudesk_core::ag::genel_mi(*ip), ip.is_ipv6()))
        .map(|ip| ip.to_string())
}

fn hedef_adresi(kimlik: &str) -> Option<String> {
    if let Some(adres) = afudesk::kayitlar()
        .izleyiciler
        .iter()
        .find(|k| k.host_kimlik == kimlik)
        .and_then(|k| akis_adresi(&k.son_adresler))
    {
        return Some(adres);
    }
    afudesk::rt().block_on(async {
        let g = google::etkin_hesap().await.ok()?;
        let liste = g.dizin.liste().await.ok()?;
        liste
            .iter()
            .find(|k| {
                k.host == kimlik && k.erisim && k.guncel(g.hesap.sub(), afudesk_core::kod::simdi())
            })
            .and_then(|k| akis_adresi(&k.adresler))
    })
}

fn baslat(argumanlar: &[String]) -> Option<String> {
    let sonuc = (|| {
        let ikili =
            moonlight::moonlight_bul().map_err(|_| "Moonlight bulunamadı, kurmak için dokun.")?;
        let mut komut = moonlight::komut_olustur(&ikili, argumanlar)
            .map_err(|_| "Oyun açılamadı, cihazı yeniden seç.")?;
        let mut cocuk = komut
            .spawn()
            .map_err(|_| "Moonlight açılamadı, kurulumu kontrol et.")?;
        let bekleme = afudesk::rt().spawn_blocking(move || cocuk.wait());
        afudesk::rt().block_on(async {
            match tokio::time::timeout(std::time::Duration::from_secs(10), bekleme).await {
                Ok(Ok(Ok(durum))) if durum.success() => Ok(()),
                Ok(_) => Err("Moonlight hemen kapandı, bilgisayarla eşleştirmeyi kontrol et."),
                Err(_) => Ok(()),
            }
        })?;
        Ok::<(), &str>(())
    })();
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

pub fn sunshine_pin(
    kullanici: String,
    parola: String,
    pin: String,
    cihaz: String,
) -> Option<String> {
    afudesk::rt()
        .block_on(sunshine::pin_eslestir(&kullanici, &parola, &pin, &cihaz))
        .err()
}

#[cfg(test)]
mod tests {
    use super::*;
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
}

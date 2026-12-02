//! Bağlantı veren taraf. iroh uç noktası açar (doğrudan + NAT delme + relay yedeği),
//! kodu üretir, gelen isteği kullanıcı onayına sunar, onaylanırsa ekranı yayınlar ve
//! (izin varsa) girdiyi uygular, panoyu karşı tarafla paylaşır. Bağlantı istemeden
//! koparsa aynı izleyici `DEVAM_SURESI` içinde onay sorulmadan geri dönebilir.
use crate::{
    ag::{self, Baglanti, GonderAkisi, Kurulum},
    dosya,
    goruntu::Kodlayici,
    guvenilen, kimlik,
    kod::{self, Davet},
    pano::{Esitleyici, PANO_ARALIGI},
    platform::Fabrika,
    protokol::{self, Izinler, Kontrol},
};
use anyhow::Result;
use iroh::{Endpoint, EndpointId};
use std::{
    path::{Path, PathBuf},
    sync::{
        atomic::{AtomicBool, AtomicU64, Ordering},
        Arc,
    },
    time::Duration,
};
use tokio::sync::{mpsc, oneshot};

/// Kullanıcı bağlantı isteğine bu sürede yanıt vermezse istek reddedilir.
pub const ONAY_SURESI: Duration = Duration::from_secs(60);
/// İstemeden kopan oturuma izleyicinin onaysız geri dönebileceği süre.
pub const DEVAM_SURESI: Duration = Duration::from_secs(120);
/// Kod üretmeden önce relay'e bağlanmak için beklenen en uzun süre.
const CEVRIMICI_BEKLE: Duration = Duration::from_secs(8);
pub const HEDEF_FPS: u64 = 30;
/// Aynı anda yolda olabilecek kare sayısı; aşılırsa en eski kare iptal edilir.
pub const AZAMI_UCUSTA: usize = 3;
pub const AZAMI_PAROLA_DENEMESI: usize = 3;
/// Uygulama kapanış kodu: "ağ değişti, geri döneceğim" — oturum devam bekler.
pub const KOPUS_KODU: u32 = 2;

/// Yayın ayarı: otomatik kalite döngüsü yazar, kodlayıcı iş parçacığı okur.
struct YayinAyari {
    kalite: std::sync::atomic::AtomicU8,
    fps: std::sync::atomic::AtomicU32,
}

/// Oturum erken döndüğünde veya async görev iptal edildiğinde de yakalamayı bitir.
struct YayinKoruma(Arc<AtomicBool>);

impl Drop for YayinKoruma {
    fn drop(&mut self) {
        self.0.store(true, Ordering::Relaxed);
    }
}

fn terminal_erisimi(kontrol: bool, destek: bool) -> Result<()> {
    anyhow::ensure!(kontrol, "Terminali kullanmak için kontrol izni iste.");
    anyhow::ensure!(
        destek,
        "Terminal bu bilgisayarda kullanılamıyor, masaüstünden devam et."
    );
    Ok(())
}

/// Bu kadar ardışık yakalama hatasında yakalayıcı yeniden oluşturulur.
const YAKALAMA_HATA_ESIGI: u32 = 30;
/// Yeniden oluşturulan yakalayıcı da sürekli hata verirse bu kadar denemeden sonra vazgeçilir.
const YAKALAYICI_YENIDEN_DENEME: u32 = 3;

#[derive(Default)]
struct TerminalYayini {
    oturum: Option<crate::terminal::TerminalOturumu>,
    /// Yalnız son gönderilen kırpılmış karenin koordinatları kullanılır.
    alan: Option<crate::terminal::Alan>,
    ekran: (u32, u32),
    nesil: u64,
    /// Terminal modu seçili: oturum açılamasa/hata verip düşse bile açıkça masaüstüne
    /// dönülene kadar yayın duraklar (masaüstü terminal karesi diye yayınlanmaz).
    secili: bool,
}

/// Yakalama iş parçacığı Arc'ı tutsa da oturum biter bitmez geri yükle.
struct TerminalKoruma(Arc<std::sync::Mutex<TerminalYayini>>);
impl Drop for TerminalKoruma {
    fn drop(&mut self) {
        let mut t = self.0.lock().unwrap_or_else(|e| e.into_inner());
        t.oturum.take();
        t.alan = None;
    }
}

/// Ağ durumuna göre kalite/FPS kararı (saf fonksiyon, test edilir).
/// `iptal`: son ölçüm aralığında yetişmediği için iptal edilen kare sayısı.
pub fn uyarla(kalite: u8, fps: u32, rtt_ms: u32, iptal: u32) -> (u8, u32) {
    if iptal > 0 || rtt_ms > 200 {
        (
            kalite.saturating_sub(10).max(35),
            fps.saturating_sub(5).max(10),
        )
    } else if rtt_ms < 80 {
        ((kalite + 5).min(85), (fps + 5).min(60))
    } else {
        (kalite, fps)
    }
}

#[derive(Debug, Clone, PartialEq)]
pub enum HostOlay {
    Hazir {
        kod: String,
        parola: String,
        adresler: Vec<String>,
        erisim: String,
    },
    Istek {
        ad: String,
        /// Kayıtlı (daha önce eşleşmiş) cihaz, kod olmadan bağlanmak istiyor.
        kayitli: bool,
    },
    Baglandi {
        ad: String,
        izinler: Izinler,
    },
    Koptu {
        sebep: String,
    },
    Hata(String),
    /// Dosya alındı.
    DosyaAlindi {
        ad: String,
        yol: String,
    },
    Uyari(String),
    /// Bağlantı istemeden koptu; izleyicinin geri dönmesi bekleniyor (`DEVAM_SURESI`).
    YenidenBekleniyor,
    /// Oturumda veri taşıyan yol değişti: `yol` "doğrudan" | "relay", `adres` karşı uç.
    Yol {
        yol: String,
        adres: String,
    },
}

pub enum HostKomut {
    Kabul(Izinler),
    Red,
    Kes,
}

pub struct HostAyar {
    pub ad: String,
    /// Modemde UPnP/PCP/NAT-PMP ile port açmayı dene (doğrudan yol şansını artırır).
    pub upnp: bool,
    /// Boşsa rastgele 10 hane.
    pub parola: String,
    /// Testler için: relay yok, kodda yalnız 127.0.0.1 olsun, dışarı istek çıkmasın.
    pub yalniz_yerel: bool,
    /// Alınan dosyaların klasörü; `None` = İndirilenler\AfuDesk.
    pub dosya_klasoru: Option<PathBuf>,
    /// Kalıcı cihaz kimliği ve kayıtlı cihazlar bu klasörde. `None`: her açılışta yeni
    /// kimlik, cihaz kaydı yok (yalnız kodla bağlanılır).
    pub veri_klasoru: Option<PathBuf>,
    /// Kodla bağlantı kabul edilsin mi. Uygulama arka planda yalnız kayıtlı cihazları
    /// dinlerken `false`; "Bağlantı ver" ekranı açılınca `Host::kod_ac(true)`.
    pub kod_acik: bool,
}

pub struct Host {
    pub olaylar: mpsc::Receiver<HostOlay>,
    komut: mpsc::Sender<HostKomut>,
    durdur: Option<oneshot::Sender<()>>,
    kod_acik: Arc<AtomicBool>,
    /// "Bağlantı ver" kapanınca bekleyen kodu hemen geçersiz kılmak için.
    kod_kapandi: Arc<tokio::sync::Notify>,
    /// Her kapanışta artar: hızlı kapat-aç yarışında eski davet bileti geçersiz kalır.
    kod_nesil: Arc<AtomicU64>,
    kimlik: EndpointId,
    endpoint: Endpoint,
    #[cfg(windows)]
    mikrofon_koprusu: Option<crate::sanal_mikrofon::MikrofonKoprusu>,
}

impl Host {
    pub fn google_adresleri(&self) -> (Vec<String>, Vec<String>) {
        let adres = self.endpoint.addr();
        (
            adres.ip_addrs().map(ToString::to_string).collect(),
            adres.relay_urls().map(ToString::to_string).collect(),
        )
    }
    pub async fn komut(&self, k: HostKomut) {
        let _ = self.komut.send(k).await;
    }
    /// Olay alıcısından bağımsız komut göndermek için (arayüz köprüsü).
    pub fn komut_gonderici(&self) -> mpsc::Sender<HostKomut> {
        self.komut.clone()
    }
    pub fn durdur(&mut self) {
        #[cfg(windows)]
        if let Some(mut kopru) = self.mikrofon_koprusu.take() {
            kopru.durdur();
        }
        if let Some(d) = self.durdur.take() {
            let _ = d.send(());
        }
    }
    /// Kodla bağlantıyı aç/kapat (kayıtlı cihazlar her durumda onayla bağlanabilir).
    pub fn kod_ac(&self, acik: bool) {
        self.kod_acik.store(acik, Ordering::SeqCst);
        if !acik {
            // Komut kanalı kullanılmaz: açık oturumu ya da bekleyen onayı kesmemeli.
            self.kod_nesil.fetch_add(1, Ordering::SeqCst);
            self.kod_kapandi.notify_one();
        }
    }
    /// Bu host'un cihaz kimliği (kalıcı `veri_klasoru` verildiyse her açılışta aynı).
    pub fn kimlik(&self) -> String {
        ag::kimlik_metni(self.kimlik)
    }
}

impl Drop for Host {
    fn drop(&mut self) {
        self.durdur();
    }
}

pub async fn baslat(ayar: HostAyar, fabrika: Arc<dyn Fabrika>) -> Result<Host> {
    #[cfg(windows)]
    let geri_yukle = crate::sanal_mikrofon::baslangicta_geri_yukle;
    #[cfg(not(windows))]
    let geri_yukle = || Ok(());
    let mut host = baslat_geri_yuklemeyle(ayar, fabrika, geri_yukle).await?;
    #[cfg(windows)]
    if tokio::task::spawn_blocking(|| {
        std::thread::Builder::new()
            .name("ses-yokla".into())
            .spawn(crate::sanal_mikrofon::cable_var)
            .ok()
            .and_then(|t| t.join().ok())
            .unwrap_or_else(crate::sanal_mikrofon::cable_var)
    })
    .await
    .unwrap_or(false)
    {
        match crate::sanal_mikrofon::MikrofonKoprusu::baslat() {
            Ok(kopru) => host.mikrofon_koprusu = Some(kopru),
            Err(e) => {
                log::warn!("Mikrofon köprüsü başlatılamadı; host çalışmaya devam ediyor: {e:#}")
            }
        }
    }
    Ok(host)
}

async fn baslat_geri_yuklemeyle(
    ayar: HostAyar,
    fabrika: Arc<dyn Fabrika>,
    geri_yukle: impl FnOnce() -> Result<()> + Send + 'static,
) -> Result<Host> {
    baslat_ayarli(
        ayar,
        fabrika,
        geri_yukle,
        Arc::new(crate::terminal::yeni_terminal),
    )
    .await
}

async fn baslat_ayarli(
    ayar: HostAyar,
    fabrika: Arc<dyn Fabrika>,
    geri_yukle: impl FnOnce() -> Result<()> + Send + 'static,
    yeni_terminal: Arc<dyn Fn() -> Result<u64> + Send + Sync>,
) -> Result<Host> {
    let geri_yukleme = tokio::task::spawn_blocking(geri_yukle)
        .await
        .map_err(anyhow::Error::from)
        .and_then(|sonuc| sonuc);
    let (olay_tx, olaylar) = mpsc::channel(32);
    if let Err(e) = geri_yukleme {
        log::warn!("Önceki mikrofon geri yüklenemedi: {e:#}");
        let _ = olay_tx
            .send(HostOlay::Uyari(
                "Önceki mikrofon geri yüklenemedi, Ses ayarlarından mikrofonunu seç.".into(),
            ))
            .await;
    }
    let (komut, komut_rx) = mpsc::channel(8);
    let (durdur_tx, durdur_rx) = oneshot::channel();
    let kurulum = if ayar.yalniz_yerel {
        Kurulum::YalnizYerel
    } else {
        Kurulum::ortamdan()
    };
    let gizli = match &ayar.veri_klasoru {
        Some(v) => Some(kimlik::yukle_veya_uret(&v.join(kimlik::HOST_DOSYASI))?.gizli),
        None => None,
    };
    let relaylar = ag::relaylar_ortamdan()?;
    let ep = ag::uc_nokta_kimlikli(kurulum, ayar.upnp, gizli, relaylar.clone()).await?;
    let relaylar = relaylar.unwrap_or_default();
    let kod_acik = Arc::new(AtomicBool::new(ayar.kod_acik));
    let kod_kapandi = Arc::new(tokio::sync::Notify::new());
    let kod_nesil = Arc::new(AtomicU64::new(0));
    let kimlik = ep.id();
    let endpoint = ep.clone();
    tokio::spawn(calis(
        ayar,
        fabrika,
        kurulum,
        relaylar,
        ep,
        olay_tx,
        komut_rx,
        durdur_rx,
        kod_acik.clone(),
        kod_kapandi.clone(),
        kod_nesil.clone(),
        yeni_terminal,
    ));
    Ok(Host {
        olaylar,
        komut,
        durdur: Some(durdur_tx),
        kod_acik,
        kod_kapandi,
        kod_nesil,
        kimlik,
        endpoint,
        #[cfg(windows)]
        mikrofon_koprusu: None,
    })
}

/// Koda yazılacak doğrudan adresler ve relay adresleri.
fn adresleri_topla(
    ep: &Endpoint,
    kurulum: Kurulum,
    relaylar: &[iroh::RelayUrl],
) -> (Vec<String>, Vec<String>) {
    match kurulum {
        Kurulum::YalnizYerel => (
            ep.bound_sockets()
                .iter()
                .filter(|a| a.ip().is_loopback())
                .map(|a| a.to_string())
                .collect(),
            vec![],
        ),
        _ => ag::yayinlanacak(ep, relaylar),
    }
}

pub fn erisim_aciklamasi(internet_yolu_var: bool, yalniz_yerel: bool) -> String {
    if yalniz_yerel {
        "Yalnız bu bilgisayardan.".into()
    } else if internet_yolu_var {
        "İnternetten ulaşılabilir.".into()
    } else {
        "Bu kod yalnız aynı ağda çalışır.".into()
    }
}

fn yalniz_yerel_uyarisi_gerekir(adresler: &[String], relay_ulasildi: bool) -> bool {
    !relay_ulasildi && !genel_adres_var(adresler)
}

fn genel_adres_var(adresler: &[String]) -> bool {
    adresler.iter().any(|adres| {
        adres
            .parse::<std::net::SocketAddr>()
            .ok()
            .is_some_and(|a| ag::genel_mi(a.ip()))
    })
}

fn hatali_bilet_say(denemeler: &mut usize) -> bool {
    *denemeler += 1;
    *denemeler >= AZAMI_PAROLA_DENEMESI
}

fn alt_v_girdileri() -> [protokol::Girdi; 4] {
    [
        protokol::Girdi::Tus { hid: 0, ad: "Alt".into(), basili: true },
        protokol::Girdi::Tus { hid: 0, ad: "v".into(), basili: true },
        protokol::Girdi::Tus { hid: 0, ad: "v".into(), basili: false },
        protokol::Girdi::Tus { hid: 0, ad: "Alt".into(), basili: false },
    ]
}

fn gorsel_alt_v_gonder(
    pano_basarili: bool,
    terminal_secili: bool,
    enjektor: &mut Option<Box<dyn crate::platform::Enjektor>>,
) -> anyhow::Result<()> {
    if !pano_basarili || !terminal_secili { return Ok(()); }
    let enjektor = enjektor.as_mut().ok_or_else(|| anyhow::anyhow!("Tuş denetimi kullanılamıyor."))?;
    for g in alt_v_girdileri() { enjektor.uygula(&g)?; }
    Ok(())
}

#[cfg(test)]
mod guvenlik_testleri {
    use super::*;

    async fn mikrofon_hatasiyla_host_baslat(
        geri_yukle: impl FnOnce() -> Result<()> + Send + 'static,
    ) {
        let mut host = baslat_geri_yuklemeyle(
            HostAyar {
                ad: "Mikrofon kurtarma testi".into(),
                upnp: false,
                parola: "1234567890".into(),
                yalniz_yerel: true,
                dosya_klasoru: None,
                veri_klasoru: None,
                kod_acik: true,
            },
            Arc::new(crate::platform::sahte::SahteFabrika::new(80, 60)),
            geri_yukle,
        )
        .await
        .expect("Mikrofon kurtarma hatası host başlangıcını engellememeli");
        assert_eq!(
            host.olaylar.recv().await,
            Some(HostOlay::Uyari(
                "Önceki mikrofon geri yüklenemedi, Ses ayarlarından mikrofonunu seç.".into()
            ))
        );
        let olay = tokio::time::timeout(Duration::from_secs(10), host.olaylar.recv())
            .await
            .unwrap();
        assert!(matches!(olay, Some(HostOlay::Hazir { .. })), "{olay:?}");
        host.durdur();
    }

    #[tokio::test]
    async fn mikrofon_kurtarma_hatasi_hostu_engellemez() {
        mikrofon_hatasiyla_host_baslat(|| anyhow::bail!("Geçici COM hatası")).await;
    }

    #[tokio::test]
    async fn mikrofon_kurtarma_join_hatasi_hostu_engellemez() {
        mikrofon_hatasiyla_host_baslat(|| panic!("Kurtarma işçisi çöktü")).await;
    }

    struct IzlenenFabrika {
        sahte: crate::platform::sahte::SahteFabrika,
        etkin: Arc<std::sync::atomic::AtomicUsize>,
        birakilan: Arc<std::sync::atomic::AtomicUsize>,
    }

    struct IzlenenYakalayici {
        ic: Box<dyn crate::platform::Yakalayici>,
        etkin: Arc<std::sync::atomic::AtomicUsize>,
        birakilan: Arc<std::sync::atomic::AtomicUsize>,
    }

    impl crate::platform::Yakalayici for IzlenenYakalayici {
        fn yakala(&mut self) -> Result<crate::goruntu::Goruntu> {
            self.ic.yakala()
        }
    }

    impl Drop for IzlenenYakalayici {
        fn drop(&mut self) {
            self.etkin.fetch_sub(1, Ordering::SeqCst);
            self.birakilan.fetch_add(1, Ordering::SeqCst);
        }
    }

    impl Fabrika for IzlenenFabrika {
        fn yakalayici(&self) -> Result<Box<dyn crate::platform::Yakalayici>> {
            let ic = self.sahte.yakalayici()?;
            self.etkin.fetch_add(1, Ordering::SeqCst);
            Ok(Box::new(IzlenenYakalayici {
                ic,
                etkin: self.etkin.clone(),
                birakilan: self.birakilan.clone(),
            }))
        }
        fn enjektor(&self) -> Result<Box<dyn crate::platform::Enjektor>> {
            self.sahte.enjektor()
        }
        fn pano(&self) -> Result<Box<dyn crate::pano::Pano>> {
            self.sahte.pano()
        }
        fn kol_surucusu(&self) -> Result<Box<dyn crate::sanal_kol::KolSurucusu>> {
            self.sahte.kol_surucusu()
        }
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn on_oturum_sonrasinda_yakalayici_birikmez() {
        let etkin = Arc::new(std::sync::atomic::AtomicUsize::new(0));
        let birakilan = Arc::new(std::sync::atomic::AtomicUsize::new(0));
        let fab = Arc::new(IzlenenFabrika {
            sahte: crate::platform::sahte::SahteFabrika::new(80, 60),
            etkin: etkin.clone(),
            birakilan: birakilan.clone(),
        });
        tokio::time::timeout(Duration::from_secs(90), async {
            let mut host = baslat(
                HostAyar {
                    ad: "Kaynak testi".into(),
                    upnp: false,
                    parola: "1234567890".into(),
                    yalniz_yerel: true,
                    dosya_klasoru: None,
                    veri_klasoru: None,
                    kod_acik: true,
                },
                fab,
            )
            .await
            .unwrap();
            let dinleyici = host.endpoint.addr();
            for tur in 1..=3 {
                let kod = loop {
                    if let Some(HostOlay::Hazir { kod, .. }) = host.olaylar.recv().await {
                        break kod;
                    }
                };
                let mut izleyici = crate::izleyici::baglan(&kod, "1234567890", "Sahte telefon")
                    .await
                    .unwrap();
                loop {
                    if let Some(HostOlay::Istek { .. }) = host.olaylar.recv().await {
                        break;
                    }
                }
                host.komut(HostKomut::Kabul(Izinler {
                    kontrol: false,
                    pano: false,
                    dosya: false,
                    oyun_kolu: false,
                }))
                .await;
                loop {
                    if let Some(crate::izleyici::IzleyiciOlay::Kare { .. }) =
                        izleyici.olaylar.recv().await
                    {
                        break;
                    }
                }
                assert_eq!(
                    etkin.load(Ordering::SeqCst),
                    1,
                    "Tur {tur}: tek yakalayıcı olmalı"
                );
                izleyici.kapat();
                while birakilan.load(Ordering::SeqCst) < tur {
                    tokio::time::sleep(Duration::from_millis(10)).await;
                }
                assert_eq!(
                    etkin.load(Ordering::SeqCst),
                    0,
                    "Tur {tur}: yakalayıcı birikti"
                );
                assert_eq!(birakilan.load(Ordering::SeqCst), tur);
                assert_eq!(
                    host.endpoint.addr(),
                    dinleyici,
                    "Tur {tur}: dinleyici değişti"
                );
            }
            host.durdur();
        })
        .await
        .expect("Oturum bittikten sonra yakalayıcı bırakılmadı");
    }

    #[test]
    fn yayin_korumasi_erken_cikista_durdurur() {
        let dur = Arc::new(AtomicBool::new(false));
        {
            let _koruma = YayinKoruma(dur.clone());
            assert!(!dur.load(Ordering::Relaxed));
        }
        assert!(dur.load(Ordering::Relaxed));
    }

    #[test]
    fn terminal_yalniz_kontrol_izni_ve_gercek_fabrika_ile_acilir() {
        assert!(terminal_erisimi(true, true).is_ok());
        assert!(terminal_erisimi(false, true).is_err());
        assert!(terminal_erisimi(true, false).is_err());
        assert!(terminal_erisimi(false, false).is_err());
    }

    #[test]
    fn relay_ve_genel_adres_yoksa_erisim_uyarisi_gerekir() {
        assert!(yalniz_yerel_uyarisi_gerekir(&[], false));
        assert!(!yalniz_yerel_uyarisi_gerekir(&[], true));
        assert!(!yalniz_yerel_uyarisi_gerekir(
            &["8.8.8.8:1234".into()],
            false
        ));
        assert!(yalniz_yerel_uyarisi_gerekir(
            &["192.168.1.3:1234".into()],
            false
        ));
    }

    #[test]
    fn uc_hatali_bilet_kod_dongusunu_yeniler() {
        let mut denemeler = 0;
        assert!(!hatali_bilet_say(&mut denemeler));
        assert!(!hatali_bilet_say(&mut denemeler));
        assert!(hatali_bilet_say(&mut denemeler));
        assert_eq!(denemeler, AZAMI_PAROLA_DENEMESI);
    }

    #[test]
    fn izleyici_yeniden_deneme_jeton_omrunden_kisa() {
        assert!(crate::izleyici::YENIDEN_SURESI <= DEVAM_SURESI);
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn kod_ekrani_kapaninca_yeni_kod_uretilir() {
        let fab = Arc::new(crate::platform::sahte::SahteFabrika::new(80, 60));
        let ayar = HostAyar {
            ad: "Deneme".into(),
            upnp: false,
            parola: "1234567890".into(),
            yalniz_yerel: true,
            dosya_klasoru: None,
            veri_klasoru: None,
            kod_acik: true,
        };
        let mut h = baslat(ayar, fab).await.unwrap();
        let eski_kod = loop {
            if let Some(HostOlay::Hazir { kod, .. }) = h.olaylar.recv().await {
                break kod;
            }
        };
        h.kod_ac(false);
        let yeni_kod = tokio::time::timeout(Duration::from_secs(20), async {
            loop {
                if let Some(HostOlay::Hazir { kod, .. }) = h.olaylar.recv().await {
                    break kod;
                }
            }
        })
        .await
        .unwrap();
        assert_ne!(eski_kod, yeni_kod);
        assert!(!h.olaylar.is_closed());
    }
}

/// İzleyicinin onaysız geri dönebilmesi için saklanan oturum bilgisi.
#[derive(Clone)]
struct DevamBilgisi {
    jeton: String,
    kimlik: EndpointId,
    izinler: Izinler,
    ad: String,
    jeton_omru: Duration,
    /// Kayıtlı cihaz jetonunu doğrulamak için host veri klasörü.
    veri: Option<PathBuf>,
}

/// Kodla ilk kez bağlanan izleyiciye verilecek kayıt bilgisi (veri klasörü varsa).
struct KayitVerisi {
    veri: PathBuf,
    host_ad: String,
    adresler: Vec<String>,
    relaylar: Vec<String>,
}

enum Giris<'a> {
    /// Koddaki tek kullanımlık bilet; kayıtlı cihazlar da bu durumda bağlanabilir.
    Yeni {
        bilet: &'a str,
        kayit: Option<&'a KayitVerisi>,
    },
    Devam(&'a DevamBilgisi),
}

/// Onayı verilen oturumun türü.
#[derive(Clone, Copy, PartialEq, Eq)]
enum Tur {
    Kod,
    Kayitli,
    Google,
    Devam,
}

#[allow(clippy::too_many_arguments)]
async fn calis(
    ayar: HostAyar,
    fabrika: Arc<dyn Fabrika>,
    kurulum: Kurulum,
    relaylar: Vec<iroh::RelayUrl>,
    ep: Endpoint,
    olay: mpsc::Sender<HostOlay>,
    mut komut: mpsc::Receiver<HostKomut>,
    mut durdur: oneshot::Receiver<()>,
    kod_acik: Arc<AtomicBool>,
    kod_kapandi: Arc<tokio::sync::Notify>,
    kod_nesil: Arc<AtomicU64>,
    yeni_terminal: Arc<dyn Fn() -> Result<u64> + Send + Sync>,
) {
    let relay_ulasildi =
        kurulum != Kurulum::YalnizYerel && ag::cevrimici(&ep, CEVRIMICI_BEKLE).await;
    let klasor = ayar
        .dosya_klasoru
        .clone()
        .unwrap_or_else(dosya::varsayilan_klasor);
    let parola = if ayar.parola.trim().is_empty() {
        kod::yeni_parola()
    } else {
        ayar.parola.trim().to_owned()
    };
    let mut devam: Option<DevamBilgisi> = None;

    'kod: loop {
        // Kopan oturum: yeni kod üretmeden önce izleyicinin geri dönmesini bekle.
        if let Some(d) = devam.take() {
            let _ = olay.send(HostOlay::YenidenBekleniyor).await;
            let bitis = tokio::time::Instant::now() + d.jeton_omru;
            let sonuc = loop {
                let gelen = tokio::select! {
                    _ = &mut durdur => break 'kod,
                    _ = tokio::time::sleep_until(bitis) => break None,
                    g = ep.accept() => g,
                };
                let Some(gelen) = gelen else { break 'kod };
                let Ok(Ok(baglanti)) = tokio::time::timeout(Duration::from_secs(10), gelen).await
                else {
                    continue;
                };
                match oturum(
                    &ag::kimlik_metni(ep.id()),
                    &baglanti,
                    Giris::Devam(&d),
                    &fabrika,
                    &klasor,
                    &kod_acik,
                    &olay,
                    &mut komut,
                    &mut durdur,
                    &yeni_terminal,
                )
                .await
                {
                    Oturum::Reddedildi => continue,
                    s => break Some(s),
                }
            };
            match sonuc {
                Some(Oturum::Durdur) => break 'kod,
                Some(Oturum::Koptu(d2)) => {
                    devam = Some(d2);
                    continue 'kod;
                }
                Some(Oturum::Bitti(sebep)) => {
                    let _ = olay.send(HostOlay::Koptu { sebep }).await;
                }
                Some(Oturum::Reddedildi | Oturum::HataliBilet) | None => {
                    let _ = olay
                        .send(HostOlay::Koptu {
                            sebep: "Bağlantı koptu; karşı taraf geri dönmedi.".into(),
                        })
                        .await;
                }
            }
        }

        let (adresler, relaylar_metin) = adresleri_topla(&ep, kurulum, &relaylar);
        if adresler.is_empty() && relaylar_metin.is_empty() {
            let _ = olay
                .send(HostOlay::Hata("Ağ bağlantısı bulunamadı.".into()))
                .await;
            break;
        }
        let bilet_nesli = kod_nesil.load(Ordering::SeqCst);
        let bilet = kod::yeni_bilet();
        let kayit = ayar.veri_klasoru.clone().map(|veri| KayitVerisi {
            veri,
            host_ad: ayar.ad.clone(),
            adresler: adresler.clone(),
            relaylar: relaylar_metin.clone(),
        });
        let davet = Davet {
            v: kod::DAVET_SURUMU,
            ad: ayar.ad.clone(),
            adresler: adresler.clone(),
            parmak_izi: ag::kimlik_metni(ep.id()),
            relaylar: relaylar_metin.clone(),
            bilet: bilet.clone(),
            bitis: kod::simdi() + kod::GECERLILIK_SN,
        };
        let metin = match kod::kodla(&davet, &parola) {
            Ok(k) => k,
            Err(e) => {
                let _ = olay.send(HostOlay::Hata(e.to_string())).await;
                break;
            }
        };
        let _ = olay
            .send(HostOlay::Hazir {
                kod: metin,
                parola: parola.clone(),
                adresler: adresler.clone(),
                erisim: erisim_aciklamasi(
                    relay_ulasildi || genel_adres_var(&adresler),
                    kurulum == Kurulum::YalnizYerel,
                ),
            })
            .await;
        if kurulum != Kurulum::YalnizYerel
            && yalniz_yerel_uyarisi_gerekir(&adresler, relay_ulasildi)
        {
            let _ = olay
                .send(HostOlay::Uyari("Bu kod yalnız aynı ağda çalışır.".into()))
                .await;
        }
        let bitis = tokio::time::Instant::now() + Duration::from_secs(kod::GECERLILIK_SN as u64);
        let mut hatali_denemeler = 0;
        loop {
            let gelen = tokio::select! {
                _ = &mut durdur => break 'kod,
                _ = tokio::time::sleep_until(bitis) => continue 'kod, // süre doldu: yeni kod
                _ = kod_kapandi.notified() => {
                    if kod_nesil.load(Ordering::SeqCst) == bilet_nesli {
                        continue; // bu koddan önceki kapanışın artık izi
                    }
                    continue 'kod; // eski kod artık kabul edilmez
                }
                g = ep.accept() => g,
            };
            let Some(gelen) = gelen else { break 'kod };
            let Ok(Ok(baglanti)) = tokio::time::timeout(Duration::from_secs(10), gelen).await
            else {
                continue;
            };
            if kod_nesil.load(Ordering::SeqCst) != bilet_nesli {
                continue 'kod; // kod ekranı kapanıp açıldı: eski bilet geçersiz
            }
            match oturum(
                &ag::kimlik_metni(ep.id()),
                &baglanti,
                Giris::Yeni {
                    bilet: &bilet,
                    kayit: kayit.as_ref(),
                },
                &fabrika,
                &klasor,
                &kod_acik,
                &olay,
                &mut komut,
                &mut durdur,
                &yeni_terminal,
            )
            .await
            {
                Oturum::HataliBilet => {
                    if hatali_bilet_say(&mut hatali_denemeler) {
                        continue 'kod;
                    }
                    continue;
                }
                Oturum::Reddedildi => continue,
                Oturum::Bitti(sebep) => {
                    let _ = olay.send(HostOlay::Koptu { sebep }).await;
                    continue 'kod; // bilet kullanıldı: yeni kod
                }
                Oturum::Koptu(d) => {
                    devam = Some(d);
                    continue 'kod;
                }
                Oturum::Durdur => break 'kod,
            }
        }
    }
    ep.close().await;
}

enum Oturum {
    Reddedildi,
    HataliBilet,
    Bitti(String),
    /// Bağlantı istemeden koptu; izleyici geri dönebilir.
    Koptu(DevamBilgisi),
    Durdur,
}

/// Bağlantı ağ yüzünden mi koptu (zaman aşımı, sıfırlama) yoksa karşı taraf mı kapattı?
/// Karşı taraf `KOPUS_KODU` ile kapattıysa ("ağ değişti, döneceğim") da istemsiz sayılır.
pub(crate) fn istemsiz_kopus(c: &Baglanti) -> bool {
    use iroh::endpoint::ConnectionError as H;
    match c.close_reason() {
        Some(H::ApplicationClosed(k)) => k.error_code == KOPUS_KODU.into(),
        Some(H::LocallyClosed) | None => false,
        Some(_) => true,
    }
}

fn sabit_zamanli_esit(a: &str, b: &str) -> bool {
    a.len() == b.len()
        && a.bytes()
            .zip(b.bytes())
            .fold(0u8, |acc, (x, y)| acc | (x ^ y))
            == 0
}

async fn reddet(w: &mut GonderAkisi, c: &Baglanti, sebep: &str) {
    let _ = protokol::yaz(w, &Kontrol::Red(sebep.to_owned())).await;
    let _ = w.finish();
    // Karşı tarafın Red'i okuyabilmesi için kısa süre bekle.
    let _ = tokio::time::timeout(Duration::from_secs(2), c.closed()).await;
    c.close(1u32.into(), b"red");
}
fn gecici_boyut_uyusmazligi(hata: &anyhow::Error) -> bool {
    let mesaj = hata.to_string();
    mesaj == "Terminal boyutu değişti, yeniden seç."
        || mesaj == "Terminal görünmüyor, yeniden seç."
}

fn terminal_kare_hazirla(
    terminal: &Arc<std::sync::Mutex<TerminalYayini>>,
    terminal_hata_tx: &mpsc::Sender<u64>,
    nesil: u64,
    hedef: Option<(u64, u32)>,
    pencere_kaynagi: &mut Option<Box<dyn crate::platform::Yakalayici>>,
    yuzey_yakala: impl FnOnce(
        u64,
        u32,
        &mut Option<Box<dyn crate::platform::Yakalayici>>,
    ) -> Result<(crate::goruntu::Goruntu, crate::terminal::Alan, u64)>,
) -> Option<(crate::goruntu::Goruntu, u64, u64)> {
    let Some((id, pid)) = hedef else {
        let mut t = terminal.lock().unwrap_or_else(|e| e.into_inner());
        if t.nesil == nesil && t.secili {
            t.alan = None;
        }
        return None;
    };
    let sonuc = yuzey_yakala(id, pid, pencere_kaynagi);
    let mut t = terminal.lock().unwrap_or_else(|e| e.into_inner());
    if t.nesil != nesil || !t.secili {
        return None;
    }
    match sonuc {
        Ok((g, a, ms)) => {
            t.alan = Some(a);
            Some((g, ms, nesil))
        }
        Err(hata) => {
            // Hata anında masaüstünü terminal karesi diye yayınlama; geçici boyut
            // uyuşmazlığında yalnız bu kareyi atla ve giriş alanını geçici sıfırla.
            t.alan = None;
            if !gecici_boyut_uyusmazligi(&hata) {
                let _ = terminal_hata_tx.try_send(nesil);
            }
            None
        }
    }
}
const GOOGLE_DENETIM_ARALIGI: Duration = Duration::from_secs(30);
const GOOGLE_KANIT_PENCERESI_SN: i64 = 300;

struct GoogleOturumu {
    kanit: crate::google_baglanti::Kanit,
    sub: String,
    exp: i64,
    nesil: u64,
}

fn kanit_yenileme_penceresi(exp: i64, simdi: i64) -> bool {
    exp <= simdi.saturating_add(GOOGLE_KANIT_PENCERESI_SN)
}

fn kanit_iz(kanit: &str) -> u64 {
    use sha2::{Digest, Sha256};
    let ozet = Sha256::digest(kanit.as_bytes());
    u64::from_le_bytes(ozet[..8].try_into().expect("8 bayt"))
}

#[allow(clippy::too_many_arguments)]
fn kanit_dogrulama_baslat(
    o: &GoogleOturumu,
    kanit: crate::google_baglanti::Kanit,
    yerel_kimlik: &str,
    c: &Baglanti,
    kanit_tx: &mpsc::Sender<(
        u64,
        crate::google_baglanti::Kanit,
        Option<crate::google_baglanti::YetkiSonucu>,
    )>,
    aktif_kanit: &mut Option<crate::google_baglanti::Kanit>,
) {
    *aktif_kanit = Some(kanit.clone());
    let nesil = o.nesil;
    let beklenen_sub = o.sub.clone();
    let uzak = ag::kimlik_metni(c.remote_id());
    let yerel = yerel_kimlik.to_owned();
    let tx = kanit_tx.clone();
    tokio::spawn(async move {
        let sonuc = match crate::google_baglanti::bul(&yerel) {
            Some(g) => match tokio::time::timeout(
                Duration::from_secs(30),
                g.yetki_bilgisi(&kanit, &uzak),
            )
            .await
            {
                Ok(Ok(y))
                    if y.karar == crate::google::Karar::Kabul && y.sub == beklenen_sub =>
                {
                    Some(y)
                }
                _ => None,
            },
            None => None,
        };
        let _ = tx.send((nesil, kanit, sonuc)).await;
    });
}
#[allow(clippy::too_many_arguments)]
async fn oturum(
    yerel_kimlik: &str,
    c: &Baglanti,
    giris: Giris<'_>,
    fabrika: &Arc<dyn Fabrika>,
    klasor: &Path,
    kod_acik: &AtomicBool,
    olay: &mpsc::Sender<HostOlay>,
    komut: &mut mpsc::Receiver<HostKomut>,
    durdur: &mut oneshot::Receiver<()>,
    yeni_terminal: &Arc<dyn Fn() -> Result<u64> + Send + Sync>,
) -> Oturum {
    oturum_aralikli(
        yerel_kimlik,
        c,
        giris,
        fabrika,
        klasor,
        kod_acik,
        olay,
        komut,
        durdur,
        yeni_terminal,
        GOOGLE_DENETIM_ARALIGI,
    )
    .await
}

#[allow(clippy::too_many_arguments)]
async fn oturum_aralikli(
    yerel_kimlik: &str,
    c: &Baglanti,
    giris: Giris<'_>,
    fabrika: &Arc<dyn Fabrika>,
    klasor: &Path,
    kod_acik: &AtomicBool,
    olay: &mpsc::Sender<HostOlay>,
    komut: &mut mpsc::Receiver<HostKomut>,
    durdur: &mut oneshot::Receiver<()>,
    yeni_terminal: &Arc<dyn Fn() -> Result<u64> + Send + Sync>,
    google_araligi: Duration,
) -> Oturum {
    let Ok(Ok((mut w, mut r))) = tokio::time::timeout(Duration::from_secs(10), c.accept_bi()).await
    else {
        return Oturum::Reddedildi;
    };
    let ilk =
        tokio::time::timeout(Duration::from_secs(10), protokol::oku::<_, Kontrol>(&mut r)).await;
    const OTURUM_BITTI: &str = "Oturum sona ermiş; yeni kod iste.";
    const KOD_GECERSIZ: &str = "Kod geçersiz ya da daha önce kullanılmış.";
    const KOD_KAPALI: &str =
        "Karşı taraf şu an bağlantı vermiyor. AfuDesk'te \"Bağlantı ver\"i açmasını iste.";
    const MESGUL: &str = "Karşı taraf şu an başka bir bağlantıda. Biraz sonra yeniden dene.";
    // (ad, önceden verilmiş izinler, tür): devam eden oturumda onay yeniden sorulmaz.
    let mut google_oturum: Option<GoogleOturumu> = None;
    let (ad, onceki, tur) = match (ilk, &giris) {
        (Ok(Ok(Some(Kontrol::Merhaba { bilet: gelen, ad }))), Giris::Yeni { bilet, .. }) => {
            if !kod_acik.load(Ordering::SeqCst) {
                reddet(&mut w, c, KOD_KAPALI).await;
                return Oturum::Reddedildi;
            }
            if !sabit_zamanli_esit(&gelen, bilet) {
                reddet(&mut w, c, KOD_GECERSIZ).await;
                return Oturum::HataliBilet;
            }
            (ad, None, Tur::Kod)
        }
        (Ok(Ok(Some(Kontrol::MerhabaGoogle { kanit, ad }))), giris_durumu) => {
            if matches!(giris_durumu, Giris::Devam(d) if c.remote_id() != d.kimlik) {
                reddet(&mut w, c, MESGUL).await;
                return Oturum::Reddedildi;
            }
            let Some(g) = crate::google_baglanti::bul(yerel_kimlik) else {
                reddet(&mut w, c, "Google hesabı kapalı, kodla bağlantıyı kullan.").await;
                return Oturum::Reddedildi;
            };
            let yetki = tokio::time::timeout(
                Duration::from_secs(30),
                g.yetki_bilgisi(&kanit, &ag::kimlik_metni(c.remote_id())),
            )
            .await;
            match yetki {
                Ok(Ok(sonuc)) if sonuc.karar == crate::google::Karar::Kabul => {
                    google_oturum = Some(GoogleOturumu {
                        kanit,
                        sub: sonuc.sub,
                        exp: sonuc.exp,
                        nesil: 0,
                    });
                    (
                        sonuc.ad,
                        Some(Izinler {
                            kontrol: true,
                            pano: true,
                            dosya: true,
                            oyun_kolu: false,
                        }),
                        Tur::Google,
                    )
                }
                Ok(Ok(sonuc))
                    if sonuc.karar == crate::google::Karar::OnaySor
                        && matches!(giris_durumu, Giris::Yeni { .. }) =>
                {
                    (ad, None, Tur::Google)
                }
                Ok(Ok(sonuc)) if sonuc.karar == crate::google::Karar::OnaySor => {
                    reddet(&mut w, c, MESGUL).await;
                    return Oturum::Reddedildi;
                }
                _ => {
                    reddet(
                        &mut w,
                        c,
                        "Google bağlantısı doğrulanamadı, yeniden giriş yap.",
                    )
                    .await;
                    return Oturum::Reddedildi;
                }
            }
        }
        (Ok(Ok(Some(Kontrol::MerhabaKayitli { jeton, ad }))), Giris::Yeni { kayit, .. }) => {
            let Some(k) = kayit else {
                reddet(&mut w, c, guvenilen::GECERSIZ).await;
                return Oturum::Reddedildi;
            };
            // Cihaz kimliği el sıkışmada doğrulandı; jeton bu kimliğe bağlı.
            let izleyici = ag::kimlik_metni(c.remote_id());
            let kayitlar = guvenilen::oku(&guvenilen::kayit_yolu(&k.veri));
            match kayitlar
                .hostlar
                .iter()
                .find(|h| h.izleyici_kimlik == izleyici)
            {
                None => {
                    reddet(&mut w, c, guvenilen::KALDIRILDI).await;
                    return Oturum::Reddedildi;
                }
                Some(h) if !guvenilen::jeton_dogrula(&jeton, &h.jeton_sha256) => {
                    reddet(&mut w, c, guvenilen::GECERSIZ).await;
                    return Oturum::Reddedildi;
                }
                Some(_) => (ad, None, Tur::Kayitli),
            }
        }
        (Ok(Ok(Some(Kontrol::Devam { jeton, .. }))), Giris::Devam(d)) => {
            // Jeton + cihaz kimliği birlikte: jetonu ele geçiren başka cihaz dönemez.
            if !sabit_zamanli_esit(&jeton, &d.jeton) || c.remote_id() != d.kimlik {
                reddet(&mut w, c, OTURUM_BITTI).await;
                return Oturum::Reddedildi;
            }
            (d.ad.clone(), Some(d.izinler.clone()), Tur::Devam)
        }
        (Ok(Ok(Some(Kontrol::Devam { .. }))), Giris::Yeni { .. }) => {
            reddet(&mut w, c, OTURUM_BITTI).await;
            return Oturum::Reddedildi;
        }
        (Ok(Ok(Some(Kontrol::MerhabaKayitli { jeton, .. }))), Giris::Devam(d)) => {
            // Oturum ekranındaki "Yeniden bağlan" yeni bir kayıtlı bağlantı açar. Aynı cihaz
            // geçerli kayıt jetonuyla dönüyorsa devam sayılır (onay yeniden sorulmaz);
            // başkası penceredeyken meşgul kalır.
            let izleyici = ag::kimlik_metni(c.remote_id());
            let gecerli = c.remote_id() == d.kimlik
                && d.veri.as_ref().is_some_and(|v| {
                    guvenilen::oku(&guvenilen::kayit_yolu(v))
                        .hostlar
                        .iter()
                        .any(|h| {
                            h.izleyici_kimlik == izleyici
                                && guvenilen::jeton_dogrula(&jeton, &h.jeton_sha256)
                        })
                });
            if !gecerli {
                reddet(&mut w, c, MESGUL).await;
                return Oturum::Reddedildi;
            }
            (d.ad.clone(), Some(d.izinler.clone()), Tur::Devam)
        }
        (Ok(Ok(Some(Kontrol::Merhaba { .. }))), Giris::Devam(_)) => {
            reddet(&mut w, c, KOD_GECERSIZ).await;
            return Oturum::Reddedildi;
        }
        _ => {
            c.close(1u32.into(), b"protokol");
            return Oturum::Reddedildi;
        }
    };
    let ad: String = ad.chars().filter(|c| !c.is_control()).take(40).collect();
    let izinler = match onceki {
        Some(i) => i,
        None => {
            // Bekleyen eski komutları İSTEKTEN ÖNCE at: sonra atılsaydı, isteği görüp hemen
            // verilen onay da silinebilirdi (yarış).
            while komut.try_recv().is_ok() {}
            let _ = olay
                .send(HostOlay::Istek {
                    ad: ad.clone(),
                    kayitli: tur == Tur::Kayitli,
                })
                .await;
            let karar = tokio::select! {
                _ = &mut *durdur => return Oturum::Durdur,
                k = tokio::time::timeout(ONAY_SURESI, komut.recv()) => k,
            };
            match karar {
                Ok(Some(HostKomut::Kabul(i))) => i,
                Ok(Some(HostKomut::Red)) | Ok(Some(HostKomut::Kes)) => {
                    reddet(&mut w, c, "Karşı taraf bağlantıyı reddetti.").await;
                    return Oturum::Reddedildi;
                }
                _ => {
                    reddet(&mut w, c, "Karşı taraf zamanında yanıt vermedi.").await;
                    return Oturum::Reddedildi;
                }
            }
        }
    };
    let devam_bilgisi = DevamBilgisi {
        jeton: kod::yeni_bilet(),
        kimlik: c.remote_id(),
        izinler: izinler.clone(),
        ad: ad.clone(),
        jeton_omru: DEVAM_SURESI,
        veri: match &giris {
            Giris::Yeni { kayit, .. } => kayit.map(|k| k.veri.clone()),
            Giris::Devam(d) => d.veri.clone(),
        },
    };
    // Bağlantı istemeden koptuysa izleyici geri dönebilsin; kapatıldıysa oturum biter.
    let google_oturum_mu = google_oturum.is_some();
    let kopus = |sebep: &str| {
        if !google_oturum_mu && istemsiz_kopus(c) {
            Oturum::Koptu(devam_bilgisi.clone())
        } else {
            Oturum::Bitti(sebep.to_owned())
        }
    };
    // Görüntü: yakalayıcı kendi iş parçacığında oluşturulur (platform tutamaçları Send değil).
    let terminal = Arc::new(std::sync::Mutex::new(TerminalYayini::default()));
    let _terminal_koruma = TerminalKoruma(terminal.clone());
    let terminal2 = terminal.clone();
    let (terminal_hata_tx, mut terminal_hata_rx) = mpsc::channel::<u64>(1);
    let (yakalama_hata_tx, mut yakalama_hata_rx) = mpsc::channel::<()>(1);
    let (nesil_tx, mut nesil_rx) = tokio::sync::watch::channel(0u64);
    let (kare_tx, mut kare_rx) = mpsc::channel(2);
    let ayar = Arc::new(YayinAyari {
        kalite: std::sync::atomic::AtomicU8::new(70),
        fps: std::sync::atomic::AtomicU32::new(HEDEF_FPS as u32),
    });
    let ayar2 = ayar.clone();
    let (iptal_tx, iptal_rx) = std::sync::mpsc::channel::<Vec<(u32, u32)>>();
    let (boyut_tx, boyut_rx) = oneshot::channel::<Result<(u32, u32), String>>();
    let yayin_dur = Arc::new(std::sync::atomic::AtomicBool::new(false));
    let _yayin_koruma = YayinKoruma(yayin_dur.clone());
    let dur2 = yayin_dur.clone();
    let fab2 = fabrika.clone();
    std::thread::spawn(move || {
        let ilk = fab2.yakalayici().and_then(|mut y| {
            let (g, yakalama_ms) = y.yakala_zamanli()?;
            Ok((y, g, yakalama_ms))
        });
        let (mut yakalayici, ilk, ilk_yakalama_ms) = match ilk {
            Ok(x) => x,
            Err(e) => {
                let _ = boyut_tx.send(Err(e.to_string()));
                return;
            }
        };
        terminal2
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .ekran = (ilk.genislik, ilk.yukseklik);
        let ilk_boyut = crate::goruntu::yayin_boyutu(ilk.clone());
        let _ = boyut_tx.send(Ok((ilk_boyut.genislik, ilk_boyut.yukseklik)));
        let mut kodlayici = Kodlayici::new(70);
        let mut kaynak_nesli = 0;
        let mut pencere_kaynagi = None;
        let mut son_nesil = 0;
        let mut g = Some((ilk, ilk_yakalama_ms));
        let mut ardisik_hata = 0u32;
        let mut yeniden_kurulan = 0u32;
        while !dur2.load(std::sync::atomic::Ordering::Relaxed) {
            let t0 = std::time::Instant::now();
            let fps = ayar2.fps.load(std::sync::atomic::Ordering::Relaxed).max(1) as u64;
            let aralik = Duration::from_millis(1000 / fps);
            kodlayici.kalite_ayarla(ayar2.kalite.load(std::sync::atomic::Ordering::Relaxed));
            while let Ok(konumlar) = iptal_rx.try_recv() {
                kodlayici.yeniden_gonder(konumlar);
            }
            let (secili, nesil, hedef) = {
                let t = terminal2.lock().unwrap_or_else(|e| e.into_inner());
                (t.secili, t.nesil, t.oturum.as_ref().map(|o| o.hedef()))
            };
            if kaynak_nesli != nesil {
                pencere_kaynagi = None;
                kaynak_nesli = nesil;
            }
            let hazir = if secili {
                g = None;
                terminal_kare_hazirla(
                    &terminal2,
                    &terminal_hata_tx,
                    nesil,
                    hedef,
                    &mut pencere_kaynagi,
                    crate::terminal::TerminalOturumu::yuzey_hedefi_zamanli,
                )
            } else {
                let (goruntu, yakalama_ms) = match g.take() {
                    Some(x) => x,
                    None => match yakalayici.yakala_zamanli() {
                        Ok((x, yakalama_ms)) => {
                            ardisik_hata = 0;
                            yeniden_kurulan = 0;
                            (x, yakalama_ms)
                        }
                        Err(_) => {
                            ardisik_hata += 1;
                            if ardisik_hata >= YAKALAMA_HATA_ESIGI {
                                // Sürekli hata: yakalayıcıyı yeniden oluştur; olmazsa izleyiciye bildir.
                                ardisik_hata = 0;
                                yeniden_kurulan += 1;
                                match fab2.yakalayici() {
                                    Ok(y) if yeniden_kurulan <= YAKALAYICI_YENIDEN_DENEME => {
                                        yakalayici = y;
                                    }
                                    _ => {
                                        let _ = yakalama_hata_tx.try_send(());
                                        return;
                                    }
                                }
                            }
                            std::thread::sleep(aralik);
                            continue;
                        }
                    },
                };
                let mut t = terminal2.lock().unwrap_or_else(|e| e.into_inner());
                t.ekran = (goruntu.genislik, goruntu.yukseklik);
                if t.secili || t.nesil != nesil {
                    None
                } else {
                    t.alan = None;
                    Some((goruntu, yakalama_ms, nesil))
                }
            };
            let Some((goruntu, yakalama_ms, nesil)) = hazir else {
                std::thread::sleep(aralik);
                continue;
            };
            if nesil != son_nesil {
                kodlayici.tam_kare_iste();
                son_nesil = nesil;
            }
            let goruntu = crate::goruntu::yayin_boyutu(goruntu);
            if let Ok(Some(mut k)) = kodlayici.kodla(&goruntu) {
                k.yakalama_ms = yakalama_ms;
                if kare_tx.blocking_send((k, nesil)).is_err() {
                    break;
                }
            }
            if let Some(kalan) = aralik.checked_sub(t0.elapsed()) {
                std::thread::sleep(kalan);
            }
        }
    });
    let (genislik, yukseklik) = match boyut_rx.await {
        Ok(Ok(b)) => b,
        Ok(Err(e)) => {
            reddet(&mut w, c, "Ekran yakalanamıyor.").await;
            return Oturum::Bitti(format!("Ekran yakalanamadı: {e}"));
        }
        Err(_) => {
            reddet(&mut w, c, "Ekran yakalanamıyor.").await;
            return Oturum::Bitti("Ekran yakalanamadı.".into());
        }
    };
    // Girdi enjektörü Kabul'den ÖNCE hazırlanır: kurulamazsa kontrol izni kabul yanıtında
    // kapalı gider (izleyici görür) ve host'a uyarı düşer; hata yutulmaz.
    let mut izinler = izinler;
    let mut enjektor = if izinler.kontrol {
        match fabrika.enjektor() {
            Ok(e) => Some(e),
            Err(e) => {
                log::warn!("Girdi enjektörü kurulamadı: {e}");
                izinler.kontrol = false;
                let _ = olay
                    .send(HostOlay::Uyari(format!(
                        "Uzaktan kontrol başlatılamadı, yalnız izleme: {e}"
                    )))
                    .await;
                None
            }
        }
    } else {
        None
    };
    // Jeton Kabul'den ÖNCE gider: izleyici Kabul'ü gördüğünde geri dönüş jetonu hazırdır
    // (hemen ardından kopan bağlantı da devam edebilir).
    if protokol::yaz(&mut w, &Kontrol::DevamJetonu(devam_bilgisi.jeton.clone()))
        .await
        .is_err()
        || protokol::yaz(
            &mut w,
            &Kontrol::Kabul {
                izinler: izinler.clone(),
                genislik,
                yukseklik,
            },
        )
        .await
        .is_err()
    {
        yayin_dur.store(true, std::sync::atomic::Ordering::Relaxed);
        return kopus("Bağlantı koptu.");
    }
    if let Giris::Yeni { kayit: Some(k), .. } = &giris {
        let yol = guvenilen::kayit_yolu(&k.veri);
        let izleyici = ag::kimlik_metni(c.remote_id());
        match tur {
            Tur::Kod => {
                // Cihazlar birbirini hatırlasın: bundan sonra kod gerekmez (onay yine sorulur).
                let jeton = guvenilen::yeni_jeton();
                let simdi = guvenilen::simdi();
                let kayit = guvenilen::HostKaydi {
                    etiket: None,
                    izleyici_kimlik: izleyici,
                    ad: ad.clone(),
                    jeton_sha256: guvenilen::jeton_ozeti(&jeton),
                    eklenme: simdi,
                    son_gorulme: simdi,
                };
                if guvenilen::guncelle(&yol, |kk| guvenilen::hosta_ekle(kk, kayit)).is_ok() {
                    let _ = protokol::yaz(
                        &mut w,
                        &Kontrol::KayitJetonu {
                            host_ad: k.host_ad.clone(),
                            adresler: k.adresler.clone(),
                            relaylar: k.relaylar.clone(),
                            jeton,
                        },
                    )
                    .await;
                }
            }
            Tur::Kayitli => {
                let _ = guvenilen::guncelle(&yol, |kk| {
                    if let Some(h) = kk
                        .hostlar
                        .iter_mut()
                        .find(|h| h.izleyici_kimlik == izleyici)
                    {
                        h.son_gorulme = guvenilen::simdi();
                    }
                });
            }
            Tur::Devam | Tur::Google => {}
        }
    }
    let _ = olay
        .send(HostOlay::Baglandi {
            ad,
            izinler: izinler.clone(),
        })
        .await;

    // Her kare kendi tek yönlü akışında: bir karenin kaybı sonrakileri bekletmez.
    // Yolda çok kare birikirse en eskisi iptal edilir, döşemeleri yeniden gönderilir.
    let c2 = c.clone();
    let yayin = tokio::spawn(async move {
        struct Ucusta {
            nesil: u64,
            konumlar: Vec<(u32, u32)>,
            iptal: Option<oneshot::Sender<()>>,
            gorev: tokio::task::JoinHandle<()>,
        }
        let mut ucusta: std::collections::VecDeque<Ucusta> = Default::default();
        let mut iptal_sayisi = 0u32;
        let mut olcum = tokio::time::interval(Duration::from_secs(1));
        olcum.tick().await;
        loop {
            tokio::select! {
                k = kare_rx.recv() => {
                    let Some((k, nesil)) = k else { break };
                    if nesil != *nesil_rx.borrow() { continue; }
                    ucusta.retain(|u| !u.gorev.is_finished());
                    while ucusta.len() >= AZAMI_UCUSTA {
                        let mut eski = ucusta.pop_front().expect("dolu");
                        if let Some(i) = eski.iptal.take() {
                            let _ = i.send(());
                        }
                        iptal_sayisi += 1;
                        let _ = iptal_tx.send(eski.konumlar);
                    }
                    let konumlar = k.dosemeler.iter().map(|d| (d.x, d.y)).collect();
                    let mut akis = c2.open_uni().await?;
                    let (iptal, mut iptal_al) = oneshot::channel::<()>();
                    let gorev = tokio::spawn(async move {
                        tokio::select! {
                            r = async { protokol::yaz(&mut akis, &k).await?; akis.finish()?; Ok::<_, anyhow::Error>(()) } => { let _ = r; }
                            _ = &mut iptal_al => { let _ = akis.reset(0u32.into()); }
                        }
                    });
                    ucusta.push_back(Ucusta { nesil, konumlar, iptal: Some(iptal), gorev });
                }
                degisti = nesil_rx.changed() => {
                    if degisti.is_err() { break; }
                    let simdiki = *nesil_rx.borrow_and_update();
                    ucusta.retain_mut(|eski| {
                        if eski.nesil == simdiki { return true; }
                        if let Some(i) = eski.iptal.take() { let _ = i.send(()); }
                        eski.gorev.abort();
                        false
                    });
                }
                _ = olcum.tick() => {
                    let rtt = ag::rtt(&c2).as_millis().min(u32::MAX as u128) as u32;
                    let (k, f) = uyarla(
                        ayar.kalite.load(std::sync::atomic::Ordering::Relaxed),
                        ayar.fps.load(std::sync::atomic::Ordering::Relaxed),
                        rtt,
                        iptal_sayisi,
                    );
                    ayar.kalite.store(k, std::sync::atomic::Ordering::Relaxed);
                    ayar.fps.store(f, std::sync::atomic::Ordering::Relaxed);
                    iptal_sayisi = 0;
                }
            }
        }
        for u in ucusta {
            u.gorev.abort();
        }
        Ok::<_, anyhow::Error>(())
    });

    // Kontrol akışı ayrı görevde okunur: `oku` iptale dayanıklı değil (yarım okunan mesaj
    // akışı bozar), select! içindeki zamanlayıcılar onu kesmemeli.
    let (gelen_tx, mut gelen_rx) = mpsc::channel::<Kontrol>(16);
    let okuyucu = tokio::spawn(async move {
        while let Ok(Some(m)) = protokol::oku::<_, Kontrol>(&mut r).await {
            if gelen_tx.send(m).await.is_err() {
                break;
            }
        }
    });
    // Pano yalnız izin verildiyse açılır; izin yoksa hiçbir yönde metin geçmez.
    let mut pano = if izinler.pano {
        fabrika
            .pano()
            .ok()
            .map(|p| tokio::task::block_in_place(|| Esitleyici::new(p)))
    } else {
        None
    };
    let mut pano_saat = tokio::time::interval(PANO_ARALIGI);
    pano_saat.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Skip);
    // Kontrol akışından sonra gelen her çift yönlü akış bir dosya akışıdır. İzin yoksa da
    // kabul edilir: başlık okunur ve izleyiciye nedenini söyleyen `DosyaHata` döner.
    // Ayrı görevde kabul edilir: aşağıdaki select'e dal olarak eklenseydi, bir dosya
    // akışı geldiğinde yarım okunmuş bir kontrol mesajı iptal olup akış kayabilirdi
    // (`protokol::oku` iptale dayanıklı değil).
    let alici = dosya::Alici::new(klasor.to_owned(), izinler.dosya);
    let (gorsel_tx, mut gorsel_rx) = mpsc::channel::<PathBuf>(16);
    let (c3, olay3) = (c.clone(), olay.clone());
    let dosyalar = tokio::spawn(async move {
        while let Ok((w2, r2)) = c3.accept_bi().await {
            let (alici, olay) = (alici.clone(), olay3.clone());
            let gorsel_tx = gorsel_tx.clone();
            tokio::spawn(async move {
                if let Some((ad, yol)) = dosya::al(&alici, w2, r2).await {
                    // Aynı pano nesnesi oturum boyunca yaşar; pano izni ayrıca korunur.
                    let _ = gorsel_tx.send(yol.clone()).await;
                    let _ = olay
                        .send(HostOlay::DosyaAlindi {
                            ad,
                            yol: yol.display().to_string(),
                        })
                        .await;
                }
            });
        }
    });

    let mut sanal_kol = if izinler.oyun_kolu {
        match fabrika.kol_surucusu() {
            Ok(s) => Some(s),
            Err(_) => {
                let _ = olay
                    .send(HostOlay::Uyari(crate::sanal_kol::SURUCU_UYARISI.into()))
                    .await;
                None
            }
        }
    } else {
        None
    };
    let mut kol_siralari = std::collections::HashMap::<u8, u32>::new();
    // Yakalama/odak hatası terminal girdisini masaüstüne düşürmemeli.
    // Kilit yalnız açık bir TerminalModu { ac: None } komutuyla kalkar.
    let (arama_tx, mut arama_rx) = mpsc::channel::<(u64, u32, u32, Result<u64>)>(8);
    let mut arama_nesli: Option<u64> = None;
    let mut terminal_secili = false;
    let mut terminal_uyari_zamani: Option<std::time::Instant> = None;
    let mut bekleyen_birakmalar = Vec::new();
    let mut telmik = crate::telmik_sayac::Sayac::yeni("host", "alinan");
    let mut titresim_araligi = tokio::time::interval(Duration::from_millis(50));
    titresim_araligi.tick().await;
    let mut yol_olcum = tokio::time::interval(Duration::from_secs(1));
    let mut son_yol = (String::new(), String::new());
    let mut google_denetim = tokio::time::interval(google_araligi);
    google_denetim.tick().await;
    let mut hemen_kanit_sor = google_oturum.as_ref().is_some_and(|o| {
        let simdi = crate::google_baglanti::bul(yerel_kimlik)
            .map_or_else(crate::kod::simdi, |g| g.simdi());
        kanit_yenileme_penceresi(o.exp, simdi)
    });
    let mut google_denetimde = false;
    let (google_tx, mut google_rx) =
        mpsc::channel::<(u64, Option<(&'static [u8], &'static str)>)>(1);
    let mut kanit_onay_destegi = false;
    let mut aktif_kanit: Option<crate::google_baglanti::Kanit> = None;
    let mut bekleyen_kanit: Option<crate::google_baglanti::Kanit> = None;
    let (kanit_tx, mut kanit_rx) =
        mpsc::channel::<(
            u64,
            crate::google_baglanti::Kanit,
            Option<crate::google_baglanti::YetkiSonucu>,
        )>(1);
    let sonuc = loop {
        if hemen_kanit_sor {
            hemen_kanit_sor = false;
            if protokol::yaz(&mut w, &Kontrol::SaatSor { izleyici_ms: protokol::KANIT_SOR }).await.is_err() {
                break kopus("Bağlantı koptu.");
            }
        }
        tokio::select! {
            _ = &mut *durdur => { c.close(0u32.into(), b"durdu"); break Oturum::Durdur; }
            _ = google_denetim.tick(), if google_oturum.is_some() && !google_denetimde => {
                let o = google_oturum.as_ref().expect("google session");
                let g = crate::google_baglanti::bul(yerel_kimlik);
                let simdi = g.as_ref().map_or_else(crate::kod::simdi, |g| g.simdi());
                if aktif_kanit.is_none()
                    && kanit_yenileme_penceresi(o.exp, simdi)
                    && protokol::yaz(&mut w, &Kontrol::SaatSor { izleyici_ms: protokol::KANIT_SOR })
                        .await
                        .is_err()
                {
                    break kopus("Bağlantı koptu.");
                }
                // Yetki sorgusu (en çok 30 sn) oturum döngüsünü bekletmesin: ayrı görevde yürür.
                google_denetimde = true;
                let kanit = o.kanit.clone();
                let nesil = o.nesil;
                let beklenen_sub = o.sub.clone();
                let uzak = ag::kimlik_metni(c.remote_id());
                let tx = google_tx.clone();
                tokio::spawn(async move {
                    let sebep: Option<(&'static [u8], &'static str)> = match g {
                        Some(g) => match tokio::time::timeout(Duration::from_secs(30), g.yetki_bilgisi(&kanit, &uzak)).await {
                            Ok(Ok(sonuc)) if sonuc.karar == crate::google::Karar::Kabul && sonuc.sub == beklenen_sub => None,
                            _ => Some((b"google revoked", "Cihaz erişimi sona erdi, yeniden giriş yap.")),
                        },
                        None => Some((b"google signout", "Hesaptan çıkıldı.")),
                    };
                    let _ = tx.send((nesil, sebep)).await;
                });
            },
            Some((kontrol_nesli, sebep)) = google_rx.recv() => {
                google_denetimde = false;
                if let Some((kod, mesaj)) = sebep {
                    if google_oturum.as_ref().is_some_and(|o| o.nesil == kontrol_nesli) {
                        let _ = protokol::yaz(&mut w, &Kontrol::Kapat(mesaj.into())).await;
                        let _ = w.finish();
                        let _ = tokio::time::timeout(Duration::from_millis(200), c.closed()).await;
                        c.close(0u32.into(), kod);
                        break Oturum::Bitti(mesaj.into());
                    }
                }
            },
            Some((beklenen_nesil, yeni_kanit, sonuc)) = kanit_rx.recv() => {
                aktif_kanit = None;
                let kabul_edildi = if let (Some(o), Some(sonuc)) = (google_oturum.as_mut(), sonuc) {
                    let simdi = crate::google_baglanti::bul(yerel_kimlik)
                        .map_or_else(crate::kod::simdi, |g| g.simdi());
                    if o.nesil == beklenen_nesil
                        && sonuc.karar == crate::google::Karar::Kabul
                        && sonuc.sub == o.sub
                        && sonuc.exp > simdi
                        && sonuc.exp >= o.exp
                    {
                        o.kanit = yeni_kanit.clone();
                        o.exp = sonuc.exp;
                        o.nesil += 1;
                        true
                    } else {
                        false
                    }
                } else {
                    false
                };
                if kabul_edildi
                    && kanit_onay_destegi
                    && protokol::yaz(
                        &mut w,
                        &Kontrol::SaatCevap {
                            izleyici_ms: protokol::KANIT_SOR,
                            host_ms: kanit_iz(&yeni_kanit.0),
                        },
                    )
                    .await
                    .is_err()
                {
                    break kopus("Bağlantı koptu.");
                }
                if let (Some(o), Some(siradaki)) = (google_oturum.as_ref(), bekleyen_kanit.take()) {
                    if siradaki != o.kanit {
                        kanit_dogrulama_baslat(
                            o,
                            siradaki,
                            yerel_kimlik,
                            c,
                            &kanit_tx,
                            &mut aktif_kanit,
                        );
                    }
                }
            },
            k = komut.recv() => match k {
                Some(HostKomut::Kes) | None => {
                    let _ = protokol::yaz(&mut w, &Kontrol::Kapat("Karşı taraf bağlantıyı kesti.".into())).await;
                    let _ = w.finish();
                    tokio::time::sleep(Duration::from_millis(200)).await;
                    c.close(0u32.into(), b"kes");
                    break Oturum::Bitti("Bağlantıyı kestin.".into());
                }
                _ => {}
            },
            Some((nesil, en, boy, hedef)) = arama_rx.recv() => {
                if arama_nesli == Some(nesil) {
                    arama_nesli = None;
                }
                let sonuc = {
                    let mut t = terminal.lock().unwrap_or_else(|e| e.into_inner());
                    if !t.secili || t.nesil != nesil { continue; }
                    hedef.and_then(|id| crate::terminal::TerminalOturumu::ac(id, en, boy))
                        .map(|oturum| t.oturum = Some(oturum))
                };
                let mesaj = Kontrol::TerminalDurum { acik: sonuc.is_ok(), hata: sonuc.err().map(|e| e.to_string()) };
                if protokol::yaz(&mut w, &mesaj).await.is_err() { break kopus("Bağlantı koptu."); }
            },
            m = gelen_rx.recv() => match m {
                Some(Kontrol::TerminalListesi) => {
                    let sonuc = terminal_erisimi(izinler.kontrol, fabrika.terminal_destegi())
                        .and_then(|_| crate::terminal::listele());
                    let mesaj = match sonuc {
                        Ok(p) => Kontrol::TerminalPencereleri(p),
                        Err(e) => Kontrol::TerminalDurum { acik: false, hata: Some(e.to_string()) },
                    };
                    if protokol::yaz(&mut w, &mesaj).await.is_err() { break kopus("Bağlantı koptu."); }
                }
                Some(Kontrol::TerminalModu { ac, en, boy }) => {
                    terminal_uyari_zamani = None;
                    let secimi_degistir = |secili| {
                        let mut t = terminal.lock().unwrap_or_else(|e| e.into_inner());
                        t.secili = secili;
                        t.alan = None;
                        t.nesil += 1;
                        nesil_tx.send_replace(t.nesil);
                        t.oturum.take();
                        t.nesil
                    };
                    let sonuc = if let Some(id) = ac {
                        match terminal_erisimi(izinler.kontrol, fabrika.terminal_destegi()) {
                            Err(e) => Err(e),
                            Ok(()) => {
                                if !terminal_secili {
                                    if let Some(s) = sanal_kol.as_mut() {
                                        for (&slot, &sira) in &kol_siralari {
                                            let durum = protokol::KolDurumu {
                                                slot,
                                                ..crate::kol::notr_durum(sira)
                                            };
                                            if s.guncelle(&durum).is_err() {
                                                s.kaldir(slot);
                                            }
                                        }
                                    }
                                }
                                terminal_secili = true;
                                if id == crate::terminal::YENI_TERMINAL {
                                    if arama_nesli.is_none() {
                                        let nesil = secimi_degistir(true);
                                        arama_nesli = Some(nesil);
                                        let tx = arama_tx.clone();
                                        let ara = yeni_terminal.clone();
                                        tokio::spawn(async move {
                                            let hedef = tokio::task::spawn_blocking(move || ara())
                                                .await
                                                .map_err(anyhow::Error::from)
                                                .and_then(|r| r);
                                            let _ = tx.send((nesil, en, boy, hedef)).await;
                                        });
                                        continue;
                                    }
                                    Err(anyhow::anyhow!("Terminal açılıyor, yeniden dene."))
                                } else {
                                    arama_nesli = None;
                                    let nesil = secimi_degistir(true);
                                    let mut t = terminal.lock().unwrap_or_else(|e| e.into_inner());
                                    if t.nesil == nesil && t.secili {
                                        crate::terminal::TerminalOturumu::ac(id, en, boy)
                                            .map(|oturum| t.oturum = Some(oturum))
                                    } else {
                                        Ok(())
                                    }
                                }
                            }
                        }
                    } else {
                        arama_nesli = None;
                        terminal_secili = false;
                        secimi_degistir(false);
                        Ok(())
                    };
                    let acik = terminal
                        .lock()
                        .unwrap_or_else(|e| e.into_inner())
                        .oturum
                        .is_some();
                    let mesaj = Kontrol::TerminalDurum { acik, hata: sonuc.err().map(|e| e.to_string()) };
                    if protokol::yaz(&mut w, &mesaj).await.is_err() { break kopus("Bağlantı koptu."); }
                }
                Some(Kontrol::Girdi(mut g)) => {
                    // Ses odak/terminal dönüşümünden bağımsızdır; kontrol izni gerekir.
                    if protokol::ses_girdisi(&g) {
                        if !izinler.kontrol { continue; }
                        telmik.isle(&g);
                        if let Some(e) = enjektor.as_mut() {
                            if let Err(hata) = tokio::task::block_in_place(|| e.uygula(&g)) {
                                let mesaj = crate::sanal_mikrofon::kullanici_uyarisi(&hata);
                                let _ = olay.send(HostOlay::Uyari(mesaj.into())).await;
                            }
                        }
                        continue;
                    }
                    if let protokol::Girdi::Kol(k) = &g {
                        if terminal_secili { continue; }
                        if sanal_kol.is_none() || !sira_yeni(kol_siralari.get(&k.slot).copied(), k.sira) { continue; }
                        kol_siralari.insert(k.slot, k.sira);
                        let surucu_hatasi = sanal_kol.as_mut().is_some_and(|s| s.guncelle(k).is_err());
                        if surucu_hatasi {
                            sanal_kol = None;
                            let _ = olay.send(HostOlay::Uyari(crate::sanal_kol::SURUCU_UYARISI.into())).await;
                        }
                        continue;
                    }
                    let sonuc = {
                        let t = terminal.lock().unwrap_or_else(|e| e.into_inner());
                        tokio::task::block_in_place(|| crate::terminal::korumali_girdi(
                            terminal_secili,
                            || match &t.oturum {
                                Some(o) => o.odakla(),
                                None => anyhow::bail!("Terminal kapanmış, yeniden seç."),
                            },
                            || {
                                if terminal_secili {
                                    if let protokol::Girdi::FareKonum { x, y } = &mut g {
                                        let a = t.alan.ok_or_else(|| anyhow::anyhow!("Terminal hazır değil, yeniden dene."))?;
                                        (*x, *y) = crate::terminal::fare_cevir(*x, *y, a, t.ekran.0, t.ekran.1);
                                    }
                                }
                                if let Some(e) = enjektor.as_mut() {
                                    for birak in bekleyen_birakmalar.drain(..) { e.uygula(&birak)?; }
                                    e.uygula(&g)?;
                                }
                                Ok(())
                            },
                        ))
                    };
                    if sonuc.is_err() && terminal_secili {
                        if matches!(&g, protokol::Girdi::Tus { basili: false, .. } |
                            protokol::Girdi::FareTus { basili: false, .. })
                            && !bekleyen_birakmalar.contains(&g) {
                            bekleyen_birakmalar.push(g);
                        }
                        if terminal_uyari_zamani.is_none_or(|z| z.elapsed() >= Duration::from_secs(2)) {
                            terminal_uyari_zamani = Some(std::time::Instant::now());
                            let mesaj = Kontrol::TerminalDurum { acik: true,
                                hata: Some("Terminale yazılamadı, bilgisayarda terminali seçip yeniden dene.".into()) };
                            if protokol::yaz(&mut w, &mesaj).await.is_err() { break kopus("Bağlantı koptu."); }
                        }
                    }
                }
                Some(Kontrol::SaatSor { izleyici_ms }) => {
                    if izleyici_ms == protokol::KANIT_SOR {
                        kanit_onay_destegi = true;
                        if protokol::yaz(
                            &mut w,
                            &Kontrol::SaatCevap {
                                izleyici_ms: protokol::KANIT_SOR,
                                host_ms: protokol::KANIT_SOR,
                            },
                        )
                        .await
                        .is_err()
                        {
                            break kopus("Bağlantı koptu.");
                        }
                        continue;
                    }
                    // Ses yanıtı da eski istemcilerin okuyabildiği SaatCevap biçimindedir.
                    if let Some(yanit) = ses_yetenegi_yaniti(izleyici_ms).await {
                        if protokol::yaz(&mut w, &yanit).await.is_err() { break kopus("Bağlantı koptu."); }
                        continue;
                    }
                    let host_ms = unix_ms();
                    let _ = protokol::yaz(&mut w, &Kontrol::SaatCevap { izleyici_ms, host_ms }).await;
                }
                Some(Kontrol::Pano(metin)) => {
                    if let Some(p) = pano.as_mut() { let _ = tokio::task::block_in_place(|| p.gelen(&metin)); }
                }
                Some(Kontrol::MerhabaGoogle { kanit, ad: _ }) => {
                    if let Some(o) = google_oturum.as_ref() {
                        if let Some(aktif) = aktif_kanit.as_ref() {
                            if kanit != *aktif && kanit != o.kanit {
                                bekleyen_kanit = Some(kanit);
                            }
                        } else if kanit != o.kanit {
                            kanit_dogrulama_baslat(
                                o,
                                kanit,
                                yerel_kimlik,
                                c,
                                &kanit_tx,
                                &mut aktif_kanit,
                            );
                        }
                    }
                }
                Some(Kontrol::Kapat(_)) => break Oturum::Bitti("İzleyici bağlantıyı kapattı.".into()),
                None => break kopus("İzleyici bağlantıyı kapattı."),
                Some(_) => {}
            },
            Some(()) = yakalama_hata_rx.recv() => {
                let _ = protokol::yaz(&mut w, &Kontrol::Kapat("Ekran yakalanamıyor.".into())).await;
                break Oturum::Bitti("Ekran yakalanamıyor.".into());
            }
            Some(hatali_nesil) = terminal_hata_rx.recv() => {
                {
                    let mut t = terminal.lock().unwrap_or_else(|e| e.into_inner());
                    if t.nesil != hatali_nesil || t.oturum.is_none() { continue; }
                    t.oturum.take();
                    t.alan = None;
                    t.nesil += 1;
                    nesil_tx.send_replace(t.nesil);
                }
                let mesaj = Kontrol::TerminalDurum {
                    acik: false, hata: Some("Terminal görüntülenemedi, yeniden seç.".into()),
                };
                if protokol::yaz(&mut w, &mesaj).await.is_err() { break kopus("Bağlantı koptu."); }
            }
            Some(yol) = gorsel_rx.recv() => {
                if let Some(p) = pano.as_mut() {
                    match tokio::task::block_in_place(|| p.gelen_gorsel(&yol)) {
                        Err(hata) => {
                            log::warn!("Alınan görsel panoya konamadı: {hata}");
                            let _ = olay.send(HostOlay::Uyari("Görsel kaydedildi ama panoya konamadı; AfuDesk Gelen klasöründen aç.".into())).await;
                        }
                        Ok(true) if terminal_secili && izinler.kontrol => {
                            let sonuc = {
                                let t = terminal.lock().unwrap_or_else(|e| e.into_inner());
                                tokio::task::block_in_place(|| crate::terminal::korumali_girdi(
                                    true,
                                    || match &t.oturum {
                                        Some(o) => o.odakla(),
                                        None => anyhow::bail!("Terminal kapanmış, yeniden seç."),
                                    },
                                    || {
                                        gorsel_alt_v_gonder(true, true, &mut enjektor)
                                    },
                                ))
                            };
                            if let Err(hata) = sonuc {
                                log::warn!("Görsel panoya kondu, terminale Alt+V gönderilemedi: {hata}");
                                let _ = olay.send(HostOlay::Uyari("Görsel panoda; yapıştırmak için Alt+V'ye bas.".into())).await;
                            }
                        }
                        _ => {}
                    }
                }
            },
            _ = pano_saat.tick(), if pano.is_some() => {
                let yeni = pano.as_mut().and_then(|p| tokio::task::block_in_place(|| p.yokla()));
                if let Some(metin) = yeni {
                    if protokol::yaz(&mut w, &Kontrol::Pano(metin)).await.is_err() {
                        break kopus("Bağlantı koptu.");
                    }
                }
            },
            d = c.read_datagram() => match d {
                Ok(b) => if let Ok(k) = bincode::deserialize::<protokol::KolDurumu>(&b) {
                    // Güvenilir akıştaki kol girdisiyle aynı denetim: terminal modunda kol yok sayılır.
                    if !terminal_secili && sanal_kol.is_some() && sira_yeni(kol_siralari.get(&k.slot).copied(), k.sira) {
                        kol_siralari.insert(k.slot, k.sira);
                        let surucu_hatasi = sanal_kol.as_mut().is_some_and(|s| s.guncelle(&k).is_err());
                        if surucu_hatasi {
                            sanal_kol = None;
                            let _ = olay.send(HostOlay::Uyari(crate::sanal_kol::SURUCU_UYARISI.into())).await;
                        }
                    }
                },
                Err(_) => {}
            },
            _ = yol_olcum.tick() => {
                let yeni = (ag::secili_yol(c).0.ad().to_owned(), ag::secili_yol_adresi(c));
                if !yeni.1.is_empty() && yeni != son_yol {
                    son_yol = yeni.clone();
                    let _ = olay.send(HostOlay::Yol { yol: yeni.0, adres: yeni.1 }).await;
                }
            }
            _ = titresim_araligi.tick() => {
                if let Some(s) = sanal_kol.as_mut() {
                    for (slot, buyuk, kucuk) in s.titresim_al() {
                        let _ = protokol::yaz(&mut w, &Kontrol::Titresim { slot, buyuk, kucuk }).await;
                    }
                }
            }
        }
    };
    #[cfg(test)]
    eprintln!("[host] oturum bitti: kapanis={:?}", c.close_reason());
    okuyucu.abort();
    yayin_dur.store(true, std::sync::atomic::Ordering::Relaxed);
    yayin.abort();
    dosyalar.abort();
    if let Some(s) = sanal_kol.as_mut() {
        for slot in kol_siralari.keys().copied().collect::<Vec<_>>() {
            s.kaldir(slot);
        }
    }
    sonuc
}

fn unix_ms() -> u64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .unwrap_or_default()
        .as_millis()
        .min(u64::MAX as u128) as u64
}

async fn ses_yetenegi_yaniti(izleyici_ms: u64) -> Option<Kontrol> {
    if izleyici_ms != protokol::SES_SOR {
        return None;
    }
    tokio::task::spawn_blocking(move || {
        std::thread::Builder::new()
            .name("ses-yokla".into())
            .spawn(move || protokol::yetenek_yaniti(izleyici_ms))
            .ok()
            .and_then(|t| t.join().ok())
            .unwrap_or_else(|| protokol::yetenek_yaniti(izleyici_ms))
    })
    .await
    .ok()
    .flatten()
}

pub fn sira_yeni(eski: Option<u32>, yeni: u32) -> bool {
    eski.map(|e| yeni != e && yeni.wrapping_sub(e) < (1u32 << 31))
        .unwrap_or(true)
}

#[cfg(test)]
mod sira_testleri {
    use super::sira_yeni;
    #[test]
    fn sira_sarmali_ve_eski_paket() {
        assert!(sira_yeni(None, u32::MAX - 1));
        assert!(sira_yeni(Some(u32::MAX - 1), 1));
        assert!(!sira_yeni(Some(1), u32::MAX - 1));
        assert!(!sira_yeni(Some(7), 7));
        assert!(sira_yeni(Some(7), 8));
    }
}

#[cfg(test)]
mod uyarlama_testleri {
    use super::uyarla;

    #[test]
    fn kotu_agda_kalite_ve_fps_duser_sinirlarda_durur() {
        assert_eq!(uyarla(70, 30, 250, 0), (60, 25));
        assert_eq!(uyarla(70, 30, 30, 2), (60, 25), "iptal varsa düşer");
        assert_eq!(uyarla(36, 12, 300, 5), (35, 10), "alt sınır");
    }

    #[test]
    fn iyi_agda_yukselir_ust_sinirda_durur() {
        assert_eq!(uyarla(70, 30, 20, 0), (75, 35));
        assert_eq!(uyarla(80, 58, 20, 0), (85, 60));
        assert_eq!(uyarla(85, 60, 20, 0), (85, 60));
    }

    #[test]
    fn orta_agda_sabit() {
        assert_eq!(uyarla(60, 30, 120, 0), (60, 30));
    }
}

#[cfg(test)]
mod gorsel_alt_v_testleri {
    use super::*;
    use std::sync::{Arc, Mutex};

    struct KayitEnjektor(Arc<Mutex<Vec<protokol::Girdi>>>);
    impl crate::platform::Enjektor for KayitEnjektor {
        fn uygula(&mut self, g: &protokol::Girdi) -> anyhow::Result<()> {
            self.0.lock().unwrap().push(g.clone());
            Ok(())
        }
    }

    #[test]
    fn pano_basarili_ve_terminal_seciliyken_alt_v_sirasi_gonderilir() {
        let kayit = Arc::new(Mutex::new(Vec::new()));
        let enjektor: Box<dyn crate::platform::Enjektor> = Box::new(KayitEnjektor(kayit.clone()));
        let mut enjektor = Some(enjektor);
        gorsel_alt_v_gonder(true, true, &mut enjektor).unwrap();
        assert_eq!(*kayit.lock().unwrap(), alt_v_girdileri());
    }

    #[test]
    fn terminal_secili_degilse_veya_pano_basarisizsa_tus_gonderilmez() {
        let kayit = Arc::new(Mutex::new(Vec::new()));
        let enjektor: Box<dyn crate::platform::Enjektor> = Box::new(KayitEnjektor(kayit.clone()));
        let mut enjektor = Some(enjektor);
        gorsel_alt_v_gonder(true, false, &mut enjektor).unwrap();
        gorsel_alt_v_gonder(false, true, &mut enjektor).unwrap();
        assert!(kayit.lock().unwrap().is_empty());
    }

    #[test]
    fn zehirli_terminal_kilidi_panik_atmaz() {
        let terminal = Arc::new(Mutex::new(TerminalYayini::default()));
        let t2 = terminal.clone();
        let _ = std::thread::spawn(move || {
            let mut k = t2.lock().unwrap();
            k.ekran = (1920, 1080);
            panic!("kilit zehirlendi");
        })
        .join();
        assert!(terminal.is_poisoned());
        let koruma = TerminalKoruma(terminal.clone());
        drop(koruma);
        assert_eq!(
            terminal.lock().unwrap_or_else(|e| e.into_inner()).ekran,
            (1920, 1080)
        );
    }

    #[tokio::test(flavor = "current_thread")]
    async fn ses_yetenegi_yaniti_ayri_mta_is_parcaciginda_calisir() {
        assert!(ses_yetenegi_yaniti(123).await.is_none());
        let yanit = ses_yetenegi_yaniti(protokol::SES_SOR).await;
        assert!(matches!(
            yanit,
            Some(Kontrol::SaatCevap {
                izleyici_ms: protokol::SES_SOR,
                ..
            })
        ));
    }
}
#[cfg(test)]
mod tur7_testleri {
    use super::*;
    use crate::izleyici::{self, IzleyiciOlay};
    use crate::platform::sahte::SahteFabrika;
    use crate::protokol::{FareTusu, Girdi, KolDurumu};

    struct TerminalDestekliFabrika(SahteFabrika);

    impl Fabrika for TerminalDestekliFabrika {
        fn terminal_destegi(&self) -> bool {
            true
        }
        fn yakalayici(&self) -> Result<Box<dyn crate::platform::Yakalayici>> {
            self.0.yakalayici()
        }
        fn enjektor(&self) -> Result<Box<dyn crate::platform::Enjektor>> {
            self.0.enjektor()
        }
        fn pano(&self) -> Result<Box<dyn crate::pano::Pano>> {
            self.0.pano()
        }
        fn kol_surucusu(&self) -> Result<Box<dyn crate::sanal_kol::KolSurucusu>> {
            self.0.kol_surucusu()
        }
    }

    fn test_ayar(parola: &str) -> HostAyar {
        HostAyar {
            ad: "Tur7 Host".into(),
            upnp: false,
            parola: parola.into(),
            yalniz_yerel: true,
            dosya_klasoru: None,
            veri_klasoru: None,
            kod_acik: true,
        }
    }

    async fn hazir_kod(h: &mut Host) -> (String, String) {
        tokio::time::timeout(Duration::from_secs(15), async {
            loop {
                if let Some(HostOlay::Hazir { kod, parola, .. }) = h.olaylar.recv().await {
                    return (kod, parola);
                }
            }
        })
        .await
        .expect("Host Hazir olayı gelmedi")
    }

    async fn oturum_kur(
        fab: Arc<dyn Fabrika>,
        yeni_terminal: Arc<dyn Fn() -> Result<u64> + Send + Sync>,
    ) -> (Host, izleyici::Izleyici) {
        let mut h = baslat_ayarli(test_ayar("777999"), fab, || Ok(()), yeni_terminal)
            .await
            .unwrap();
        let (kod, parola) = hazir_kod(&mut h).await;
        let mut i = izleyici::baglan(&kod, &parola, "Oyuncu").await.unwrap();
        tokio::time::timeout(Duration::from_secs(15), async {
            loop {
                if matches!(h.olaylar.recv().await, Some(HostOlay::Istek { .. })) {
                    break;
                }
            }
        })
        .await
        .expect("Istek gelmedi");
        h.komut(HostKomut::Kabul(Izinler {
            kontrol: true,
            pano: false,
            dosya: false,
            oyun_kolu: true,
        }))
        .await;
        tokio::time::timeout(Duration::from_secs(15), async {
            loop {
                if matches!(i.olaylar.recv().await, Some(IzleyiciOlay::Kabul { .. })) {
                    break;
                }
            }
        })
        .await
        .expect("Kabul gelmedi");
        (h, i)
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn terminale_geciste_sanal_kol_yerel_notrlenir_ve_yeni_basma_engellenir() {
        let sahte = SahteFabrika::new(64, 64);
        let durumlar = sahte.kol_durumlari.clone();
        let fab = Arc::new(TerminalDestekliFabrika(sahte));
        let (_h, mut i) = oturum_kur(fab, Arc::new(|| anyhow::bail!("yok"))).await;

        // Düğme basılıyken nötr datagram düşmüş gibi doğrudan TerminalModu gönder.
        i.gonder(Girdi::Kol(KolDurumu {
            slot: 0,
            sira: 1,
            dugmeler: 0x1000,
            sol_x: 15000,
            sol_y: -15000,
            sag_x: 0,
            sag_y: 0,
            sol_tetik: 200,
            sag_tetik: 0,
        }))
        .await;
        tokio::time::timeout(Duration::from_secs(10), async {
            while durumlar.lock().unwrap().is_empty() {
                tokio::time::sleep(Duration::from_millis(10)).await;
            }
        })
        .await
        .unwrap();

        i.terminal_komut(Kontrol::TerminalModu {
            ac: Some(0),
            en: 360,
            boy: 800,
        })
        .await
        .unwrap();
        tokio::time::timeout(Duration::from_secs(10), async {
            loop {
                if matches!(i.olaylar.recv().await, Some(IzleyiciOlay::TerminalDurum { .. })) {
                    break;
                }
            }
        })
        .await
        .unwrap();

        let son = durumlar.lock().unwrap().last().cloned().unwrap();
        assert_eq!(
            (son.dugmeler, son.sol_x, son.sol_y, son.sol_tetik),
            (0, 0, 0, 0),
            "Terminale geçerken etkin sanal kol yuvası yerel olarak nötrlenmeli"
        );

        // Terminal açıkken gelen yeni basma olayları uygulanmamalı.
        let adet = durumlar.lock().unwrap().len();
        i.gonder(Girdi::Kol(KolDurumu {
            slot: 0,
            sira: 2,
            dugmeler: 0x2000,
            sol_x: 0,
            sol_y: 0,
            sag_x: 0,
            sag_y: 0,
            sol_tetik: 0,
            sag_tetik: 0,
        }))
        .await;
        tokio::time::sleep(Duration::from_millis(200)).await;
        assert_eq!(durumlar.lock().unwrap().len(), adet);

        // Masaüstüne dönüp nötr gönderince çalışmaya devam eder.
        i.terminal_komut(Kontrol::TerminalModu {
            ac: None,
            en: 360,
            boy: 800,
        })
        .await
        .unwrap();
        tokio::time::timeout(Duration::from_secs(10), async {
            loop {
                if matches!(i.olaylar.recv().await, Some(IzleyiciOlay::TerminalDurum { .. })) {
                    break;
                }
            }
        })
        .await
        .unwrap();
        i.gonder(Girdi::Kol(KolDurumu {
            slot: 0,
            sira: 3,
            dugmeler: 0x4000,
            sol_x: 0,
            sol_y: 0,
            sag_x: 0,
            sag_y: 0,
            sol_tetik: 0,
            sag_tetik: 0,
        }))
        .await;
        tokio::time::timeout(Duration::from_secs(10), async {
            while durumlar.lock().unwrap().last().map(|d| d.dugmeler) != Some(0x4000) {
                tokio::time::sleep(Duration::from_millis(10)).await;
            }
        })
        .await
        .unwrap();
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn terminal_erisimi_yokken_terminal_secili_takili_kalmaz() {
        let fab = Arc::new(SahteFabrika::new(64, 64));
        let girdiler = fab.girdiler.clone();
        let (_h, mut i) = oturum_kur(fab, Arc::new(|| anyhow::bail!("yok"))).await;

        i.terminal_komut(Kontrol::TerminalModu {
            ac: Some(42),
            en: 360,
            boy: 800,
        })
        .await
        .unwrap();
        let yanit = tokio::time::timeout(Duration::from_secs(10), async {
            loop {
                if let Some(IzleyiciOlay::TerminalDurum { acik, hata }) = i.olaylar.recv().await {
                    return (acik, hata);
                }
            }
        })
        .await
        .unwrap();
        assert!(!yanit.0 && yanit.1.is_some());

        i.gonder(Girdi::FareTus {
            tus: FareTusu::Sol,
            basili: true,
        })
        .await;
        tokio::time::timeout(Duration::from_secs(10), async {
            while girdiler.lock().unwrap().is_empty() {
                tokio::time::sleep(Duration::from_millis(10)).await;
            }
        })
        .await
        .unwrap();
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn yeni_terminal_aranirken_kes_beklemeden_oturumu_bitirir() {
        let fab = Arc::new(TerminalDestekliFabrika(SahteFabrika::new(64, 64)));
        let (basladi_tx, mut basladi_rx) = mpsc::channel::<()>(1);
        let basladi_tx = std::sync::Mutex::new(Some(basladi_tx));
        let (h, mut i) = oturum_kur(
            fab,
            Arc::new(move || {
                if let Some(tx) = basladi_tx.lock().unwrap().take() {
                    let _ = tx.try_send(());
                }
                std::thread::sleep(Duration::from_secs(5));
                anyhow::bail!("zaman asimi")
            }),
        )
        .await;

        i.terminal_komut(Kontrol::TerminalModu {
            ac: Some(crate::terminal::YENI_TERMINAL),
            en: 360,
            boy: 800,
        })
        .await
        .unwrap();
        tokio::time::timeout(Duration::from_secs(5), basladi_rx.recv())
            .await
            .expect("Arama başlamadı")
            .unwrap();

        let t0 = std::time::Instant::now();
        h.komut(HostKomut::Kes).await;
        let kopus = tokio::time::timeout(Duration::from_secs(2), async {
            loop {
                if let Some(IzleyiciOlay::Koptu { sebep }) = i.olaylar.recv().await {
                    return sebep;
                }
            }
        })
        .await
        .expect("Kes komutu 5 sn terminal aramasını beklememeli");
        assert!(t0.elapsed() < Duration::from_secs(2), "Geç kesildi: {:?}", t0.elapsed());
        assert!(!kopus.is_empty());
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn yeni_terminal_iptal_edilirse_gec_gelen_sonuc_uygulanmaz() {
        let fab = Arc::new(TerminalDestekliFabrika(SahteFabrika::new(64, 64)));
        let (basladi_tx, mut basladi_rx) = mpsc::channel::<()>(1);
        let basladi_tx = std::sync::Mutex::new(Some(basladi_tx));
        let (bitti_tx, bitti_rx) = std::sync::mpsc::channel::<()>();
        let bitti_rx = std::sync::Mutex::new(Some(bitti_rx));
        let (_h, mut i) = oturum_kur(
            fab,
            Arc::new(move || {
                if let Some(tx) = basladi_tx.lock().unwrap().take() {
                    let _ = tx.try_send(());
                }
                if let Some(rx) = bitti_rx.lock().unwrap().take() {
                    let _ = rx.recv_timeout(Duration::from_secs(5));
                }
                Ok(0)
            }),
        )
        .await;

        i.terminal_komut(Kontrol::TerminalModu {
            ac: Some(crate::terminal::YENI_TERMINAL),
            en: 360,
            boy: 800,
        })
        .await
        .unwrap();
        tokio::time::timeout(Duration::from_secs(5), basladi_rx.recv())
            .await
            .unwrap()
            .unwrap();

        // Arama bitmeden masaüstüne dönülür ve eski arama ardından sonuç üretir.
        i.terminal_komut(Kontrol::TerminalModu {
            ac: None,
            en: 360,
            boy: 800,
        })
        .await
        .unwrap();
        tokio::time::timeout(Duration::from_secs(5), async {
            loop {
                if matches!(
                    i.olaylar.recv().await,
                    Some(IzleyiciOlay::TerminalDurum { acik: false, hata: None })
                ) {
                    break;
                }
            }
        })
        .await
        .unwrap();

        let _ = bitti_tx.send(());
        tokio::time::sleep(Duration::from_millis(150)).await;
        // Masaüstü kareleri akmaya devam etmeli ve geç gelen TerminalDurum açmamalı.
        let mut kare_goruldu = false;
        let bitis = std::time::Instant::now() + Duration::from_secs(2);
        while std::time::Instant::now() < bitis {
            match tokio::time::timeout(Duration::from_millis(200), i.olaylar.recv()).await {
                Ok(Some(IzleyiciOlay::TerminalDurum { .. })) => {
                    panic!("İptal edilen neslin geç sonucu TerminalDurum göndermemeli");
                }
                Ok(Some(IzleyiciOlay::Kare { .. })) => {
                    kare_goruldu = true;
                    break;
                }
                _ => {}
            }
        }
        assert!(kare_goruldu, "Masaüstü akışı sürmeli");
    }

    #[test]
    fn terminal_modunda_ortulen_masaustu_yerine_yuzey_alinir_ve_hatada_duraklar() {
        let terminal = Arc::new(std::sync::Mutex::new(TerminalYayini {
            secili: true,
            nesil: 3,
            ..Default::default()
        }));
        let (hata_tx, mut hata_rx) = mpsc::channel(1);
        let mut kaynak = None;
        let yesil = crate::goruntu::Goruntu {
            genislik: 2,
            yukseklik: 2,
            rgba: vec![0, 255, 0, 255].repeat(4),
        };
        let alan = crate::terminal::Alan { x: 10, y: 20, en: 2, boy: 2 };

        let kare = terminal_kare_hazirla(
            &terminal,
            &hata_tx,
            3,
            Some((123, 456)),
            &mut kaynak,
            |id, pid, _| {
                assert_eq!((id, pid), (123, 456));
                Ok((yesil.clone(), alan, 999))
            },
        )
        .expect("Terminal yüzeyi dönmeli");
        assert_eq!((kare.0.rgba, kare.1, kare.2), (yesil.rgba, 999, 3));
        assert_eq!(terminal.lock().unwrap().alan, Some(alan));
        assert!(hata_rx.try_recv().is_err());

        // Yüzey yakalama başarısız olunca masaüstü dönmez, yayın duraklar ve hata bildirilir.
        let durakladi = terminal_kare_hazirla(
            &terminal,
            &hata_tx,
            3,
            Some((123, 456)),
            &mut kaynak,
            |_, _, _| anyhow::bail!("yüzey yok"),
        );
        assert!(durakladi.is_none());
        assert_eq!(terminal.lock().unwrap().alan, None);
        assert_eq!(hata_rx.try_recv().ok(), Some(3));
    }

    #[test]
    fn boyut_uyusmazliginda_kare_atlanir_ve_pencere_kapaninca_durur() {
        let terminal = Arc::new(std::sync::Mutex::new(TerminalYayini {
            secili: true,
            nesil: 5,
            ..Default::default()
        }));
        let (hata_tx, mut hata_rx) = mpsc::channel(2);
        let mut kaynak = None;
        let kare_g = |deger: u8| crate::goruntu::Goruntu {
            genislik: 2,
            yukseklik: 2,
            rgba: vec![deger, 0, 0, 255].repeat(4),
        };
        let alan1 = crate::terminal::Alan { x: 0, y: 0, en: 2, boy: 2 };
        let alan2 = crate::terminal::Alan { x: 10, y: 10, en: 4, boy: 4 };

        assert!(terminal_kare_hazirla(
            &terminal,
            &hata_tx,
            5,
            Some((77, 888)),
            &mut kaynak,
            |_, _, _| Ok((kare_g(1), alan1, 100)),
        )
        .is_some());
        assert_eq!(terminal.lock().unwrap_or_else(|e| e.into_inner()).alan, Some(alan1));

        // Sürükleme sırasında geçici boyut uyuşmazlığı kareyi atlar, giriş alanını sıfırlar, oturumu kapatmaz.
        for mesaj in [
            "Terminal boyutu değişti, yeniden seç.",
            "Terminal görünmüyor, yeniden seç.",
        ] {
            let atlanan = terminal_kare_hazirla(
                &terminal,
                &hata_tx,
                5,
                Some((77, 888)),
                &mut kaynak,
                |_, _, _| anyhow::bail!("{mesaj}"),
            );
            assert!(atlanan.is_none());
            assert_eq!(terminal.lock().unwrap_or_else(|e| e.into_inner()).alan, None);
            assert!(hata_rx.try_recv().is_err(), "Geçici boyut hatası oturumu kapatmamalı");
        }

        // Aynı pencere ve süreç için ölçüler yeniden eşleşince yayın kaldığı yerden sürer.
        let devam = terminal_kare_hazirla(
            &terminal,
            &hata_tx,
            5,
            Some((77, 888)),
            &mut kaynak,
            |id, pid, _| {
                assert_eq!((id, pid), (77, 888));
                Ok((kare_g(2), alan2, 200))
            },
        )
        .expect("Ölçü eşleşince yayın devam etmeli");
        assert_eq!((devam.1, devam.2), (200, 5));
        assert_eq!(terminal.lock().unwrap_or_else(|e| e.into_inner()).alan, Some(alan2));
        assert!(hata_rx.try_recv().is_err());

        // Kapanan veya PID'i değişen pencere yine hata kanalından bildirilir.
        let kapandi = terminal_kare_hazirla(
            &terminal,
            &hata_tx,
            5,
            Some((77, 888)),
            &mut kaynak,
            |_, _, _| anyhow::bail!("Terminal kapanmış, yeniden seç."),
        );
        assert!(kapandi.is_none());
        assert_eq!(terminal.lock().unwrap_or_else(|e| e.into_inner()).alan, None);
        assert_eq!(hata_rx.try_recv().ok(), Some(5));
    }
}

#[cfg(test)]
mod google_kanit_yenileme_testleri {
    use super::*;
    use crate::google::{anahtar_nonce, test_imzali_kanit, test_jwks};
    use crate::google_baglanti::{self, Erisim};
    use crate::google_drive::{CihazKaydi, DriveDizin};
    use crate::izleyici::{self, IzleyiciOlay};
    use crate::platform::sahte::SahteFabrika;
    use base64::{engine::general_purpose::URL_SAFE_NO_PAD, Engine};
    use std::sync::atomic::AtomicI64;
    use tokio::io::{AsyncReadExt, AsyncWriteExt};

    const SIMDI: i64 = 1_700_000_100;

    fn test_nonce(host: &str, izleyici: &str) -> String {
        format!(
            "{}.{}",
            anahtar_nonce(host, izleyici),
            URL_SAFE_NO_PAD.encode([7u8; 32])
        )
    }

    async fn sahte_drive_sunucusu(
        sub: String,
        host_kayit: CihazKaydi,
        viewer_kayit: CihazKaydi,
        viewer_aktif: Arc<AtomicBool>,
        saat: Arc<AtomicI64>,
    ) -> String {
        use std::sync::atomic::{AtomicU64, AtomicUsize};
        sahte_drive_sunucusu_kontrollu(
            sub,
            host_kayit,
            viewer_kayit,
            viewer_aktif,
            saat,
            Arc::new(AtomicU64::new(0)),
            Arc::new(AtomicUsize::new(0)),
        )
        .await
    }

    async fn sahte_drive_sunucusu_kontrollu(
        sub: String,
        host_kayit: CihazKaydi,
        viewer_kayit: CihazKaydi,
        viewer_aktif: Arc<AtomicBool>,
        saat: Arc<AtomicI64>,
        gecikme_ms: Arc<std::sync::atomic::AtomicU64>,
        hata_sayaci: Arc<std::sync::atomic::AtomicUsize>,
    ) -> String {
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let url = format!("http://{}", listener.local_addr().unwrap());
        tokio::spawn(async move {
            while let Ok((mut stream, _)) = listener.accept().await {
                let sub = sub.clone();
                let mut host_kayit = host_kayit.clone();
                let mut viewer_kayit = viewer_kayit.clone();
                let viewer_aktif = viewer_aktif.clone();
                let saat = saat.clone();
                let geccikme = gecikme_ms.clone();
                let hata = hata_sayaci.clone();
                tokio::spawn(async move {
                    let mut req = Vec::new();
                    let mut buf = [0u8; 4096];
                    loop {
                        let Ok(n) = stream.read(&mut buf).await else { return };
                        if n == 0 {
                            return;
                        }
                        req.extend_from_slice(&buf[..n]);
                        if req.windows(4).any(|w| w == b"\r\n\r\n") || req.len() > 16384 {
                            break;
                        }
                    }
                    let ms = geccikme.load(Ordering::Relaxed);
                    if ms > 0 {
                        tokio::time::sleep(Duration::from_millis(ms)).await;
                    }
                    if hata
                        .fetch_update(Ordering::SeqCst, Ordering::SeqCst, |v| v.checked_sub(1))
                        .is_ok()
                    {
                        let body = "{}";
                        let resp = format!(
                            "HTTP/1.1 500 Internal Server Error\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{body}",
                            body.len()
                        );
                        let _ = stream.write_all(resp.as_bytes()).await;
                        return;
                    }
                    let line = String::from_utf8_lossy(&req)
                        .lines()
                        .next()
                        .unwrap_or_default()
                        .to_owned();
                    let path = line.split_whitespace().nth(1).unwrap_or_default();
                    let simdi = saat.load(Ordering::Relaxed);
                    host_kayit.son_gorulme = simdi;
                    viewer_kayit.son_gorulme = simdi;
                    let _ = &sub;
                    let (status, body) = if path.starts_with("/files/f0") {
                        ("200 OK", serde_json::to_string(&host_kayit).unwrap())
                    } else if path.starts_with("/files/f1") {
                        if viewer_aktif.load(Ordering::SeqCst) {
                            ("200 OK", serde_json::to_string(&viewer_kayit).unwrap())
                        } else {
                            ("404 Not Found", "{}".into())
                        }
                    } else if path.starts_with("/files") {
                        let mut files = vec![serde_json::json!({
                            "id": "f0",
                            "name": format!("afudesk-device-{}.json", host_kayit.izleyici),
                        })];
                        if viewer_aktif.load(Ordering::SeqCst) {
                            files.push(serde_json::json!({
                                "id": "f1",
                                "name": format!("afudesk-device-{}.json", viewer_kayit.izleyici),
                            }));
                        }
                        ("200 OK", serde_json::json!({ "files": files }).to_string())
                    } else {
                        ("404 Not Found", "{}".into())
                    };
                    let resp = format!(
                        "HTTP/1.1 {status}\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{body}",
                        body.len()
                    );
                    let _ = stream.write_all(resp.as_bytes()).await;
                });
            }
        });
        url
    }

    struct Temizle(Vec<String>);
    impl Drop for Temizle {
        fn drop(&mut self) {
            for k in &self.0 {
                google_baglanti::kapat(k);
            }
        }
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn izleyici_kaniti_yenilenince_oturum_sure_sonrasinda_da_suruyor_ve_kaldirilinca_biter() {
        let (jwks, web) = test_jwks();
        let saat = Arc::new(AtomicI64::new(SIMDI));
        let viewer_aktif = Arc::new(AtomicBool::new(true));

        let host_gizli = iroh::SecretKey::from_bytes(&[91u8; 32]);
        let host_id = ag::kimlik_metni(host_gizli.public());
        let host_izleyici_id = ag::kimlik_metni(iroh::SecretKey::from_bytes(&[92u8; 32]).public());

        let viewer_dir = tempfile::tempdir().unwrap();
        let viewer_izleyici = kimlik::yukle_veya_uret(&viewer_dir.path().join(kimlik::IZLEYICI_DOSYASI)).unwrap();
        let viewer_izleyici_id = ag::kimlik_metni(viewer_izleyici.kimlik());
        let viewer_host_id = ag::kimlik_metni(iroh::SecretKey::from_bytes(&[93u8; 32]).public());

        let ep = ag::uc_nokta_kimlikli(Kurulum::YalnizYerel, true, Some(host_gizli), Some(vec![]))
            .await
            .unwrap();
        let (adresler, _) = adresleri_topla(&ep, Kurulum::YalnizYerel, &[]);

        let host_kayit = CihazKaydi {
            v: 1,
            sub: "test-account".into(),
            host: host_id.clone(),
            izleyici: host_izleyici_id.clone(),
            ad: "Ev PC".into(),
            platform: "windows".into(),
            adresler,
            relaylar: vec![],
            son_gorulme: SIMDI,
            erisim: true,
        };
        let viewer_kayit = CihazKaydi {
            v: 1,
            sub: "test-account".into(),
            host: viewer_host_id.clone(),
            izleyici: viewer_izleyici_id.clone(),
            ad: "Telefon".into(),
            platform: "android".into(),
            adresler: vec![],
            relaylar: vec![],
            son_gorulme: SIMDI,
            erisim: true,
        };

        let drive_url = sahte_drive_sunucusu(
            "test-account".into(),
            host_kayit.clone(),
            viewer_kayit.clone(),
            viewer_aktif.clone(),
            saat.clone(),
        )
        .await;
        let _temizle = Temizle(vec![host_id.clone(), viewer_host_id.clone()]);

        let host_token = test_imzali_kanit(|c| {
            c["nonce"] = test_nonce(&host_id, &host_izleyici_id).into();
            c["exp"] = (SIMDI + 3600).into();
        });
        let host_erisim = Erisim::test_icin(
            host_token,
            DriveDizin::test_icin(
                "tok-h".into(),
                "test-account".into(),
                format!("{drive_url}/files"),
                format!("{drive_url}/upload"),
            ),
            host_kayit,
            vec![web.into()],
            jwks.into(),
            saat.clone(),
        )
        .unwrap();
        google_baglanti::etkinlestir(host_erisim);

        let viewer_token_1 = test_imzali_kanit(|c| {
            c["nonce"] = test_nonce(&viewer_host_id, &viewer_izleyici_id).into();
            c["exp"] = (SIMDI + 60).into();
        });
        let viewer_erisim_1 = Erisim::test_icin(
            viewer_token_1,
            DriveDizin::test_icin(
                "tok-v1".into(),
                "test-account".into(),
                format!("{drive_url}/files"),
                format!("{drive_url}/upload"),
            ),
            viewer_kayit.clone(),
            vec![web.into()],
            jwks.into(),
            saat.clone(),
        )
        .unwrap();
        google_baglanti::etkinlestir(viewer_erisim_1.clone());

        let (olay_tx, _olay_rx) = mpsc::channel(16);
        let (_komut_tx, mut komut_rx) = mpsc::channel(4);
        let (_durdur_tx, mut durdur_rx) = oneshot::channel();
        let fab: Arc<dyn Fabrika> = Arc::new(SahteFabrika::new(80, 60));
        let klasor = tempfile::tempdir().unwrap();
        let kod_acik = AtomicBool::new(false);
        let yeni_terminal: Arc<dyn Fn() -> Result<u64> + Send + Sync> =
            Arc::new(|| anyhow::bail!("yok"));
        let host_id_gorev = host_id.clone();
        let ep_gorev = ep.clone();
        let host_gorev = tokio::spawn(async move {
            let baglanti = ep_gorev.accept().await.unwrap().await.unwrap();
            oturum_aralikli(
                &host_id_gorev,
                &baglanti,
                Giris::Yeni {
                    bilet: "unused",
                    kayit: None,
                },
                &fab,
                klasor.path(),
                &kod_acik,
                &olay_tx,
                &mut komut_rx,
                &mut durdur_rx,
                &yeni_terminal,
                Duration::from_millis(40),
            )
            .await
        });

        let mut i = izleyici::google_baglan(
            &viewer_erisim_1,
            &host_id,
            viewer_dir.path(),
            "Telefon",
            None,
        )
        .await
        .unwrap();

        // Kabul + ilk KanitYenile isteği (token_1 60 sn içinde doluyor) gelir.
        let mut kabul_goruldu = false;
        let mut kanit_yenile_goruldu = false;
        tokio::time::timeout(Duration::from_secs(10), async {
            while !(kabul_goruldu && kanit_yenile_goruldu) {
                match i.olaylar.recv().await.expect("olay") {
                    IzleyiciOlay::Kabul { .. } => kabul_goruldu = true,
                    IzleyiciOlay::KanitYenile => kanit_yenile_goruldu = true,
                    _ => {}
                }
            }
        })
        .await
        .expect("Kabul ve KanitYenile bekleniyordu");

        // İzleyici hesabı yenilenir; yeni kanıt aynı QUIC bağlantısından host'a aktarılır.
        let viewer_token_2 = test_imzali_kanit(|c| {
            c["nonce"] = test_nonce(&viewer_host_id, &viewer_izleyici_id).into();
            c["exp"] = (SIMDI + 3600).into();
        });
        let viewer_erisim_2 = Erisim::test_icin(
            viewer_token_2,
            DriveDizin::test_icin(
                "tok-v2".into(),
                "test-account".into(),
                format!("{drive_url}/files"),
                format!("{drive_url}/upload"),
            ),
            viewer_kayit,
            vec![web.into()],
            jwks.into(),
            saat.clone(),
        )
        .unwrap();
        google_baglanti::etkinlestir(viewer_erisim_2);

        // Host'un yeni kanıtı alıp doğrulaması için birkaç 40ms denetim aralığı bekle.
        tokio::time::sleep(Duration::from_millis(200)).await;

        // İlk token (SIMDI + 60) artık süresi dolmuş durumda, ancak taze token (SIMDI + 3600) geçerli!
        saat.store(SIMDI + 120, Ordering::Relaxed);
        tokio::time::sleep(Duration::from_millis(200)).await;
        assert!(!host_gorev.is_finished(), "Taze kanıt ile oturum açık kalmalı");
        let mut kare_goruldu = false;
        tokio::time::timeout(Duration::from_secs(5), async {
            while let Ok(olay) = i.olaylar.try_recv() {
                if matches!(olay, IzleyiciOlay::Koptu { .. }) {
                    panic!("Geçerli yenilenmiş kanıtla bağlantı kopmamalı");
                }
                if matches!(olay, IzleyiciOlay::Kare { .. }) {
                    kare_goruldu = true;
                }
            }
            while !kare_goruldu {
                match i.olaylar.recv().await.expect("olay") {
                    IzleyiciOlay::Kare { .. } => kare_goruldu = true,
                    IzleyiciOlay::Koptu { sebep } => {
                        panic!("Geçerli yenilenmiş kanıtla bağlantı kopmamalı: {sebep}")
                    }
                    _ => {}
                }
            }
        })
        .await
        .expect("Oturum kare taşımayı sürdürmeli");

        // Cihaz Drive'dan kaldırıldığında bir sonraki denetim oturumu kapatır.
        viewer_aktif.store(false, Ordering::SeqCst);
        let koptu_sebep = tokio::time::timeout(Duration::from_secs(10), async {
            loop {
                if let Some(IzleyiciOlay::Koptu { sebep }) = i.olaylar.recv().await {
                    return sebep;
                }
            }
        })
        .await
        .expect("Drive kaydı kaldırılınca oturum kapanmalı");
        assert!(
            koptu_sebep.contains("erişimi sona erdi"),
            "{koptu_sebep}"
        );
        let _ = host_gorev.await.unwrap();
        ep.close().await;
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn gecersiz_veya_farkli_hesap_kaniti_saklanan_kaniti_degistirmez() {
        let (jwks, web) = test_jwks();
        let saat = Arc::new(AtomicI64::new(SIMDI));
        let viewer_aktif = Arc::new(AtomicBool::new(true));

        let host_gizli = iroh::SecretKey::from_bytes(&[94u8; 32]);
        let host_id = ag::kimlik_metni(host_gizli.public());
        let host_izleyici_id = ag::kimlik_metni(iroh::SecretKey::from_bytes(&[95u8; 32]).public());

        let viewer_gizli = iroh::SecretKey::from_bytes(&[96u8; 32]);
        let viewer_izleyici_id = ag::kimlik_metni(viewer_gizli.public());
        let viewer_host_id = ag::kimlik_metni(iroh::SecretKey::from_bytes(&[97u8; 32]).public());

        let ep_host = ag::uc_nokta_kimlikli(Kurulum::YalnizYerel, true, Some(host_gizli), Some(vec![]))
            .await
            .unwrap();
        let (adresler, _) = adresleri_topla(&ep_host, Kurulum::YalnizYerel, &[]);
        let host_kayit = CihazKaydi {
            v: 1,
            sub: "test-account".into(),
            host: host_id.clone(),
            izleyici: host_izleyici_id.clone(),
            ad: "Ev PC".into(),
            platform: "windows".into(),
            adresler: adresler.clone(),
            relaylar: vec![],
            son_gorulme: SIMDI,
            erisim: true,
        };
        let viewer_kayit = CihazKaydi {
            v: 1,
            sub: "test-account".into(),
            host: viewer_host_id.clone(),
            izleyici: viewer_izleyici_id.clone(),
            ad: "Telefon".into(),
            platform: "android".into(),
            adresler: vec![],
            relaylar: vec![],
            son_gorulme: SIMDI,
            erisim: true,
        };
        let drive_url = sahte_drive_sunucusu(
            "test-account".into(),
            host_kayit.clone(),
            viewer_kayit,
            viewer_aktif,
            saat.clone(),
        )
        .await;
        let _temizle = Temizle(vec![host_id.clone()]);
        let host_token = test_imzali_kanit(|c| {
            c["nonce"] = test_nonce(&host_id, &host_izleyici_id).into();
            c["exp"] = (SIMDI + 3600).into();
        });
        let host_erisim = Erisim::test_icin(
            host_token,
            DriveDizin::test_icin(
                "tok-h".into(),
                "test-account".into(),
                format!("{drive_url}/files"),
                format!("{drive_url}/upload"),
            ),
            host_kayit,
            vec![web.into()],
            jwks.into(),
            saat.clone(),
        )
        .unwrap();
        google_baglanti::etkinlestir(host_erisim);

        let (olay_tx, _olay_rx) = mpsc::channel(16);
        let (_komut_tx, mut komut_rx) = mpsc::channel(4);
        let (_durdur_tx, mut durdur_rx) = oneshot::channel();
        let fab: Arc<dyn Fabrika> = Arc::new(SahteFabrika::new(80, 60));
        let klasor = tempfile::tempdir().unwrap();
        let kod_acik = AtomicBool::new(false);
        let yeni_terminal: Arc<dyn Fn() -> Result<u64> + Send + Sync> =
            Arc::new(|| anyhow::bail!("yok"));
        let host_id_gorev = host_id.clone();
        let ep_host_gorev = ep_host.clone();
        let host_gorev = tokio::spawn(async move {
            let baglanti = ep_host_gorev.accept().await.unwrap().await.unwrap();
            oturum_aralikli(
                &host_id_gorev,
                &baglanti,
                Giris::Yeni {
                    bilet: "unused",
                    kayit: None,
                },
                &fab,
                klasor.path(),
                &kod_acik,
                &olay_tx,
                &mut komut_rx,
                &mut durdur_rx,
                &yeni_terminal,
                Duration::from_millis(40),
            )
            .await
        });

        let ep_viewer = ag::uc_nokta_kimlikli(
            Kurulum::YalnizYerel,
            false,
            Some(viewer_gizli),
            Some(vec![]),
        )
        .await
        .unwrap();
        let hedef = ag::hedef_adres(&host_id, &adresler, &[]).unwrap();
        let conn = ag::baglan(&ep_viewer, hedef, Duration::from_secs(5))
            .await
            .unwrap();
        let (mut w, mut r) = conn.open_bi().await.unwrap();

        let ilk_kanit = test_imzali_kanit(|c| {
            c["nonce"] = test_nonce(&viewer_host_id, &viewer_izleyici_id).into();
            c["exp"] = (SIMDI + 60).into();
        });
        protokol::yaz(
            &mut w,
            &Kontrol::MerhabaGoogle {
                kanit: google_baglanti::Kanit(ilk_kanit),
                ad: "Telefon".into(),
            },
        )
        .await
        .unwrap();

        // Kabul al.
        loop {
            match protokol::oku::<_, Kontrol>(&mut r).await.unwrap().unwrap() {
                Kontrol::Kabul { .. } => break,
                Kontrol::DevamJetonu(_) => {}
                _ => {}
            }
        }

        // Farklı hesap, farklı cihaz nonce'u ve süresi dolmuş sahte kanıtlar gönder; hiçbiri kabul edilmemeli.
        let farkli_hesap = test_imzali_kanit(|c| {
            c["sub"] = "baska-hesap".into();
            c["nonce"] = test_nonce(&viewer_host_id, &viewer_izleyici_id).into();
            c["exp"] = (SIMDI + 3600).into();
        });
        let farkli_cihaz = test_imzali_kanit(|c| {
            c["nonce"] = test_nonce(&viewer_host_id, "baska-cihaz").into();
            c["exp"] = (SIMDI + 3600).into();
        });
        let suresi_dolmus = test_imzali_kanit(|c| {
            c["nonce"] = test_nonce(&viewer_host_id, &viewer_izleyici_id).into();
            c["exp"] = (SIMDI - 1).into();
        });
        for kotu in [farkli_hesap, farkli_cihaz, suresi_dolmus] {
            protokol::yaz(
                &mut w,
                &Kontrol::MerhabaGoogle {
                    kanit: google_baglanti::Kanit(kotu),
                    ad: "Telefon".into(),
                },
            )
            .await
            .unwrap();
            tokio::time::sleep(Duration::from_millis(60)).await;
        }

        // İlk kanıt henüz dolmadı → sahte yenileme denemeleri saklı kanıtı bozmamış ve oturum açık.
        assert!(!host_gorev.is_finished());

        // İlk kanıtın süresi dolduğunda, sahte kanıtların hiçbiri yerine geçmediği için oturum kapanır.
        saat.store(SIMDI + 120, Ordering::Relaxed);
        let sonuc = tokio::time::timeout(Duration::from_secs(5), host_gorev)
            .await
            .expect("Süresi dolan ilk kanıtla oturum kapanmalı")
            .unwrap();
        assert!(matches!(sonuc, Oturum::Bitti(m) if m.contains("erişimi sona erdi")));
        ep_viewer.close().await;
        ep_host.close().await;
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn ikinci_merhaba_google_yarisinda_son_kanit_kaybolmaz() {
        use std::sync::atomic::{AtomicU64, AtomicUsize};
        let (jwks, web) = test_jwks();
        let saat = Arc::new(AtomicI64::new(SIMDI));
        let viewer_aktif = Arc::new(AtomicBool::new(true));
        let gecikme_ms = Arc::new(AtomicU64::new(0));
        let hata_sayaci = Arc::new(AtomicUsize::new(0));

        let host_gizli = iroh::SecretKey::from_bytes(&[98u8; 32]);
        let host_id = ag::kimlik_metni(host_gizli.public());
        let host_izleyici_id = ag::kimlik_metni(iroh::SecretKey::from_bytes(&[99u8; 32]).public());
        let viewer_gizli = iroh::SecretKey::from_bytes(&[100u8; 32]);
        let viewer_izleyici_id = ag::kimlik_metni(viewer_gizli.public());
        let viewer_host_id = ag::kimlik_metni(iroh::SecretKey::from_bytes(&[101u8; 32]).public());

        let ep_host = ag::uc_nokta_kimlikli(Kurulum::YalnizYerel, true, Some(host_gizli), Some(vec![]))
            .await
            .unwrap();
        let (adresler, _) = adresleri_topla(&ep_host, Kurulum::YalnizYerel, &[]);
        let host_kayit = CihazKaydi {
            v: 1,
            sub: "test-account".into(),
            host: host_id.clone(),
            izleyici: host_izleyici_id.clone(),
            ad: "Ev PC".into(),
            platform: "windows".into(),
            adresler: adresler.clone(),
            relaylar: vec![],
            son_gorulme: SIMDI,
            erisim: true,
        };
        let viewer_kayit = CihazKaydi {
            v: 1,
            sub: "test-account".into(),
            host: viewer_host_id.clone(),
            izleyici: viewer_izleyici_id.clone(),
            ad: "Telefon".into(),
            platform: "android".into(),
            adresler: vec![],
            relaylar: vec![],
            son_gorulme: SIMDI,
            erisim: true,
        };
        let drive_url = sahte_drive_sunucusu_kontrollu(
            "test-account".into(),
            host_kayit.clone(),
            viewer_kayit,
            viewer_aktif,
            saat.clone(),
            gecikme_ms.clone(),
            hata_sayaci,
        )
        .await;
        let _temizle = Temizle(vec![host_id.clone()]);
        let host_token = test_imzali_kanit(|c| {
            c["nonce"] = test_nonce(&host_id, &host_izleyici_id).into();
            c["exp"] = (SIMDI + 3600).into();
        });
        let host_erisim = Erisim::test_icin(
            host_token,
            DriveDizin::test_icin(
                "tok-h".into(),
                "test-account".into(),
                format!("{drive_url}/files"),
                format!("{drive_url}/upload"),
            ),
            host_kayit,
            vec![web.into()],
            jwks.into(),
            saat.clone(),
        )
        .unwrap();
        google_baglanti::etkinlestir(host_erisim);

        let (olay_tx, _olay_rx) = mpsc::channel(16);
        let (_komut_tx, mut komut_rx) = mpsc::channel(4);
        let (_durdur_tx, mut durdur_rx) = oneshot::channel();
        let fab: Arc<dyn Fabrika> = Arc::new(SahteFabrika::new(80, 60));
        let klasor = tempfile::tempdir().unwrap();
        let kod_acik = AtomicBool::new(false);
        let yeni_terminal: Arc<dyn Fn() -> Result<u64> + Send + Sync> =
            Arc::new(|| anyhow::bail!("yok"));
        let host_id_gorev = host_id.clone();
        let ep_host_gorev = ep_host.clone();
        let host_gorev = tokio::spawn(async move {
            let baglanti = ep_host_gorev.accept().await.unwrap().await.unwrap();
            oturum_aralikli(
                &host_id_gorev,
                &baglanti,
                Giris::Yeni {
                    bilet: "unused",
                    kayit: None,
                },
                &fab,
                klasor.path(),
                &kod_acik,
                &olay_tx,
                &mut komut_rx,
                &mut durdur_rx,
                &yeni_terminal,
                Duration::from_millis(400),
            )
            .await
        });

        let ep_viewer = ag::uc_nokta_kimlikli(
            Kurulum::YalnizYerel,
            false,
            Some(viewer_gizli),
            Some(vec![]),
        )
        .await
        .unwrap();
        let hedef = ag::hedef_adres(&host_id, &adresler, &[]).unwrap();
        let conn = ag::baglan(&ep_viewer, hedef, Duration::from_secs(5))
            .await
            .unwrap();
        let (mut w, mut r) = conn.open_bi().await.unwrap();

        let ilk_kanit = test_imzali_kanit(|c| {
            c["nonce"] = test_nonce(&viewer_host_id, &viewer_izleyici_id).into();
            c["exp"] = (SIMDI + 60).into();
        });
        protokol::yaz(
            &mut w,
            &Kontrol::MerhabaGoogle {
                kanit: google_baglanti::Kanit(ilk_kanit),
                ad: "Telefon".into(),
            },
        )
        .await
        .unwrap();
        loop {
            if matches!(protokol::oku::<_, Kontrol>(&mut r).await.unwrap().unwrap(), Kontrol::Kabul { .. }) {
                break;
            }
        }
        protokol::yaz(
            &mut w,
            &Kontrol::SaatSor {
                izleyici_ms: protokol::KANIT_SOR,
            },
        )
        .await
        .unwrap();

        // İlk yeni kanıt (kısa ömürlü) doğrulanırken ikinci yeni kanıt (uzun ömürlü) gelsin.
        gecikme_ms.store(120, Ordering::Relaxed);
        let kisa_kanit = test_imzali_kanit(|c| {
            c["nonce"] = test_nonce(&viewer_host_id, &viewer_izleyici_id).into();
            c["exp"] = (SIMDI + 70).into();
        });
        let taze_kanit = test_imzali_kanit(|c| {
            c["nonce"] = test_nonce(&viewer_host_id, &viewer_izleyici_id).into();
            c["exp"] = (SIMDI + 3600).into();
        });
        let taze_iz = kanit_iz(&taze_kanit);
        protokol::yaz(
            &mut w,
            &Kontrol::MerhabaGoogle {
                kanit: google_baglanti::Kanit(kisa_kanit),
                ad: "Telefon".into(),
            },
        )
        .await
        .unwrap();
        tokio::time::sleep(Duration::from_millis(20)).await;
        protokol::yaz(
            &mut w,
            &Kontrol::MerhabaGoogle {
                kanit: google_baglanti::Kanit(taze_kanit),
                ad: "Telefon".into(),
            },
        )
        .await
        .unwrap();
        gecikme_ms.store(0, Ordering::Relaxed);

        tokio::time::timeout(Duration::from_secs(5), async {
            loop {
                if let Kontrol::SaatCevap {
                    izleyici_ms: protokol::KANIT_SOR,
                    host_ms,
                } = protokol::oku::<_, Kontrol>(&mut r).await.unwrap().unwrap()
                {
                    if host_ms == taze_iz {
                        break;
                    }
                }
            }
        })
        .await
        .expect("Bekleyen son kanıt doğrulanıp onaylanmalı");

        // Kısa ömürlü ilk iki kanıt (60 ve 70) dolmuş durumda; taze kanıt (3600) oturumu açık tutmalı.
        saat.store(SIMDI + 120, Ordering::Relaxed);
        tokio::time::sleep(Duration::from_millis(900)).await;
        assert!(!host_gorev.is_finished(), "Sıraya alınan son kanıt oturumu açık tutmalı");

        protokol::yaz(&mut w, &Kontrol::Kapat("test bitti".into())).await.unwrap();
        let _ = tokio::time::timeout(Duration::from_secs(5), host_gorev).await.unwrap();
        ep_viewer.close().await;
        ep_host.close().await;
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn yetki_bilgisi_gecici_hatasindan_sonra_izleyici_kaniti_yeniden_gonderir() {
        use std::sync::atomic::{AtomicU64, AtomicUsize};
        let (jwks, web) = test_jwks();
        let saat = Arc::new(AtomicI64::new(SIMDI));
        let viewer_aktif = Arc::new(AtomicBool::new(true));
        let hata_sayaci = Arc::new(AtomicUsize::new(0));

        let host_gizli = iroh::SecretKey::from_bytes(&[102u8; 32]);
        let host_id = ag::kimlik_metni(host_gizli.public());
        let host_izleyici_id = ag::kimlik_metni(iroh::SecretKey::from_bytes(&[103u8; 32]).public());

        let viewer_dir = tempfile::tempdir().unwrap();
        let viewer_izleyici = kimlik::yukle_veya_uret(&viewer_dir.path().join(kimlik::IZLEYICI_DOSYASI)).unwrap();
        let viewer_izleyici_id = ag::kimlik_metni(viewer_izleyici.kimlik());
        let viewer_host_id = ag::kimlik_metni(iroh::SecretKey::from_bytes(&[104u8; 32]).public());

        let ep = ag::uc_nokta_kimlikli(Kurulum::YalnizYerel, true, Some(host_gizli), Some(vec![]))
            .await
            .unwrap();
        let (adresler, _) = adresleri_topla(&ep, Kurulum::YalnizYerel, &[]);
        let host_kayit = CihazKaydi {
            v: 1,
            sub: "test-account".into(),
            host: host_id.clone(),
            izleyici: host_izleyici_id.clone(),
            ad: "Ev PC".into(),
            platform: "windows".into(),
            adresler,
            relaylar: vec![],
            son_gorulme: SIMDI,
            erisim: true,
        };
        let viewer_kayit = CihazKaydi {
            v: 1,
            sub: "test-account".into(),
            host: viewer_host_id.clone(),
            izleyici: viewer_izleyici_id.clone(),
            ad: "Telefon".into(),
            platform: "android".into(),
            adresler: vec![],
            relaylar: vec![],
            son_gorulme: SIMDI,
            erisim: true,
        };
        let drive_url = sahte_drive_sunucusu_kontrollu(
            "test-account".into(),
            host_kayit.clone(),
            viewer_kayit.clone(),
            viewer_aktif.clone(),
            saat.clone(),
            Arc::new(AtomicU64::new(0)),
            hata_sayaci.clone(),
        )
        .await;
        let _temizle = Temizle(vec![host_id.clone(), viewer_host_id.clone()]);

        let host_token = test_imzali_kanit(|c| {
            c["nonce"] = test_nonce(&host_id, &host_izleyici_id).into();
            c["exp"] = (SIMDI + 3600).into();
        });
        let host_erisim = Erisim::test_icin(
            host_token,
            DriveDizin::test_icin(
                "tok-h".into(),
                "test-account".into(),
                format!("{drive_url}/files"),
                format!("{drive_url}/upload"),
            ),
            host_kayit,
            vec![web.into()],
            jwks.into(),
            saat.clone(),
        )
        .unwrap();
        google_baglanti::etkinlestir(host_erisim);

        let viewer_token_1 = test_imzali_kanit(|c| {
            c["nonce"] = test_nonce(&viewer_host_id, &viewer_izleyici_id).into();
            c["exp"] = (SIMDI + 60).into();
        });
        let viewer_erisim_1 = Erisim::test_icin(
            viewer_token_1,
            DriveDizin::test_icin(
                "tok-v1".into(),
                "test-account".into(),
                format!("{drive_url}/files"),
                format!("{drive_url}/upload"),
            ),
            viewer_kayit.clone(),
            vec![web.into()],
            jwks.into(),
            saat.clone(),
        )
        .unwrap();
        google_baglanti::etkinlestir(viewer_erisim_1.clone());

        let (olay_tx, _olay_rx) = mpsc::channel(16);
        let (_komut_tx, mut komut_rx) = mpsc::channel(4);
        let (_durdur_tx, mut durdur_rx) = oneshot::channel();
        let fab: Arc<dyn Fabrika> = Arc::new(SahteFabrika::new(80, 60));
        let klasor = tempfile::tempdir().unwrap();
        let kod_acik = AtomicBool::new(false);
        let yeni_terminal: Arc<dyn Fn() -> Result<u64> + Send + Sync> =
            Arc::new(|| anyhow::bail!("yok"));
        let host_id_gorev = host_id.clone();
        let ep_gorev = ep.clone();
        let host_gorev = tokio::spawn(async move {
            let baglanti = ep_gorev.accept().await.unwrap().await.unwrap();
            oturum_aralikli(
                &host_id_gorev,
                &baglanti,
                Giris::Yeni {
                    bilet: "unused",
                    kayit: None,
                },
                &fab,
                klasor.path(),
                &kod_acik,
                &olay_tx,
                &mut komut_rx,
                &mut durdur_rx,
                &yeni_terminal,
                Duration::from_millis(3000),
            )
            .await
        });

        let mut i = izleyici::google_baglan(
            &viewer_erisim_1,
            &host_id,
            viewer_dir.path(),
            "Telefon",
            None,
        )
        .await
        .unwrap();

        let mut kabul_goruldu = false;
        let mut kanit_yenile_goruldu = false;
        tokio::time::timeout(Duration::from_secs(10), async {
            while !(kabul_goruldu && kanit_yenile_goruldu) {
                match i.olaylar.recv().await.expect("olay") {
                    IzleyiciOlay::Kabul { .. } => kabul_goruldu = true,
                    IzleyiciOlay::KanitYenile => kanit_yenile_goruldu = true,
                    _ => {}
                }
            }
        })
        .await
        .expect("Kabul ve KanitYenile bekleniyordu");

        // İlk yetki_bilgisi(T2) denemesini Drive 500 ile düşür (None dönsün).
        hata_sayaci.store(1, Ordering::SeqCst);
        let viewer_token_2 = test_imzali_kanit(|c| {
            c["nonce"] = test_nonce(&viewer_host_id, &viewer_izleyici_id).into();
            c["exp"] = (SIMDI + 3600).into();
        });
        let viewer_erisim_2 = Erisim::test_icin(
            viewer_token_2,
            DriveDizin::test_icin(
                "tok-v2".into(),
                "test-account".into(),
                format!("{drive_url}/files"),
                format!("{drive_url}/upload"),
            ),
            viewer_kayit,
            vec![web.into()],
            jwks.into(),
            saat.clone(),
        )
        .unwrap();
        google_baglanti::etkinlestir(viewer_erisim_2);

        // saat_olcum (~2s) ilk denemeyi gönderip 500 hatasını tüketene kadar bekle.
        tokio::time::timeout(Duration::from_secs(5), async {
            while hata_sayaci.load(Ordering::SeqCst) > 0 {
                tokio::time::sleep(Duration::from_millis(25)).await;
            }
        })
        .await
        .expect("İlk yenileme denemesi geçici hataya düşmeliydi");

        // İlk deneme sonrası 5 sn geri çekilme dolana kadar T2 tekrarlanmaz; ardından yeniden gönderilip kabul edilir.
        tokio::time::sleep(Duration::from_millis(6600)).await;

        saat.store(SIMDI + 120, Ordering::Relaxed);
        tokio::time::sleep(Duration::from_millis(3200)).await;
        assert!(!host_gorev.is_finished(), "Yeniden gönderilen taze kanıt oturumu açık tutmalı");
        while let Ok(olay) = i.olaylar.try_recv() {
            if matches!(olay, IzleyiciOlay::Koptu { .. }) {
                panic!("Yeniden gönderilen taze kanıtla bağlantı kopmamalı");
            }
        }

        i.kapat();
        let _ = tokio::time::timeout(Duration::from_secs(5), host_gorev).await.unwrap();
        ep.close().await;
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn eski_izleyici_kanit_yoklamasi_gondermediginde_kanit_sor_saat_cevabi_gonderilmez() {
        let (jwks, web) = test_jwks();
        let saat = Arc::new(AtomicI64::new(SIMDI));
        let viewer_aktif = Arc::new(AtomicBool::new(true));

        let host_gizli = iroh::SecretKey::from_bytes(&[105u8; 32]);
        let host_id = ag::kimlik_metni(host_gizli.public());
        let host_izleyici_id = ag::kimlik_metni(iroh::SecretKey::from_bytes(&[106u8; 32]).public());
        let viewer_gizli = iroh::SecretKey::from_bytes(&[107u8; 32]);
        let viewer_izleyici_id = ag::kimlik_metni(viewer_gizli.public());
        let viewer_host_id = ag::kimlik_metni(iroh::SecretKey::from_bytes(&[108u8; 32]).public());

        let ep_host =
            ag::uc_nokta_kimlikli(Kurulum::YalnizYerel, true, Some(host_gizli), Some(vec![]))
                .await
                .unwrap();
        let (adresler, _) = adresleri_topla(&ep_host, Kurulum::YalnizYerel, &[]);
        let host_kayit = CihazKaydi {
            v: 1,
            sub: "test-account".into(),
            host: host_id.clone(),
            izleyici: host_izleyici_id.clone(),
            ad: "Ev PC".into(),
            platform: "windows".into(),
            adresler: adresler.clone(),
            relaylar: vec![],
            son_gorulme: SIMDI,
            erisim: true,
        };
        let viewer_kayit = CihazKaydi {
            v: 1,
            sub: "test-account".into(),
            host: viewer_host_id.clone(),
            izleyici: viewer_izleyici_id.clone(),
            ad: "Eski Telefon".into(),
            platform: "android".into(),
            adresler: vec![],
            relaylar: vec![],
            son_gorulme: SIMDI,
            erisim: true,
        };
        let drive_url = sahte_drive_sunucusu(
            "test-account".into(),
            host_kayit.clone(),
            viewer_kayit,
            viewer_aktif,
            saat.clone(),
        )
        .await;
        let _temizle = Temizle(vec![host_id.clone()]);
        let host_token = test_imzali_kanit(|c| {
            c["nonce"] = test_nonce(&host_id, &host_izleyici_id).into();
            c["exp"] = (SIMDI + 3600).into();
        });
        let host_erisim = Erisim::test_icin(
            host_token,
            DriveDizin::test_icin(
                "tok-h".into(),
                "test-account".into(),
                format!("{drive_url}/files"),
                format!("{drive_url}/upload"),
            ),
            host_kayit,
            vec![web.into()],
            jwks.into(),
            saat.clone(),
        )
        .unwrap();
        google_baglanti::etkinlestir(host_erisim);

        let (olay_tx, _olay_rx) = mpsc::channel(16);
        let (_komut_tx, mut komut_rx) = mpsc::channel(4);
        let (_durdur_tx, mut durdur_rx) = oneshot::channel();
        let fab: Arc<dyn Fabrika> = Arc::new(SahteFabrika::new(80, 60));
        let klasor = tempfile::tempdir().unwrap();
        let kod_acik = AtomicBool::new(false);
        let yeni_terminal: Arc<dyn Fn() -> Result<u64> + Send + Sync> =
            Arc::new(|| anyhow::bail!("yok"));
        let host_id_gorev = host_id.clone();
        let ep_host_gorev = ep_host.clone();
        let host_gorev = tokio::spawn(async move {
            let baglanti = ep_host_gorev.accept().await.unwrap().await.unwrap();
            oturum_aralikli(
                &host_id_gorev,
                &baglanti,
                Giris::Yeni {
                    bilet: "unused",
                    kayit: None,
                },
                &fab,
                klasor.path(),
                &kod_acik,
                &olay_tx,
                &mut komut_rx,
                &mut durdur_rx,
                &yeni_terminal,
                Duration::from_millis(80),
            )
            .await
        });

        let ep_viewer = ag::uc_nokta_kimlikli(
            Kurulum::YalnizYerel,
            false,
            Some(viewer_gizli),
            Some(vec![]),
        )
        .await
        .unwrap();
        let hedef = ag::hedef_adres(&host_id, &adresler, &[]).unwrap();
        let conn = ag::baglan(&ep_viewer, hedef, Duration::from_secs(5))
            .await
            .unwrap();
        let (mut w, mut r) = conn.open_bi().await.unwrap();

        let ilk_kanit = test_imzali_kanit(|c| {
            c["nonce"] = test_nonce(&viewer_host_id, &viewer_izleyici_id).into();
            c["exp"] = (SIMDI + 60).into();
        });
        protokol::yaz(
            &mut w,
            &Kontrol::MerhabaGoogle {
                kanit: google_baglanti::Kanit(ilk_kanit),
                ad: "Eski Telefon".into(),
            },
        )
        .await
        .unwrap();
        loop {
            if matches!(
                protokol::oku::<_, Kontrol>(&mut r).await.unwrap().unwrap(),
                Kontrol::Kabul { .. }
            ) {
                break;
            }
        }

        // Eski izleyici yalnızca SES_SOR ve normal saat ölçümü yollar; SaatSor(KANIT_SOR) yoklaması göndermez.
        protokol::yaz(
            &mut w,
            &Kontrol::SaatSor {
                izleyici_ms: protokol::SES_SOR,
            },
        )
        .await
        .unwrap();
        let taze_kanit = test_imzali_kanit(|c| {
            c["nonce"] = test_nonce(&viewer_host_id, &viewer_izleyici_id).into();
            c["exp"] = (SIMDI + 3600).into();
        });
        protokol::yaz(
            &mut w,
            &Kontrol::MerhabaGoogle {
                kanit: google_baglanti::Kanit(taze_kanit),
                ad: "Eski Telefon".into(),
            },
        )
        .await
        .unwrap();
        protokol::yaz(
            &mut w,
            &Kontrol::SaatSor {
                izleyici_ms: 1_700_000_000_000,
            },
        )
        .await
        .unwrap();

        // Normal saat cevabı gelene kadar oku; arada asla KANIT_SOR SaatCevap gelmemeli.
        tokio::time::timeout(Duration::from_secs(5), async {
            loop {
                match protokol::oku::<_, Kontrol>(&mut r).await.unwrap().unwrap() {
                    Kontrol::SaatCevap {
                        izleyici_ms: protokol::KANIT_SOR,
                        host_ms,
                    } => {
                        panic!("Eski izleyiciye KANIT_SOR SaatCevap gönderilmemeli: host_ms={host_ms}");
                    }
                    Kontrol::SaatCevap {
                        izleyici_ms: 1_700_000_000_000,
                        ..
                    } => break,
                    _ => {}
                }
            }
        })
        .await
        .unwrap();

        // Taze kanıt yine de kabul edilmiş olmalı (ilk_kanit süresi dolunca oturum kapanmaz).
        saat.store(SIMDI + 120, Ordering::Relaxed);
        let bekle = std::time::Instant::now() + Duration::from_millis(350);
        while std::time::Instant::now() < bekle {
            if let Ok(Ok(Some(Kontrol::SaatCevap {
                izleyici_ms: protokol::KANIT_SOR,
                host_ms,
            }))) = tokio::time::timeout(Duration::from_millis(50), protokol::oku::<_, Kontrol>(&mut r)).await
            {
                panic!("Eski izleyiciye KANIT_SOR SaatCevap gönderilmemeli: host_ms={host_ms}");
            }
        }
        assert!(!host_gorev.is_finished(), "Taze kanıt eski izleyicide de kabul edilmeli");

        protokol::yaz(&mut w, &Kontrol::Kapat("test bitti".into()))
            .await
            .unwrap();
        let _ = tokio::time::timeout(Duration::from_secs(5), host_gorev)
            .await
            .unwrap();
        ep_viewer.close().await;
        ep_host.close().await;
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn eski_host_kanit_yoklamasina_saat_ile_donerse_izleyici_yeniden_gondermez() {
        use std::sync::atomic::AtomicUsize;
        let (jwks, web) = test_jwks();
        let saat = Arc::new(AtomicI64::new(SIMDI));
        let viewer_aktif = Arc::new(AtomicBool::new(true));

        let host_gizli = iroh::SecretKey::from_bytes(&[109u8; 32]);
        let host_id = ag::kimlik_metni(host_gizli.public());
        let host_izleyici_id = ag::kimlik_metni(iroh::SecretKey::from_bytes(&[110u8; 32]).public());
        let viewer_dir = tempfile::tempdir().unwrap();
        let viewer_izleyici =
            kimlik::yukle_veya_uret(&viewer_dir.path().join(kimlik::IZLEYICI_DOSYASI)).unwrap();
        let viewer_izleyici_id = ag::kimlik_metni(viewer_izleyici.kimlik());
        let viewer_host_id = ag::kimlik_metni(iroh::SecretKey::from_bytes(&[111u8; 32]).public());

        let ep =
            ag::uc_nokta_kimlikli(Kurulum::YalnizYerel, true, Some(host_gizli), Some(vec![]))
                .await
                .unwrap();
        let (adresler, _) = adresleri_topla(&ep, Kurulum::YalnizYerel, &[]);
        let host_kayit = CihazKaydi {
            v: 1,
            sub: "test-account".into(),
            host: host_id.clone(),
            izleyici: host_izleyici_id,
            ad: "Eski Host".into(),
            platform: "windows".into(),
            adresler,
            relaylar: vec![],
            son_gorulme: SIMDI,
            erisim: true,
        };
        let viewer_kayit = CihazKaydi {
            v: 1,
            sub: "test-account".into(),
            host: viewer_host_id.clone(),
            izleyici: viewer_izleyici_id.clone(),
            ad: "Telefon".into(),
            platform: "android".into(),
            adresler: vec![],
            relaylar: vec![],
            son_gorulme: SIMDI,
            erisim: true,
        };
        let drive_url = sahte_drive_sunucusu(
            "test-account".into(),
            host_kayit,
            viewer_kayit.clone(),
            viewer_aktif,
            saat.clone(),
        )
        .await;
        let _temizle = Temizle(vec![viewer_host_id.clone()]);

        let viewer_token_1 = test_imzali_kanit(|c| {
            c["nonce"] = test_nonce(&viewer_host_id, &viewer_izleyici_id).into();
            c["exp"] = (SIMDI + 60).into();
        });
        let viewer_erisim_1 = Erisim::test_icin(
            viewer_token_1,
            DriveDizin::test_icin(
                "tok-v1".into(),
                "test-account".into(),
                format!("{drive_url}/files"),
                format!("{drive_url}/upload"),
            ),
            viewer_kayit.clone(),
            vec![web.into()],
            jwks.into(),
            saat.clone(),
        )
        .unwrap();
        google_baglanti::etkinlestir(viewer_erisim_1.clone());

        let yenileme_sayisi = Arc::new(AtomicUsize::new(0));
        let yenileme_sayisi_g = yenileme_sayisi.clone();
        let ep_g = ep.clone();
        let eski_host = tokio::spawn(async move {
            let conn = ep_g.accept().await.unwrap().await.unwrap();
            let (mut w, mut r) = conn.accept_bi().await.unwrap();
            assert!(matches!(
                protokol::oku::<_, Kontrol>(&mut r).await.unwrap().unwrap(),
                Kontrol::MerhabaGoogle { .. }
            ));
            protokol::yaz(
                &mut w,
                &Kontrol::Kabul {
                    izinler: Izinler {
                        kontrol: false,
                        pano: false,
                        dosya: false,
                        oyun_kolu: false,
                    },
                    genislik: 80,
                    yukseklik: 60,
                },
            )
            .await
            .unwrap();
            // Eski host: `KANIT_SOR` yoklamasını normal saat damgasıyla yanıtlar ve kanıt onayı dönmez.
            let bitis = tokio::time::Instant::now() + Duration::from_secs(6);
            let mut sor_araligi = tokio::time::interval(Duration::from_millis(500));
            loop {
                tokio::select! {
                    _ = tokio::time::sleep_until(bitis) => break,
                    _ = sor_araligi.tick() => {
                        let _ = protokol::yaz(&mut w, &Kontrol::SaatSor { izleyici_ms: protokol::KANIT_SOR }).await;
                    }
                    m = protokol::oku::<_, Kontrol>(&mut r) => match m {
                        Ok(Some(Kontrol::SaatSor { izleyici_ms })) => {
                            let _ = protokol::yaz(&mut w, &Kontrol::SaatCevap { izleyici_ms, host_ms: 1_720_000_000_000 }).await;
                        }
                        Ok(Some(Kontrol::MerhabaGoogle { .. })) => {
                            yenileme_sayisi_g.fetch_add(1, Ordering::SeqCst);
                        }
                        Ok(None) | Err(_) => break,
                        _ => {}
                    }
                }
            }
        });

        let mut i = izleyici::google_baglan(
            &viewer_erisim_1,
            &host_id,
            viewer_dir.path(),
            "Telefon",
            None,
        )
        .await
        .unwrap();
        tokio::time::timeout(Duration::from_secs(5), async {
            loop {
                if matches!(i.olaylar.recv().await, Some(IzleyiciOlay::Kabul { .. })) {
                    break;
                }
            }
        })
        .await
        .unwrap();

        let viewer_token_2 = test_imzali_kanit(|c| {
            c["nonce"] = test_nonce(&viewer_host_id, &viewer_izleyici_id).into();
            c["exp"] = (SIMDI + 3600).into();
        });
        let viewer_erisim_2 = Erisim::test_icin(
            viewer_token_2,
            DriveDizin::test_icin(
                "tok-v2".into(),
                "test-account".into(),
                format!("{drive_url}/files"),
                format!("{drive_url}/upload"),
            ),
            viewer_kayit,
            vec![web.into()],
            jwks.into(),
            saat,
        )
        .unwrap();
        google_baglanti::etkinlestir(viewer_erisim_2);

        let _ = eski_host.await.unwrap();
        assert_eq!(
            yenileme_sayisi.load(Ordering::SeqCst),
            1,
            "Eski hostta aynı yenilenen kanıt yalnızca bir kez gönderilmeli"
        );
        i.kapat();
        ep.close().await;
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn sessiz_host_kanit_onayi_vermediginde_izleyici_geri_cekilir() {
        use std::sync::atomic::AtomicUsize;
        let (jwks, web) = test_jwks();
        let saat = Arc::new(AtomicI64::new(SIMDI));
        let viewer_aktif = Arc::new(AtomicBool::new(true));

        let host_gizli = iroh::SecretKey::from_bytes(&[117u8; 32]);
        let host_id = ag::kimlik_metni(host_gizli.public());
        let host_izleyici_id = ag::kimlik_metni(iroh::SecretKey::from_bytes(&[118u8; 32]).public());
        let viewer_dir = tempfile::tempdir().unwrap();
        let viewer_izleyici =
            kimlik::yukle_veya_uret(&viewer_dir.path().join(kimlik::IZLEYICI_DOSYASI)).unwrap();
        let viewer_izleyici_id = ag::kimlik_metni(viewer_izleyici.kimlik());
        let viewer_host_id = ag::kimlik_metni(iroh::SecretKey::from_bytes(&[119u8; 32]).public());

        let ep =
            ag::uc_nokta_kimlikli(Kurulum::YalnizYerel, true, Some(host_gizli), Some(vec![]))
                .await
                .unwrap();
        let (adresler, _) = adresleri_topla(&ep, Kurulum::YalnizYerel, &[]);
        let host_kayit = CihazKaydi {
            v: 1,
            sub: "test-account".into(),
            host: host_id.clone(),
            izleyici: host_izleyici_id,
            ad: "Sessiz Host".into(),
            platform: "windows".into(),
            adresler,
            relaylar: vec![],
            son_gorulme: SIMDI,
            erisim: true,
        };
        let viewer_kayit = CihazKaydi {
            v: 1,
            sub: "test-account".into(),
            host: viewer_host_id.clone(),
            izleyici: viewer_izleyici_id.clone(),
            ad: "Telefon".into(),
            platform: "android".into(),
            adresler: vec![],
            relaylar: vec![],
            son_gorulme: SIMDI,
            erisim: true,
        };
        let drive_url = sahte_drive_sunucusu(
            "test-account".into(),
            host_kayit,
            viewer_kayit.clone(),
            viewer_aktif,
            saat.clone(),
        )
        .await;
        let _temizle = Temizle(vec![viewer_host_id.clone()]);

        let viewer_token_1 = test_imzali_kanit(|c| {
            c["nonce"] = test_nonce(&viewer_host_id, &viewer_izleyici_id).into();
            c["exp"] = (SIMDI + 60).into();
        });
        let viewer_erisim_1 = Erisim::test_icin(
            viewer_token_1,
            DriveDizin::test_icin(
                "tok-v1".into(),
                "test-account".into(),
                format!("{drive_url}/files"),
                format!("{drive_url}/upload"),
            ),
            viewer_kayit.clone(),
            vec![web.into()],
            jwks.into(),
            saat.clone(),
        )
        .unwrap();
        google_baglanti::etkinlestir(viewer_erisim_1.clone());

        let yenileme_sayisi = Arc::new(AtomicUsize::new(0));
        let yenileme_sayisi_g = yenileme_sayisi.clone();
        let ep_g = ep.clone();
        let sessiz_host = tokio::spawn(async move {
            let conn = ep_g.accept().await.unwrap().await.unwrap();
            let (mut w, mut r) = conn.accept_bi().await.unwrap();
            assert!(matches!(
                protokol::oku::<_, Kontrol>(&mut r).await.unwrap().unwrap(),
                Kontrol::MerhabaGoogle { .. }
            ));
            protokol::yaz(
                &mut w,
                &Kontrol::Kabul {
                    izinler: Izinler {
                        kontrol: false,
                        pano: false,
                        dosya: false,
                        oyun_kolu: false,
                    },
                    genislik: 80,
                    yukseklik: 60,
                },
            )
            .await
            .unwrap();
            // Host `SaatSor(KANIT_SOR)` yoklamasına da kanıt yenilemesine de hiçbir `SaatCevap(KANIT_SOR)` dönmez.
            let bitis = tokio::time::Instant::now() + Duration::from_millis(4500);
            let mut sor_araligi = tokio::time::interval(Duration::from_millis(500));
            loop {
                tokio::select! {
                    _ = tokio::time::sleep_until(bitis) => break,
                    _ = sor_araligi.tick() => {
                        let _ = protokol::yaz(&mut w, &Kontrol::SaatSor { izleyici_ms: protokol::KANIT_SOR }).await;
                    }
                    m = protokol::oku::<_, Kontrol>(&mut r) => match m {
                        Ok(Some(Kontrol::MerhabaGoogle { .. })) => {
                            yenileme_sayisi_g.fetch_add(1, Ordering::SeqCst);
                        }
                        Ok(None) | Err(_) => break,
                        _ => {}
                    }
                }
            }
        });

        let mut i = izleyici::google_baglan(
            &viewer_erisim_1,
            &host_id,
            viewer_dir.path(),
            "Telefon",
            None,
        )
        .await
        .unwrap();
        tokio::time::timeout(Duration::from_secs(5), async {
            loop {
                if matches!(i.olaylar.recv().await, Some(IzleyiciOlay::Kabul { .. })) {
                    break;
                }
            }
        })
        .await
        .unwrap();

        let viewer_token_2 = test_imzali_kanit(|c| {
            c["nonce"] = test_nonce(&viewer_host_id, &viewer_izleyici_id).into();
            c["exp"] = (SIMDI + 3600).into();
        });
        let viewer_erisim_2 = Erisim::test_icin(
            viewer_token_2,
            DriveDizin::test_icin(
                "tok-v2".into(),
                "test-account".into(),
                format!("{drive_url}/files"),
                format!("{drive_url}/upload"),
            ),
            viewer_kayit,
            vec![web.into()],
            jwks.into(),
            saat,
        )
        .unwrap();
        google_baglanti::etkinlestir(viewer_erisim_2);

        let _ = sessiz_host.await.unwrap();
        assert_eq!(
            yenileme_sayisi.load(Ordering::SeqCst),
            1,
            "5 sn geri çekilme süresince 500ms KANIT_SOR ve 2s saat_olcum tekrar göndermemeli"
        );
        i.kapat();
        ep.close().await;
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn devam_penceresinde_yabanci_merhaba_google_onay_acmaz_ve_asil_cihaz_onaysiz_doner() {
        let (jwks, web) = test_jwks();
        let saat = Arc::new(AtomicI64::new(SIMDI));
        let viewer_aktif = Arc::new(AtomicBool::new(true));

        let mut host = baslat(
            HostAyar {
                ad: "Devam Guvenlik Host".into(),
                upnp: false,
                parola: "1234567890".into(),
                yalniz_yerel: true,
                dosya_klasoru: None,
                veri_klasoru: None,
                kod_acik: true,
            },
            Arc::new(SahteFabrika::new(80, 60)),
        )
        .await
        .unwrap();
        let host_id = host.kimlik();
        let host_izleyici_id = ag::kimlik_metni(iroh::SecretKey::from_bytes(&[112u8; 32]).public());

        let kod = loop {
            if let Some(HostOlay::Hazir { kod, .. }) = host.olaylar.recv().await {
                break kod;
            }
        };
        let davet = crate::kod::coz(&kod, "1234567890", crate::kod::simdi()).unwrap();
        let hedef = ag::hedef_adres(&davet.parmak_izi, &davet.adresler, &davet.relaylar).unwrap();

        let yabanci_gizli = iroh::SecretKey::from_bytes(&[113u8; 32]);
        let ayni_hesap_baska_gizli = iroh::SecretKey::from_bytes(&[114u8; 32]);
        let ayni_hesap_baska_izleyici = ag::kimlik_metni(ayni_hesap_baska_gizli.public());
        let ayni_hesap_baska_host =
            ag::kimlik_metni(iroh::SecretKey::from_bytes(&[115u8; 32]).public());

        let host_kayit = CihazKaydi {
            v: 1,
            sub: "test-account".into(),
            host: host_id.clone(),
            izleyici: host_izleyici_id.clone(),
            ad: "Ev PC".into(),
            platform: "windows".into(),
            adresler: davet.adresler.clone(),
            relaylar: vec![],
            son_gorulme: SIMDI,
            erisim: true,
        };
        let ayni_hesap_baska_kayit = CihazKaydi {
            v: 1,
            sub: "test-account".into(),
            host: ayni_hesap_baska_host.clone(),
            izleyici: ayni_hesap_baska_izleyici.clone(),
            ad: "Diger Cihaz".into(),
            platform: "android".into(),
            adresler: vec![],
            relaylar: vec![],
            son_gorulme: SIMDI,
            erisim: true,
        };
        let drive_url = sahte_drive_sunucusu(
            "test-account".into(),
            host_kayit.clone(),
            ayni_hesap_baska_kayit,
            viewer_aktif,
            saat.clone(),
        )
        .await;
        let _temizle = Temizle(vec![host_id.clone()]);
        let host_token = test_imzali_kanit(|c| {
            c["nonce"] = test_nonce(&host_id, &host_izleyici_id).into();
            c["exp"] = (SIMDI + 3600).into();
        });
        let host_erisim = Erisim::test_icin(
            host_token,
            DriveDizin::test_icin(
                "tok-h".into(),
                "test-account".into(),
                format!("{drive_url}/files"),
                format!("{drive_url}/upload"),
            ),
            host_kayit,
            vec![web.into()],
            jwks.into(),
            saat,
        )
        .unwrap();
        google_baglanti::etkinlestir(host_erisim);

        // Asıl cihaz kodla bağlanır ve devam jetonunu alır.
        let asil_gizli = iroh::SecretKey::from_bytes(&[116u8; 32]);
        let ep_asil = ag::uc_nokta_kimlikli(
            Kurulum::YalnizYerel,
            false,
            Some(asil_gizli.clone()),
            Some(vec![]),
        )
        .await
        .unwrap();
        let conn_asil = ag::baglan(&ep_asil, hedef.clone(), Duration::from_secs(5))
            .await
            .unwrap();
        let (mut w_a, mut r_a) = conn_asil.open_bi().await.unwrap();
        protokol::yaz(
            &mut w_a,
            &Kontrol::Merhaba {
                bilet: davet.bilet,
                ad: "Asil Cihaz".into(),
            },
        )
        .await
        .unwrap();
        tokio::time::timeout(Duration::from_secs(5), async {
            loop {
                if matches!(host.olaylar.recv().await, Some(HostOlay::Istek { .. })) {
                    break;
                }
            }
        })
        .await
        .unwrap();
        host.komut(HostKomut::Kabul(Izinler {
            kontrol: false,
            pano: false,
            dosya: false,
            oyun_kolu: false,
        }))
        .await;
        let devam_jetonu = tokio::time::timeout(Duration::from_secs(5), async {
            let mut jeton = None;
            loop {
                match protokol::oku::<_, Kontrol>(&mut r_a).await.unwrap().unwrap() {
                    Kontrol::DevamJetonu(j) => jeton = Some(j),
                    Kontrol::Kabul { .. } => return jeton.expect("devam jetonu"),
                    _ => {}
                }
            }
        })
        .await
        .unwrap();

        // İstemsiz kopuş: host devam penceresine girer.
        conn_asil.close(KOPUS_KODU.into(), b"ag-degisti");
        drop((w_a, r_a));
        ep_asil.close().await;
        tokio::time::timeout(Duration::from_secs(5), async {
            loop {
                if matches!(host.olaylar.recv().await, Some(HostOlay::YenidenBekleniyor)) {
                    break;
                }
            }
        })
        .await
        .unwrap();

        // 1) Farklı hesapla (normalde Karar::OnaySor açıp 60 sn kilitleyen) yabancı MerhabaGoogle hemen MESGUL ile reddedilmeli.
        let ep_yabanci = ag::uc_nokta_kimlikli(
            Kurulum::YalnizYerel,
            false,
            Some(yabanci_gizli),
            Some(vec![]),
        )
        .await
        .unwrap();
        let conn_y = ag::baglan(&ep_yabanci, hedef.clone(), Duration::from_secs(5))
            .await
            .unwrap();
        let (mut w_y, mut r_y) = conn_y.open_bi().await.unwrap();
        let yabanci_kanit = test_imzali_kanit(|c| {
            c["sub"] = "baska-hesap".into();
            c["nonce"] = test_nonce("h-y", "v-y").into();
            c["exp"] = (SIMDI + 3600).into();
        });
        protokol::yaz(
            &mut w_y,
            &Kontrol::MerhabaGoogle {
                kanit: google_baglanti::Kanit(yabanci_kanit),
                ad: "Yabanci".into(),
            },
        )
        .await
        .unwrap();
        let red_y = tokio::time::timeout(Duration::from_secs(3), protokol::oku::<_, Kontrol>(&mut r_y))
            .await
            .expect("Yabanci MerhabaGoogle 60 sn onay istemiyle bekletmemeli")
            .unwrap()
            .unwrap();
        assert!(
            matches!(&red_y, Kontrol::Red(s) if s.contains("başka bir bağlantıda")),
            "{red_y:?}"
        );
        conn_y.close(0u32.into(), b"tamam");
        ep_yabanci.close().await;

        // 2) Aynı hesaptan başka cihazın MerhabaGoogle isteği de devam penceresini devralmamalı.
        let ep_baska = ag::uc_nokta_kimlikli(
            Kurulum::YalnizYerel,
            false,
            Some(ayni_hesap_baska_gizli),
            Some(vec![]),
        )
        .await
        .unwrap();
        let conn_b = ag::baglan(&ep_baska, hedef.clone(), Duration::from_secs(5))
            .await
            .unwrap();
        let (mut w_b, mut r_b) = conn_b.open_bi().await.unwrap();
        let baska_kanit = test_imzali_kanit(|c| {
            c["nonce"] = test_nonce(&ayni_hesap_baska_host, &ayni_hesap_baska_izleyici).into();
            c["exp"] = (SIMDI + 3600).into();
        });
        protokol::yaz(
            &mut w_b,
            &Kontrol::MerhabaGoogle {
                kanit: google_baglanti::Kanit(baska_kanit),
                ad: "Diger Cihaz".into(),
            },
        )
        .await
        .unwrap();
        let red_b = tokio::time::timeout(Duration::from_secs(3), protokol::oku::<_, Kontrol>(&mut r_b))
            .await
            .expect("Baska cihaz da devam penceresinde hemen reddedilmeli")
            .unwrap()
            .unwrap();
        assert!(
            matches!(&red_b, Kontrol::Red(s) if s.contains("başka bir bağlantıda")),
            "{red_b:?}"
        );
        conn_b.close(0u32.into(), b"tamam");
        ep_baska.close().await;

        // 3) Asıl cihaz Devam ile onaysız geri döner; araya Istek girmemiş olmalı.
        let ep_asil_donus = ag::uc_nokta_kimlikli(
            Kurulum::YalnizYerel,
            false,
            Some(asil_gizli),
            Some(vec![]),
        )
        .await
        .unwrap();
        let conn_d = ag::baglan(&ep_asil_donus, hedef, Duration::from_secs(5))
            .await
            .unwrap();
        let (mut w_d, mut r_d) = conn_d.open_bi().await.unwrap();
        protokol::yaz(
            &mut w_d,
            &Kontrol::Devam {
                jeton: devam_jetonu,
                ad: "Asil Cihaz".into(),
            },
        )
        .await
        .unwrap();
        tokio::time::timeout(Duration::from_secs(3), async {
            loop {
                if matches!(
                    protokol::oku::<_, Kontrol>(&mut r_d).await.unwrap().unwrap(),
                    Kontrol::Kabul { .. }
                ) {
                    break;
                }
            }
        })
        .await
        .expect("Asıl cihaz onay beklemeden geri dönebilmeli");
        tokio::time::timeout(Duration::from_secs(3), async {
            loop {
                match host.olaylar.recv().await {
                    Some(HostOlay::Istek { .. }) => panic!("Devam penceresinde Istek üretilmemeli"),
                    Some(HostOlay::Baglandi { .. }) => break,
                    _ => {}
                }
            }
        })
        .await
        .unwrap();

        conn_d.close(0u32.into(), b"tamam");
        ep_asil_donus.close().await;
        host.durdur();
    }
}

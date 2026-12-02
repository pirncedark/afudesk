//! Dart'a açılan AfuDesk API'si. Uygulamada aynı anda bir host ve bir izleyici oturumu olur.
//! Olaylar düz DTO'larla (tur alanı) akar; freezed/build_runner gerekmez.
use crate::frb_generated::StreamSink;
use afudesk_core::{
    guvenilen,
    host::{self, HostKomut},
    izleyici::{self, IzleyiciOlay},
    protokol::{FareTusu, Girdi, Izinler, Kontrol},
};
#[cfg(any(not(target_os = "android"), test))]
use afudesk_core::host::{HostAyar, HostOlay};
use std::{
    future::Future,
    path::PathBuf,
    sync::{
        atomic::{AtomicBool, AtomicU64, Ordering},
        Arc, LazyLock, Mutex, OnceLock,
    },
};

pub(super) fn rt() -> &'static tokio::runtime::Runtime {
    static RT: OnceLock<tokio::runtime::Runtime> = OnceLock::new();
    RT.get_or_init(|| {
        tokio::runtime::Builder::new_multi_thread()
            .worker_threads(4)
            .enable_all()
            .thread_name("afudesk")
            .build()
            .expect("tokio")
    })
}

/// Çalışan host ve komut göndericisi (olay alıcısı pompaya taşınır; kilit tutulmaz).
struct EtkinHost {
    host: host::Host,
    komut: tokio::sync::mpsc::Sender<HostKomut>,
    #[cfg(any(not(target_os = "android"), test))]
    nesil: u64,
}
static HOST: Mutex<Option<EtkinHost>> = Mutex::new(None);
/// Her `host_baslat` veya `host_durdur` çağrısında artar; iptal edilen başlatma HOST'a yazılmaz.
static HOST_NESLI: AtomicU64 = AtomicU64::new(0);
struct EtkinIzleyici {
    iz: Arc<izleyici::Izleyici>,
    nesil: u64,
    /// Oyun kolu izni ve sıra numarası bu oturuma aittir; eski oturumun kabul olayı
    /// yeni oturumun iznini ezemez.
    kol_izni: bool,
    kol_sirasi: u32,
}
static IZLEYICI: Mutex<Option<EtkinIzleyici>> = Mutex::new(None);
/// Her `izleyici_*baglan` veya `izleyici_kapat` çağrısında artar; iptal edilen veya
/// eski kalan bağlantının `IZLEYICI`'yi ezmesini ve oturum sızdırmasını önler.
static IZLEYICI_NESLI: AtomicU64 = AtomicU64::new(0);
struct IzleyiciDurum {
    tx: tokio::sync::watch::Sender<u64>,
    _rx: tokio::sync::watch::Receiver<u64>,
}
static IZLEYICI_DURUM: LazyLock<IzleyiciDurum> = LazyLock::new(|| {
    let (tx, _rx) = tokio::sync::watch::channel(0);
    IzleyiciDurum { tx, _rx }
});
#[cfg(test)]
pub(super) static IZLEYICI_TEST_KILIT: tokio::sync::Mutex<()> =
    tokio::sync::Mutex::const_new(());

fn izleyici_nesli_artir() -> u64 {
    let nesil = IZLEYICI_NESLI.fetch_add(1, Ordering::SeqCst) + 1;
    IZLEYICI_DURUM.tx.send_if_modified(|v| {
        let guncel = IZLEYICI_NESLI.load(Ordering::SeqCst);
        if *v != guncel {
            *v = guncel;
            true
        } else {
            false
        }
    });
    nesil
}

fn izleyici_nesli_gecerli(nesil: u64) -> bool {
    IZLEYICI_NESLI.load(Ordering::SeqCst) == nesil
}

/// Nesli artırmak ve önceki izleyiciyi almak aynı izleyici kilidi altında olur: arada
/// kendi neslini alıp izleyicisini yerleştiren yeni bağlantı, eski bir kapatma veya
/// hazırlık çağrısı tarafından alınıp kesilemez.
fn izleyici_hazirla() -> u64 {
    let (nesil, eski) = {
        let mut kilit = izleyici_kilidi();
        (izleyici_nesli_artir(), kilit.take())
    };
    // Kilidi kapat()'tan önce bırak: kapat() içinde bir hata olsa bile
    // IZLEYICI zehirlenmesin ve sonraki bağlantılar açılabilsin.
    if let Some(e) = eski {
        e.iz.kapat();
    }
    nesil
}

fn izleyici_nesil_temizle(nesil: u64) {
    let mut kilit = izleyici_kilidi();
    if kilit.as_ref().is_some_and(|e| e.nesil == nesil) {
        if let Some(e) = kilit.take() {
            drop(kilit);
            e.iz.kapat();
        }
    }
}

/// Kabul olayındaki oyun kolu iznini yalnız aynı nesildeki etkin izleyiciye yazar.
fn izleyici_kol_izni_yaz(nesil: u64, izin: bool) {
    if let Some(e) = izleyici_kilidi().as_mut().filter(|e| e.nesil == nesil) {
        e.kol_izni = izin;
    }
}

fn mevcut_izleyici() -> Option<Arc<izleyici::Izleyici>> {
    izleyici_kilidi().as_ref().map(|e| Arc::clone(&e.iz))
}
/// Dart son kareyi çizdi mi? (en-yeni-kazanır geri basıncı)
static KARE_SERBEST: AtomicBool = AtomicBool::new(true);
static SON_KARE_MS: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);
/// Kalıcı cihaz kimliği + kayıtlı cihazlar klasörü (Dart uygulama destek klasörünü verir).
static VERI: Mutex<Option<PathBuf>> = Mutex::new(None);
/// "Bağlantı ver" ekranı açık mı? Host henüz kurulmadan gelen `host_kod_ac` kaybolmasın diye
/// bayrak burada tutulur; host kurulunca uygulanır.
static KOD_ACIK: AtomicBool = AtomicBool::new(false);
/// `host_baslat` çağrılarını seri yapar: eşzamanlı iki başlatma ilk Host'u sessizce düşürmesin.
#[cfg(any(not(target_os = "android"), test))]
static HOST_BASLAT_KILIT: Mutex<()> = Mutex::new(());
static SES_BEKLEYEN: std::sync::atomic::AtomicUsize = std::sync::atomic::AtomicUsize::new(0);
const SES_BEKLEYEN_SINIR: usize = 50;
const GIRDI_GONDER_ZAMAN_ASIMI: std::time::Duration = std::time::Duration::from_secs(3);

/// Ses karesi kuyruğa girebilir mi? Sınır dolunca kare düşer (tuş/fare etkilenmez).
fn ses_yer_ayir(bekleyen: &std::sync::atomic::AtomicUsize) -> bool {
    bekleyen
        .fetch_update(Ordering::SeqCst, Ordering::SeqCst, |n| {
            (n < SES_BEKLEYEN_SINIR).then_some(n + 1)
        })
        .is_ok()
}

/// Uygulama açılışında çağrılır: kimlik ve kayıtlı cihazlar bu klasörde saklanır.
#[flutter_rust_bridge::frb(sync)]
pub fn veri_klasoru_ayarla(yol: String) {
    *VERI.lock().unwrap() = Some(PathBuf::from(yol).join("AfuDesk"));
}

pub(super) fn veri() -> Option<PathBuf> {
    VERI.lock()
        .unwrap()
        .clone()
        .or_else(guvenilen::varsayilan_klasor)
}

pub(super) fn host_adresleri() -> Option<(Vec<String>, Vec<String>)> {
    HOST.lock()
        .unwrap_or_else(|e| e.into_inner())
        .as_ref()
        .map(|e| e.host.google_adresleri())
}

pub fn izleyici_google_baglan(kimlik: String, ad: String, olaylar: StreamSink<IzleyiciOlayi>) {
    izleyici_baglan_gorevi(izleyici_olay_gonderici(olaylar), move |nesil| async move {
        let g = super::google::etkin_hesap().await?;
        if !izleyici_nesli_gecerli(nesil) {
            anyhow::bail!("Bağlantı kapatıldı.");
        }
        let v = veri().ok_or_else(|| anyhow::anyhow!("Cihaz kaydedilemedi, yeniden dene."))?;
        #[cfg(not(target_os = "android"))]
        let pano = afudesk_core::pano::ArboardPano::new()
            .ok()
            .map(|p| Box::new(p) as Box<dyn afudesk_core::pano::Pano>);
        #[cfg(target_os = "android")]
        let pano = None;
        izleyici::google_baglan(&g, &kimlik, &v, &ad, pano).await
    });
}

/// Kayıtlı/güvenilen cihaz (listede yalnız ad ve son görülme gösterilir).
#[derive(Debug, Clone, Default)]
pub struct KayitliCihaz {
    /// İç kimlik: yalnız Bağlan/Unut/Kaldır çağrılarında kullanılır, gösterilmez.
    pub kimlik: String,
    pub ad: String,
    pub asil_ad: String,
    pub acik: bool,
    /// Unix saniye.
    pub son_gorulme: i64,
}

static ACIK_KIMLIKLER: Mutex<Vec<String>> = Mutex::new(Vec::new());

pub(super) fn kayitlar() -> guvenilen::Kayitlar {
    veri()
        .map(|v| guvenilen::oku(&guvenilen::kayit_yolu(&v)))
        .unwrap_or_default()
}

/// Bu cihazın kod olmadan bağlanabileceği bilgisayarlar (en son görülen önce).
#[flutter_rust_bridge::frb(sync)]
pub fn kayitli_cihazlar() -> Vec<KayitliCihaz> {
    let mut v: Vec<_> = kayitlar()
        .izleyiciler
        .into_iter()
        .map(|k| KayitliCihaz {
            acik: ACIK_KIMLIKLER.lock().unwrap().contains(&k.host_kimlik),
            kimlik: k.host_kimlik,
            ad: k.etiket.unwrap_or_else(|| k.ad.clone()),
            asil_ad: k.ad,
            son_gorulme: k.son_gorulme,
        })
        .collect();
    v.sort_by_key(|k| std::cmp::Reverse(k.son_gorulme));
    v
}

/// İzleyici: kaydı unut (karşı tarafa haber verilmez).
#[flutter_rust_bridge::frb(sync)]
pub fn kayitli_unut(kimlik: String) {
    if let Some(v) = veri() {
        let _ = guvenilen::guncelle(&guvenilen::kayit_yolu(&v), |k| {
            guvenilen::hostu_unut(k, &kimlik)
        });
    }
}

/// Bu bilgisayara kod olmadan bağlanabilen cihazlar (en son görülen önce).
#[flutter_rust_bridge::frb(sync)]
pub fn guvenilen_cihazlar() -> Vec<KayitliCihaz> {
    let mut v: Vec<_> = kayitlar()
        .hostlar
        .into_iter()
        .map(|k| KayitliCihaz {
            acik: ACIK_KIMLIKLER.lock().unwrap().contains(&k.izleyici_kimlik),
            kimlik: k.izleyici_kimlik,
            ad: k.etiket.unwrap_or_else(|| k.ad.clone()),
            asil_ad: k.ad,
            son_gorulme: k.son_gorulme,
        })
        .collect();
    v.sort_by_key(|k| std::cmp::Reverse(k.son_gorulme));
    v
}

/// Host: güvenilen cihazı kaldır; o cihaz bir dahaki sefere kod gerektiğini öğrenir.
#[flutter_rust_bridge::frb(sync)]
pub fn guvenilen_kaldir(kimlik: String) {
    if let Some(v) = veri() {
        let _ = guvenilen::guncelle(&guvenilen::kayit_yolu(&v), |k| {
            guvenilen::hosttan_kaldir(k, &kimlik)
        });
    }
}

/// Host olayı. `tur`: hazir | istek | baglandi | koptu | hata | dosya | uyari | yeniden.
#[derive(Debug, Clone, Default)]
pub struct HostOlayi {
    pub tur: String,
    pub kod: String,
    pub parola: String,
    pub erisim: String,
    pub adresler: Vec<String>,
    pub ad: String,
    pub metin: String,
    pub kontrol: bool,
    pub pano: bool,
    /// baglandi: dosya alma izni.
    pub dosya: bool,
    /// dosya: alınan dosyanın tam yolu.
    pub yol: String,
    pub oyun_kolu: bool,
    /// istek: kayıtlı cihaz (kod olmadan) bağlanmak istiyor.
    pub kayitli: bool,
}

/// İzleyici olayı. `tur`: bekliyor | kabul | kare | istatistik (metin = yol) | yeniden | kaydedildi |
/// koptu | hata | pano | dosya.
#[derive(Debug, Clone, Default)]
pub struct IzleyiciOlayi {
    pub tur: String,
    pub rtt_ms: u32,
    pub fps: u32,
    pub gecikme_ms: u32,
    pub ad: String,
    pub metin: String,
    pub kontrol: bool,
    pub pano: bool,
    pub genislik: u32,
    pub yukseklik: u32,
    pub rgba: Vec<u8>,
    /// kabul: dosya gönderme izni.
    pub dosya: bool,
    pub oyun_kolu: bool,
    /// dosya: gönderilen/toplam bayt; `bitti` ise `metin` boşsa başarılı, doluysa hata.
    pub gonderilen: u64,
    pub toplam: u64,
    pub bitti: bool,
    pub slot: u8,
    pub buyuk: u8,
    pub kucuk: u8,
}

/// Girdi. Terminal: terminal_liste | terminal_ac (metin=id, dx=en, dy=boy) | terminal_kapat.
#[derive(Debug, Clone, Default)]
pub struct GirdiOlayi {
    pub tur: String,
    pub x: f64,
    pub y: f64,
    /// fare: sol | sag | orta; tus: tuş adı.
    pub ad: String,
    pub hid: u32,
    pub basili: bool,
    pub dx: i32,
    pub dy: i32,
    pub metin: String,
    /// PCM16 mono 16 kHz; her ses parçası 640 bayt.
    pub veri: Vec<u8>,
}

#[cfg(any(not(target_os = "android"), test))]
fn host_dto(o: HostOlay) -> HostOlayi {
    match o {
        HostOlay::Hazir {
            kod,
            parola,
            adresler,
            erisim,
        } => HostOlayi {
            tur: "hazir".into(),
            kod,
            parola,
            adresler,
            erisim,
            ..Default::default()
        },
        HostOlay::Istek { ad, kayitli } => HostOlayi {
            tur: "istek".into(),
            ad,
            kayitli,
            ..Default::default()
        },
        HostOlay::Baglandi { ad, izinler } => HostOlayi {
            tur: "baglandi".into(),
            ad,
            kontrol: izinler.kontrol,
            pano: izinler.pano,
            dosya: izinler.dosya,
            oyun_kolu: izinler.oyun_kolu,
            ..Default::default()
        },
        HostOlay::Koptu { sebep } => HostOlayi {
            tur: "koptu".into(),
            metin: sebep,
            ..Default::default()
        },
        HostOlay::Hata(m) => HostOlayi {
            tur: "hata".into(),
            metin: m,
            ..Default::default()
        },
        HostOlay::DosyaAlindi { ad, yol } => HostOlayi {
            tur: "dosya".into(),
            ad,
            yol,
            ..Default::default()
        },
        HostOlay::Uyari(m) => HostOlayi {
            tur: "uyari".into(),
            metin: m,
            ..Default::default()
        },
        // Yol değişimi (doğrudan/relay): arayüz şimdilik göstermiyor.
        HostOlay::Yol { yol, adres } => HostOlayi {
            tur: "yol".into(),
            metin: yol,
            yol: adres,
            ..Default::default()
        },
        HostOlay::YenidenBekleniyor => HostOlayi {
            tur: "yeniden".into(),
            metin: "Bağlantı koptu; karşı taraf yeniden bağlanıyor…".into(),
            ..Default::default()
        },
    }
}

/// Bu bilgisayarın görünen adı (karşı tarafa gösterilir).
#[flutter_rust_bridge::frb(sync)]
pub fn cihaz_adi() -> String {
    std::env::var("COMPUTERNAME")
        .or_else(|_| std::env::var("HOSTNAME"))
        .unwrap_or_else(|_| "AfuDesk".into())
}

#[flutter_rust_bridge::frb(sync)]
pub fn surum() -> String {
    env!("CARGO_PKG_VERSION").to_owned()
}

/// Uygulama açıkken arka planda çalışan host'u başlatır (kayıtlı cihazlar onayla bağlanabilir);
/// kodla bağlantı `host_kod_ac(true)` ile ("Bağlantı ver" ekranı) açılır. Önceki host durdurulur.
pub fn host_baslat(ad: String, parola: String, upnp: bool, olaylar: StreamSink<HostOlayi>) {
    #[cfg(target_os = "android")]
    {
        let _ = (ad, parola, upnp);
        let _ = olaylar.add(HostOlayi {
            tur: "hata".into(),
            metin: "Bu cihazdan bağlantı verme henüz desteklenmiyor; yalnız bağlanabilirsin."
                .into(),
            ..Default::default()
        });
        return;
    }
    #[cfg(not(target_os = "android"))]
    {
        let olay_gonder: Arc<dyn Fn(HostOlayi) -> bool + Send + Sync> =
            Arc::new(move |o| olaylar.add(o).is_ok());
        let fab: Arc<dyn afudesk_core::platform::Fabrika> =
            Arc::new(afudesk_core::platform::masaustu::Gercek);
        host_baslat_gorevi(
            ad,
            parola,
            upnp,
            veri(),
            false,
            olay_gonder,
            move |ayar| rt().block_on(host::baslat(ayar, fab)),
        );
    }
}

fn host_nesli_artir() -> u64 {
    HOST_NESLI.fetch_add(1, Ordering::SeqCst) + 1
}

#[cfg(any(not(target_os = "android"), test))]
fn host_nesli_gecerli(nesil: u64) -> bool {
    HOST_NESLI.load(Ordering::SeqCst) == nesil
}

fn host_mevcut_durdur() {
    // Kilit durdur() süresince tutulmaz.
    let eski = HOST.lock().unwrap_or_else(|e| e.into_inner()).take();
    if let Some(mut e) = eski {
        e.host.durdur();
    }
}

#[cfg(any(not(target_os = "android"), test))]
fn host_nesil_temizle(nesil: u64) {
    let mut kilit = HOST.lock().unwrap_or_else(|e| e.into_inner());
    if kilit.as_ref().is_some_and(|e| e.nesil == nesil) {
        if let Some(mut e) = kilit.take() {
            drop(kilit);
            e.host.durdur();
        }
    }
}

#[cfg(any(not(target_os = "android"), test))]
fn host_baslat_gorevi(
    ad: String,
    parola: String,
    upnp: bool,
    veri_klasoru: Option<PathBuf>,
    yalniz_yerel: bool,
    olay_gonder: Arc<dyn Fn(HostOlayi) -> bool + Send + Sync>,
    baslat_fn: impl FnOnce(HostAyar) -> anyhow::Result<host::Host>,
) {
    let nesil = host_nesli_artir();
    let _seri = HOST_BASLAT_KILIT.lock().unwrap_or_else(|e| e.into_inner());
    host_mevcut_durdur();
    if !host_nesli_gecerli(nesil) {
        return;
    }
    let baslangic_kod_acik = KOD_ACIK.load(Ordering::SeqCst);
    let ayar = HostAyar {
        ad,
        upnp,
        parola,
        yalniz_yerel,
        dosya_klasoru: None,
        veri_klasoru,
        kod_acik: baslangic_kod_acik,
    };
    let mut h = match baslat_fn(ayar) {
        Ok(h) => h,
        Err(e) => {
            if host_nesli_gecerli(nesil) {
                let _ = olay_gonder(HostOlayi {
                    tur: "hata".into(),
                    metin: format!("Bağlantı açılamadı: {e}"),
                    ..Default::default()
                });
            }
            return;
        }
    };
    let mut alici = std::mem::replace(&mut h.olaylar, tokio::sync::mpsc::channel(1).1);
    let tx = h.komut_gonderici();
    {
        // Bayrak ve iptal kontrolü HOST kilidi altında yapılır: arada gelen host_kod_ac
        // ve host_durdur aynı kilidi bekler veya nesli değiştirir.
        let mut kilit = HOST.lock().unwrap_or_else(|e| e.into_inner());
        if !host_nesli_gecerli(nesil) {
            drop(kilit);
            h.durdur();
            return;
        }
        let guncel = KOD_ACIK.load(Ordering::SeqCst);
        if guncel != baslangic_kod_acik {
            h.kod_ac(guncel);
        }
        *kilit = Some(EtkinHost {
            host: h,
            komut: tx,
            nesil,
        });
    }
    rt().spawn(async move {
        while let Some(o) = alici.recv().await {
            let kapandi = matches!(o, HostOlay::Hata(_));
            if kapandi {
                host_nesil_temizle(nesil);
            }
            if !olay_gonder(host_dto(o)) {
                break;
            }
            if kapandi {
                break;
            }
        }
        host_nesil_temizle(nesil);
    });
}

fn host_komut(k: HostKomut) {
    let tx = HOST
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .as_ref()
        .map(|e| e.komut.clone());
    if let Some(tx) = tx {
        rt().spawn(async move {
            let _ = tx.send(k).await;
        });
    }
}

pub fn host_kabul(kontrol: bool, pano: bool, dosya: bool, oyun_kolu: bool) {
    host_komut(HostKomut::Kabul(Izinler {
        kontrol,
        pano,
        dosya,
        oyun_kolu,
    }));
}

pub fn host_red() {
    host_komut(HostKomut::Red);
}

pub fn host_kes() {
    host_komut(HostKomut::Kes);
}

/// "Bağlantı ver" ekranı açılınca true, kapanınca false: kod yalnız ekran açıkken geçerli.
#[flutter_rust_bridge::frb(sync)]
pub fn host_kod_ac(acik: bool) {
    let kilit = HOST.lock().unwrap_or_else(|e| e.into_inner());
    KOD_ACIK.store(acik, Ordering::SeqCst);
    if let Some(e) = kilit.as_ref() {
        e.host.kod_ac(acik);
    }
}

pub fn host_durdur() {
    host_durdur_ic();
    // Host yokken kod açık kalmasın: sonraki host kapalı kodla başlasın.
    KOD_ACIK.store(false, Ordering::SeqCst);
}

/// Bayrağa dokunmadan host'u durdurur (`host_baslat` kendi başlangıç bayrağını korur).
pub(super) fn host_durdur_ic() {
    host_nesli_artir();
    host_mevcut_durdur();
}

/// Koda bağlan. Her şey (hatalar dahil: `tur = "hata"`) `olaylar` akışından gelir.
/// Not: FRB akış fonksiyonunun Err dönüşü akışa değil yakalanmamış istisnaya gider;
/// bu yüzden hata olay olarak yazılır.
pub fn izleyici_baglan(
    kod: String,
    parola: String,
    ad: String,
    olaylar: StreamSink<IzleyiciOlayi>,
) {
    izleyici_baglan_gorevi(izleyici_olay_gonderici(olaylar), move |_| async move {
        // Masaüstünde izleyici panosu arboard; Android'de yok (gelen metni Dart panoya yazar).
        #[cfg(not(target_os = "android"))]
        let pano = afudesk_core::pano::ArboardPano::new()
            .ok()
            .map(|p| Box::new(p) as Box<dyn afudesk_core::pano::Pano>);
        #[cfg(target_os = "android")]
        let pano: Option<Box<dyn afudesk_core::pano::Pano>> = None;
        let v = veri();
        izleyici::baglan_ayarli(&kod, &parola, &ad, pano, v.as_deref()).await
    });
}

/// Kayıtlı bilgisayara kod ve parola olmadan bağlan (karşı taraf yine onay verir).
pub fn izleyici_kayitli_baglan(kimlik: String, ad: String, olaylar: StreamSink<IzleyiciOlayi>) {
    izleyici_baglan_gorevi(izleyici_olay_gonderici(olaylar), move |_| async move {
        let v = veri().ok_or_else(|| anyhow::anyhow!("Kayıtlı cihazlar okunamadı."))?;
        #[cfg(not(target_os = "android"))]
        let pano = afudesk_core::pano::ArboardPano::new()
            .ok()
            .map(|p| Box::new(p) as Box<dyn afudesk_core::pano::Pano>);
        #[cfg(target_os = "android")]
        let pano: Option<Box<dyn afudesk_core::pano::Pano>> = None;
        izleyici::kayitli_baglan(&kimlik, &v, &ad, pano).await
    });
}

fn izleyici_olay_gonderici(
    olaylar: StreamSink<IzleyiciOlayi>,
) -> Arc<dyn Fn(IzleyiciOlayi) -> bool + Send + Sync> {
    Arc::new(move |o| olaylar.add(o).is_ok())
}

async fn izleyici_baglan_bekle<F>(nesil: u64, fut: F) -> Option<anyhow::Result<izleyici::Izleyici>>
where
    F: Future<Output = anyhow::Result<izleyici::Izleyici>>,
{
    let mut izle = IZLEYICI_DURUM.tx.subscribe();
    let mut fut = std::pin::pin!(fut);
    let mut degisti = std::pin::pin!(izle.wait_for(|&n| n != nesil));
    std::future::poll_fn(|cx| {
        if !izleyici_nesli_gecerli(nesil) {
            return std::task::Poll::Ready(None);
        }
        if let std::task::Poll::Ready(res) = degisti.as_mut().poll(cx) {
            if res.is_ok() || !izleyici_nesli_gecerli(nesil) {
                return std::task::Poll::Ready(None);
            }
        }
        fut.as_mut().poll(cx).map(Some)
    })
    .await
}

fn izleyici_baglan_gorevi<F, Fut>(
    olay_gonder: Arc<dyn Fn(IzleyiciOlayi) -> bool + Send + Sync>,
    baglan_fn: F,
) where
    F: FnOnce(u64) -> Fut,
    Fut: Future<Output = anyhow::Result<izleyici::Izleyici>>,
{
    let nesil = izleyici_hazirla();
    let Some(sonuc) = rt().block_on(izleyici_baglan_bekle(nesil, baglan_fn(nesil))) else {
        return;
    };
    izleyici_pompala(nesil, sonuc, olay_gonder);
}

fn izleyici_dto(o: IzleyiciOlay) -> Option<IzleyiciOlayi> {
    let dto = match o {
        IzleyiciOlay::OnayBekleniyor { karsi_ad } => IzleyiciOlayi {
            tur: "bekliyor".into(),
            ad: karsi_ad,
            ..Default::default()
        },
        IzleyiciOlay::Kabul {
            izinler,
            genislik,
            yukseklik,
        } => IzleyiciOlayi {
            tur: "kabul".into(),
            kontrol: izinler.kontrol,
            pano: izinler.pano,
            dosya: izinler.dosya,
            oyun_kolu: izinler.oyun_kolu,
            genislik,
            yukseklik,
            ..Default::default()
        },
        IzleyiciOlay::Kare {
            genislik,
            yukseklik,
            rgba,
        } => {
            let simdi = std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap_or_default()
                .as_millis() as u64;
            let onceki_ms = SON_KARE_MS.load(Ordering::Relaxed);
            let zaman_asimi = simdi.saturating_sub(onceki_ms) > 500;
            // Dart önceki kareyi çizmediyse bunu atla; sıradaki daha yeni olacak.
            // 500ms aşılmışsa (arka plan/donma) kilit otomatik sıfırlanır.
            if !KARE_SERBEST.swap(false, Ordering::SeqCst) && !zaman_asimi {
                return None;
            }
            SON_KARE_MS.store(simdi, Ordering::Relaxed);
            IzleyiciOlayi {
                tur: "kare".into(),
                genislik,
                yukseklik,
                rgba,
                ..Default::default()
            }
        }
        // metin: kullanılan yol ("doğrudan" | "relay").
        IzleyiciOlay::Istatistik {
            rtt_ms,
            fps,
            gecikme_ms,
            yol,
        } => IzleyiciOlayi {
            tur: "istatistik".into(),
            rtt_ms,
            fps,
            gecikme_ms,
            metin: yol,
            ..Default::default()
        },
        IzleyiciOlay::YenidenBaglaniyor { deneme } => IzleyiciOlayi {
            tur: "yeniden".into(),
            metin: format!("Bağlantı koptu, yeniden bağlanılıyor… ({deneme})"),
            ..Default::default()
        },
        IzleyiciOlay::Kaydedildi { ad } => IzleyiciOlayi {
            tur: "kaydedildi".into(),
            ad,
            ..Default::default()
        },
        IzleyiciOlay::Koptu { sebep } => IzleyiciOlayi {
            tur: "koptu".into(),
            metin: sebep,
            ..Default::default()
        },
        IzleyiciOlay::Pano(metin) => IzleyiciOlayi {
            tur: "pano".into(),
            metin,
            ..Default::default()
        },
        IzleyiciOlay::TerminalListesi(pencereler) => IzleyiciOlayi {
            tur: "terminal_liste".into(),
            metin: serde_json::to_string(&pencereler).unwrap_or_else(|_| "[]".into()),
            ..Default::default()
        },
        IzleyiciOlay::TerminalDurum { acik, hata } => IzleyiciOlayi {
            tur: if acik && hata.is_some() {
                "terminal_uyari"
            } else {
                "terminal_durum"
            }
            .into(),
            metin: hata.unwrap_or_else(|| if acik { "acik" } else { "kapali" }.into()),
            ..Default::default()
        },
        IzleyiciOlay::Dosya {
            ad,
            gonderilen,
            toplam,
            bitti,
            hata,
        } => IzleyiciOlayi {
            tur: "dosya".into(),
            ad,
            gonderilen,
            toplam,
            bitti,
            metin: hata,
            ..Default::default()
        },
        IzleyiciOlay::KolAlgilandi => IzleyiciOlayi {
            tur: "kol".into(),
            ..Default::default()
        },
        IzleyiciOlay::Titresim { slot, buyuk, kucuk } => IzleyiciOlayi {
            tur: "titresim".into(),
            slot,
            buyuk,
            kucuk,
            ..Default::default()
        },
        IzleyiciOlay::KanitYenile => IzleyiciOlayi {
            tur: "kanit_yenile".into(),
            ..Default::default()
        },
    };
    Some(dto)
}

fn izleyici_pompala(
    nesil: u64,
    sonuc: anyhow::Result<izleyici::Izleyici>,
    olay_gonder: Arc<dyn Fn(IzleyiciOlayi) -> bool + Send + Sync>,
) {
    let mut iz = match sonuc {
        Ok(i) => i,
        Err(e) => {
            if izleyici_nesli_gecerli(nesil) {
                let _ = olay_gonder(IzleyiciOlayi {
                    tur: "hata".into(),
                    metin: e.to_string(),
                    ..Default::default()
                });
            }
            return;
        }
    };
    let mut alici = std::mem::replace(&mut iz.olaylar, tokio::sync::mpsc::channel(1).1);
    let iz = Arc::new(iz);
    {
        let mut kilit = izleyici_kilidi();
        if !izleyici_nesli_gecerli(nesil) {
            drop(kilit);
            iz.kapat();
            return;
        }
        if let Some(eski) = kilit.take() {
            drop(kilit);
            eski.iz.kapat();
            kilit = izleyici_kilidi();
            if !izleyici_nesli_gecerli(nesil) {
                drop(kilit);
                iz.kapat();
                return;
            }
        }
        *kilit = Some(EtkinIzleyici {
            iz,
            nesil,
            kol_izni: false,
            kol_sirasi: 0,
        });
        KARE_SERBEST.store(true, Ordering::SeqCst);
    }
    rt().spawn(async move {
        while let Some(o) = alici.recv().await {
            if !izleyici_nesli_gecerli(nesil) {
                break;
            }
            let koptu = matches!(o, IzleyiciOlay::Koptu { .. });
            if koptu {
                izleyici_nesil_temizle(nesil);
            }
            if let IzleyiciOlay::Kabul { izinler, .. } = &o {
                izleyici_kol_izni_yaz(nesil, izinler.oyun_kolu);
            }
            let Some(dto) = izleyici_dto(o) else {
                continue;
            };
            if !olay_gonder(dto) {
                break;
            }
            if koptu {
                break;
            }
        }
        izleyici_nesil_temizle(nesil);
    });
}

/// Dart kareyi ekrana çizdiğinde çağırır.
#[flutter_rust_bridge::frb(sync)]
pub fn kare_cizildi() {
    KARE_SERBEST.store(true, Ordering::SeqCst);
}

/// Arka plandan dönüşte veya donma durumunda izleyiciyi ve kare kilidini canlandırır.
#[flutter_rust_bridge::frb(sync)]
pub fn izleyici_canlandir() {
    KARE_SERBEST.store(true, Ordering::SeqCst);
    if let Some(iz) = mevcut_izleyici() {
        if iz.kapali_mi() {
            iz.yeniden_baglan();
        }
    }
}

/// Kopan veya takılan bağlantıyı aynı oturuma hemen yeniden bağlar.
#[flutter_rust_bridge::frb(sync)]
pub fn izleyici_yeniden_baglan() {
    KARE_SERBEST.store(true, Ordering::SeqCst);
    if let Some(iz) = mevcut_izleyici() {
        iz.yeniden_baglan();
    }
}

/// Bağlı host telefon mikrofonunu kabul edebilir mi?
#[flutter_rust_bridge::frb(sync)]
pub fn izleyici_ses_destegi() -> bool {
    mevcut_izleyici().is_some_and(|iz| iz.ses_destegi())
}

/// Windows hostta telefon mikrofonu sürücüsü eksik mi?
#[flutter_rust_bridge::frb(sync)]
pub fn izleyici_ses_surucu_yok() -> bool {
    mevcut_izleyici().is_some_and(|iz| iz.ses_surucu_yok())
}

/// Whether the connected PC predates phone microphone support.
#[flutter_rust_bridge::frb(sync)]
pub fn izleyici_ses_host_eski() -> bool {
    mevcut_izleyici().is_some_and(|iz| afudesk_core::izleyici_ses_host_eski(&iz))
}

pub fn izleyici_girdi(g: GirdiOlayi) {
    let Some(iz) = mevcut_izleyici() else {
        return;
    };
    if let Some(komut) = terminal_komutu(&g) {
        let _ = GIRDI_KUYRUGU.send((iz, GirdiIsi::Terminal(komut)));
        return;
    }
    let girdi = match g.tur.as_str() {
        "konum" => Girdi::FareKonum {
            x: g.x as f32,
            y: g.y as f32,
        },
        "fare" => Girdi::FareTus {
            tus: match g.ad.as_str() {
                "sag" => FareTusu::Sag,
                "orta" => FareTusu::Orta,
                _ => FareTusu::Sol,
            },
            basili: g.basili,
        },
        "kaydir" => Girdi::Kaydir { dx: g.dx, dy: g.dy },
        "tus" => Girdi::Tus {
            hid: g.hid,
            ad: g.ad,
            basili: g.basili,
        },
        "metin" => Girdi::Metin(g.metin),
        "ses_ac" => Girdi::SesAc,
        "ses" if g.veri.len() == 640 => {
            if !ses_yer_ayir(&SES_BEKLEYEN) {
                return;
            }
            Girdi::Ses(g.veri)
        }
        "ses_kapat" => Girdi::SesKapat,
        _ => return,
    };
    let _ = GIRDI_KUYRUGU.send((iz, GirdiIsi::Girdi(girdi)));
}

enum GirdiIsi {
    Girdi(Girdi),
    Terminal(Kontrol),
}

type GirdiGonderici = tokio::sync::mpsc::UnboundedSender<(Arc<izleyici::Izleyici>, GirdiIsi)>;

fn girdi_kuyrugu_kur<T: Send + 'static, F, Fut>(
    mut isleyici: F,
) -> tokio::sync::mpsc::UnboundedSender<T>
where
    F: FnMut(T) -> Fut + Send + 'static,
    Fut: Future<Output = ()> + Send + 'static,
{
    let (tx, mut rx) = tokio::sync::mpsc::unbounded_channel::<T>();
    rt().spawn(async move {
        while let Some(oge) = rx.recv().await {
            isleyici(oge).await;
        }
    });
    tx
}

/// Tek FIFO kuyruk + tek gönderici görev: girdiler (tuş bas/bırak dahil) geliş sırasıyla gider.
static GIRDI_KUYRUGU: LazyLock<GirdiGonderici> = LazyLock::new(|| {
    girdi_kuyrugu_kur(|(iz, is): (Arc<izleyici::Izleyici>, GirdiIsi)| async move {
        match is {
            GirdiIsi::Girdi(g) => {
                let ses = matches!(g, Girdi::Ses(_));
                let _ = tokio::time::timeout(GIRDI_GONDER_ZAMAN_ASIMI, iz.gonder(g)).await;
                if ses {
                    SES_BEKLEYEN.fetch_sub(1, Ordering::SeqCst);
                }
            }
            GirdiIsi::Terminal(k) => {
                let _ = iz.terminal_komut(k).await;
            }
        }
    })
});

/// Mevcut DTO kullanılır; terminal komutları Girdi olarak karşıya gönderilmez.
fn terminal_komutu(g: &GirdiOlayi) -> Option<Kontrol> {
    match g.tur.as_str() {
        "terminal_liste" => Some(Kontrol::TerminalListesi),
        "terminal_ac" => {
            let id = g.metin.parse::<u64>().ok().filter(|id| *id != 0)?;
            let en = u32::try_from(g.dx).ok().filter(|v| *v > 0)?;
            let boy = u32::try_from(g.dy).ok().filter(|v| *v > 0)?;
            Some(Kontrol::TerminalModu {
                ac: Some(id),
                en,
                boy,
            })
        }
        "terminal_kapat" => Some(Kontrol::TerminalModu {
            ac: None,
            en: 0,
            boy: 0,
        }),
        _ => None,
    }
}

#[cfg(test)]
mod terminal_testleri {
    use super::*;

    #[test]
    fn terminal_kimligi_tam_hassasiyetle_aktarilir() {
        let g = GirdiOlayi {
            tur: "terminal_ac".into(),
            metin: u64::MAX.to_string(),
            dx: 390,
            dy: 844,
            ..Default::default()
        };
        assert_eq!(
            terminal_komutu(&g),
            Some(Kontrol::TerminalModu {
                ac: Some(u64::MAX),
                en: 390,
                boy: 844,
            })
        );
    }

    #[test]
    fn gecersiz_terminal_istekleri_gonderilmez() {
        for (id, en, boy) in [
            ("0", 390, 844),
            ("abc", 390, 844),
            ("42", -1, 844),
            ("42", 390, 0),
        ] {
            assert!(terminal_komutu(&GirdiOlayi {
                tur: "terminal_ac".into(),
                metin: id.into(),
                dx: en,
                dy: boy,
                ..Default::default()
            })
            .is_none());
        }
    }

    #[test]
    fn liste_ve_kapat_girdi_degildir() {
        assert_eq!(
            terminal_komutu(&GirdiOlayi {
                tur: "terminal_liste".into(),
                ..Default::default()
            }),
            Some(Kontrol::TerminalListesi)
        );
        assert_eq!(
            terminal_komutu(&GirdiOlayi {
                tur: "terminal_kapat".into(),
                ..Default::default()
            }),
            Some(Kontrol::TerminalModu {
                ac: None,
                en: 0,
                boy: 0
            })
        );
        assert!(terminal_komutu(&GirdiOlayi {
            tur: "metin".into(),
            metin: "terminal_ac".into(),
            ..Default::default()
        })
        .is_none());
    }

    static HOST_TEST_KILIT: Mutex<()> = Mutex::new(());

    #[test]
    fn host_kod_ac_host_kurulmadan_bayragi_tutar() {
        let _seri = HOST_TEST_KILIT.lock().unwrap_or_else(|e| e.into_inner());
        KOD_ACIK.store(false, Ordering::SeqCst);
        host_kod_ac(true);
        assert!(KOD_ACIK.load(Ordering::SeqCst));
        host_kod_ac(false);
        assert!(!KOD_ACIK.load(Ordering::SeqCst));
        // host_durdur de bayrağı sıfırlar (paylaşılan statik: aynı testte).
        host_kod_ac(true);
        host_durdur();
        assert!(!KOD_ACIK.load(Ordering::SeqCst));
    }

    fn sahte_host_kur(ayar: HostAyar) -> anyhow::Result<host::Host> {
        let fab = Arc::new(afudesk_core::platform::sahte::SahteFabrika::new(64, 48));
        rt().block_on(host::baslat(ayar, fab))
    }

    #[test]
    fn tur9_bulgu3_host_durdur_sonrasi_tamamlanan_host_baslat_yetim_host_birakmaz() {
        let _seri = HOST_TEST_KILIT.lock().unwrap_or_else(|e| e.into_inner());
        host_durdur();
        let (basladi_tx, basladi_rx) = std::sync::mpsc::channel();
        let (devam_tx, devam_rx) = std::sync::mpsc::channel();
        let (olay_tx, olay_rx) = std::sync::mpsc::channel();
        let gonder: Arc<dyn Fn(HostOlayi) -> bool + Send + Sync> =
            Arc::new(move |o| olay_tx.send(o).is_ok());

        let isci = std::thread::spawn(move || {
            host_baslat_gorevi(
                "TestPC".into(),
                "123456".into(),
                false,
                None,
                true,
                gonder,
                move |ayar| {
                    let _ = basladi_tx.send(());
                    let _ = devam_rx.recv();
                    sahte_host_kur(ayar)
                },
            );
        });

        basladi_rx
            .recv_timeout(std::time::Duration::from_secs(5))
            .unwrap();
        // host_durdur HOST_BASLAT_KILIT'i beklemeden hemen döner.
        host_durdur();
        assert!(host_adresleri().is_none());

        let _ = devam_tx.send(());
        isci.join().unwrap();

        assert!(host_adresleri().is_none());
        assert!(
            olay_rx.try_recv().is_err(),
            "İptal edilen host_baslat olay yaymamalı"
        );
    }

    #[test]
    fn tur9_bulgu3_hizli_kapat_ac_yarisinda_ikinci_host_korunur() {
        let _seri = HOST_TEST_KILIT.lock().unwrap_or_else(|e| e.into_inner());
        host_durdur();
        let (b1_tx, b1_rx) = std::sync::mpsc::channel();
        let (d1_tx, d1_rx) = std::sync::mpsc::channel();
        let (o1_tx, o1_rx) = std::sync::mpsc::channel();
        let (o2_tx, o2_rx) = std::sync::mpsc::channel();

        let t1 = std::thread::spawn(move || {
            host_baslat_gorevi(
                "Bir".into(),
                "111111".into(),
                false,
                None,
                true,
                Arc::new(move |o| o1_tx.send(o).is_ok()),
                move |ayar| {
                    let _ = b1_tx.send(());
                    let _ = d1_rx.recv();
                    sahte_host_kur(ayar)
                },
            );
        });
        b1_rx
            .recv_timeout(std::time::Duration::from_secs(5))
            .unwrap();

        host_durdur();

        let t2 = std::thread::spawn(move || {
            host_baslat_gorevi(
                "Iki".into(),
                "222222".into(),
                false,
                None,
                true,
                Arc::new(move |o| o2_tx.send(o).is_ok()),
                sahte_host_kur,
            );
        });
        // İkinci başlatmanın sıraya girip HOST_NESLI'ni almasını bekle.
        std::thread::sleep(std::time::Duration::from_millis(20));
        let _ = d1_tx.send(());
        t1.join().unwrap();
        t2.join().unwrap();

        let olay = o2_rx
            .recv_timeout(std::time::Duration::from_secs(5))
            .expect("İkinci host hazır olayı gelmeli");
        assert_eq!(olay.tur, "hazir");
        assert!(host_adresleri().is_some());
        assert!(o1_rx.try_recv().is_err());

        host_durdur();
        assert!(host_adresleri().is_none());
    }

    #[test]
    fn tur9_bulgu2_hata_sonrasi_host_temizlenir_ama_yeni_host_korunur() {
        let _seri = HOST_TEST_KILIT.lock().unwrap_or_else(|e| e.into_inner());
        host_durdur();
        let (o1_tx, o1_rx) = std::sync::mpsc::channel();
        let (yapay_tx1, yapay_rx1) = tokio::sync::mpsc::channel(4);
        let yapay_rx1 = std::sync::Mutex::new(Some(yapay_rx1));

        host_baslat_gorevi(
            "TestPC".into(),
            "123456".into(),
            false,
            None,
            true,
            Arc::new(move |o| o1_tx.send(o).is_ok()),
            move |ayar| {
                let mut h = sahte_host_kur(ayar)?;
                h.olaylar = yapay_rx1.lock().unwrap().take().unwrap();
                Ok(h)
            },
        );
        assert!(host_adresleri().is_some());

        yapay_tx1
            .blocking_send(HostOlay::Hata("Ağ bağlantısı bulunamadı.".into()))
            .unwrap();
        let olay = o1_rx
            .recv_timeout(std::time::Duration::from_secs(5))
            .unwrap();
        assert_eq!(olay.tur, "hata");
        assert!(
            host_adresleri().is_none(),
            "Hata olayında ölü HOST hemen temizlenmeli"
        );

        // İkinci host varken birinci hostun alıcı kapanışı ikinciyi silmemeli.
        let (o2_tx, _o2_rx) = std::sync::mpsc::channel();
        let (o3_tx, _o3_rx) = std::sync::mpsc::channel();
        let (yapay_tx2, yapay_rx2) = tokio::sync::mpsc::channel(4);
        let yapay_rx2 = std::sync::Mutex::new(Some(yapay_rx2));
        host_baslat_gorevi(
            "Ilk".into(),
            "111111".into(),
            false,
            None,
            true,
            Arc::new(move |o| o2_tx.send(o).is_ok()),
            move |ayar| {
                let mut h = sahte_host_kur(ayar)?;
                h.olaylar = yapay_rx2.lock().unwrap().take().unwrap();
                Ok(h)
            },
        );
        host_baslat_gorevi(
            "Yeni".into(),
            "222222".into(),
            false,
            None,
            true,
            Arc::new(move |o| o3_tx.send(o).is_ok()),
            sahte_host_kur,
        );
        drop(yapay_tx2);
        std::thread::sleep(std::time::Duration::from_millis(50));
        assert!(
            host_adresleri().is_some(),
            "Eski alıcının kapanışı yeni HOST'u silmemeli"
        );

        host_durdur();
    }
    #[test]
    fn ses_kuyrugu_sinirlidir() {
        let sayac = std::sync::atomic::AtomicUsize::new(0);
        for _ in 0..SES_BEKLEYEN_SINIR {
            assert!(ses_yer_ayir(&sayac));
        }
        assert!(!ses_yer_ayir(&sayac));
        sayac.fetch_sub(1, Ordering::SeqCst);
        assert!(ses_yer_ayir(&sayac));
    }

    #[test]
    fn girdi_kuyrugu_fifo_sirasini_korur() {
        let (sonuc_tx, sonuc_rx) = std::sync::mpsc::channel();
        let tx = girdi_kuyrugu_kur(move |(id, gecikme_ms): (usize, u64)| {
            let sonuc_tx = sonuc_tx.clone();
            async move {
                if gecikme_ms > 0 {
                    tokio::time::sleep(std::time::Duration::from_millis(gecikme_ms)).await;
                }
                let _ = sonuc_tx.send(id);
            }
        });
        for i in 0..20 {
            let gecikme = if i % 2 == 0 { 5 } else { 0 };
            tx.send((i, gecikme)).unwrap();
        }
        let sira: Vec<usize> = (0..20)
            .map(|_| {
                sonuc_rx
                    .recv_timeout(std::time::Duration::from_secs(5))
                    .expect("kuyruk tamamlanmadi")
            })
            .collect();
        assert_eq!(sira, (0..20).collect::<Vec<_>>());
    }

    fn sahte_yerel_host_ac() -> (host::Host, String, String) {
        let mut h = sahte_host_kur(HostAyar {
            ad: "TestHost".into(),
            upnp: false,
            parola: String::new(),
            yalniz_yerel: true,
            dosya_klasoru: None,
            veri_klasoru: None,
            kod_acik: true,
        })
        .unwrap();
        let hazir = rt()
            .block_on(async {
                tokio::time::timeout(std::time::Duration::from_secs(5), h.olaylar.recv()).await
            })
            .unwrap()
            .unwrap();
        match hazir {
            HostOlay::Hazir { kod, parola, .. } => (h, kod, parola),
            other => panic!("Hazir bekleniyordu: {other:?}"),
        }
    }

    fn hostta_kabul_ve_koptu_bekle(h: &mut host::Host) {
        let istek = rt()
            .block_on(async {
                tokio::time::timeout(std::time::Duration::from_secs(5), h.olaylar.recv()).await
            })
            .unwrap()
            .unwrap();
        assert!(matches!(istek, HostOlay::Istek { .. }), "{istek:?}");
        let tx = h.komut_gonderici();
        let sonuc = rt().block_on(async {
            let _ = tx
                .send(HostKomut::Kabul(Izinler {
                    kontrol: false,
                    pano: false,
                    dosya: false,
                    oyun_kolu: false,
                }))
                .await;
            tokio::time::timeout(std::time::Duration::from_secs(5), async {
                loop {
                    match h.olaylar.recv().await {
                        Some(HostOlay::Koptu { .. }) => break true,
                        Some(_) => continue,
                        None => break false,
                    }
                }
            })
            .await
        });
        assert!(sonuc.unwrap(), "Kapanan izleyici host tarafinda Koptu uretmeli");
    }

    #[test]
    fn tur11_bulgu2_izleyici_kapat_bekleyen_baglantiyi_keser_ve_gec_sonucu_kapatir() {
        let _seri = IZLEYICI_TEST_KILIT.blocking_lock();
        let _host_seri = HOST_TEST_KILIT.lock().unwrap_or_else(|e| e.into_inner());
        izleyici_kapat();
        // 1) block_on icindeki bekleyen baglanti izleyici_kapat ile aninda duser.
        let (basladi_tx, basladi_rx) = std::sync::mpsc::channel();
        let (olay_tx, olay_rx) = std::sync::mpsc::channel();
        let (bitti_tx, bitti_rx) = std::sync::mpsc::channel();
        let isci = std::thread::spawn(move || {
            izleyici_baglan_gorevi(
                Arc::new(move |o| olay_tx.send(o).is_ok()),
                move |_| async move {
                    let _ = basladi_tx.send(());
                    tokio::time::sleep(std::time::Duration::from_secs(30)).await;
                    anyhow::bail!("zaman asimi")
                },
            );
            let _ = bitti_tx.send(());
        });
        basladi_rx
            .recv_timeout(std::time::Duration::from_secs(2))
            .unwrap();
        izleyici_kapat();
        bitti_rx
            .recv_timeout(std::time::Duration::from_secs(2))
            .expect("izleyici_kapat bekleyen baglantiyi hemen dusurmeli");
        isci.join().unwrap();
        assert!(mevcut_izleyici().is_none());
        assert!(olay_rx.try_recv().is_err());

        // 2) Yaris sinirinda tamamlanan eski baglanti sonucu hemen kapatilir.
        let (mut h, kod, parola) = sahte_yerel_host_ac();
        let eski_nesil = izleyici_hazirla();
        let iz = rt()
            .block_on(izleyici::baglan(&kod, &parola, "GecIzleyici"))
            .unwrap();
        izleyici_kapat();

        let (gec_tx, gec_rx) = std::sync::mpsc::channel();
        izleyici_pompala(eski_nesil, Ok(iz), Arc::new(move |o| gec_tx.send(o).is_ok()));
        assert!(mevcut_izleyici().is_none());
        assert!(gec_rx.try_recv().is_err());
        hostta_kabul_ve_koptu_bekle(&mut h);
        h.durdur();
    }

    #[test]
    fn tur11_bulgu2_hizli_yeni_baglanti_eski_gec_sonuca_ezilmez() {
        let _seri = IZLEYICI_TEST_KILIT.blocking_lock();
        let _host_seri = HOST_TEST_KILIT.lock().unwrap_or_else(|e| e.into_inner());
        izleyici_kapat();
        let (mut h1, kod1, parola1) = sahte_yerel_host_ac();
        let (mut h2, kod2, parola2) = sahte_yerel_host_ac();

        let nesil1 = izleyici_hazirla();
        let iz1 = rt()
            .block_on(izleyici::baglan(&kod1, &parola1, "IlkIzleyici"))
            .unwrap();

        let (o2_tx, _o2_rx) = std::sync::mpsc::channel();
        izleyici_baglan_gorevi(
            Arc::new(move |o| o2_tx.send(o).is_ok()),
            move |_| async move { izleyici::baglan(&kod2, &parola2, "IkinciIzleyici").await },
        );
        let aktif_iz2 = mevcut_izleyici().expect("Ikinci izleyici aktif olmali");
        assert!(!aktif_iz2.kapali_mi());

        let (o1_tx, o1_rx) = std::sync::mpsc::channel();
        izleyici_pompala(nesil1, Ok(iz1), Arc::new(move |o| o1_tx.send(o).is_ok()));

        assert!(o1_rx.try_recv().is_err());
        let hala_aktif = mevcut_izleyici().expect("Ikinci izleyici korunmali");
        assert!(Arc::ptr_eq(&aktif_iz2, &hala_aktif));
        assert!(!hala_aktif.kapali_mi());
        hostta_kabul_ve_koptu_bekle(&mut h1);

        izleyici_kapat();
        h1.durdur();
        h2.durdur();
    }

    #[test]
    fn tur11_bulgu2_sink_ve_koptu_sonrasi_izleyici_temizlenir_eski_pompa_yeniyi_silmez() {
        let _seri = IZLEYICI_TEST_KILIT.blocking_lock();
        let _host_seri = HOST_TEST_KILIT.lock().unwrap_or_else(|e| e.into_inner());
        izleyici_kapat();
        let (mut h1, kod1, parola1) = sahte_yerel_host_ac();
        let (mut h2, kod2, parola2) = sahte_yerel_host_ac();
        let (mut h3, kod3, parola3) = sahte_yerel_host_ac();
        let (mut h4, kod4, parola4) = sahte_yerel_host_ac();

        // 1) Sink kapaninca (olay_gonder == false) izleyici temizlenir ve kapatilir.
        let nesil1 = izleyici_hazirla();
        let mut iz1 = rt()
            .block_on(izleyici::baglan(&kod1, &parola1, "SinkKapali"))
            .unwrap();
        let (tx1, rx1) = tokio::sync::mpsc::channel(4);
        iz1.olaylar = rx1;
        izleyici_pompala(nesil1, Ok(iz1), Arc::new(|_| false));
        let ref1 = mevcut_izleyici().expect("iz1 yerlesmis olmali");
        tx1.blocking_send(IzleyiciOlay::OnayBekleniyor {
            karsi_ad: "Host".into(),
        })
        .unwrap();
        rt().block_on(async {
            tokio::time::timeout(std::time::Duration::from_secs(2), async {
                loop {
                    if mevcut_izleyici().is_none() && ref1.kapali_mi() {
                        break;
                    }
                    tokio::time::sleep(std::time::Duration::from_millis(5)).await;
                }
            })
            .await
        })
        .expect("Sink kapaninca izleyici temizlenip kapatilmali");

        // 2) Koptu olayinda olay iletilir, izleyici temizlenir ve kapatilir.
        let nesil2 = izleyici_hazirla();
        let mut iz2 = rt()
            .block_on(izleyici::baglan(&kod2, &parola2, "KoptuIz"))
            .unwrap();
        let (tx2, rx2) = tokio::sync::mpsc::channel(4);
        iz2.olaylar = rx2;
        let (o2_tx, o2_rx) = std::sync::mpsc::channel();
        izleyici_pompala(nesil2, Ok(iz2), Arc::new(move |o| o2_tx.send(o).is_ok()));
        let ref2 = mevcut_izleyici().unwrap();
        tx2.blocking_send(IzleyiciOlay::Koptu {
            sebep: "bitti".into(),
        })
        .unwrap();
        let olay = o2_rx
            .recv_timeout(std::time::Duration::from_secs(2))
            .unwrap();
        assert_eq!(olay.tur, "koptu");
        assert!(mevcut_izleyici().is_none());
        assert!(ref2.kapali_mi());

        // 3) Yeni oturum varken eski pompanin cikisi yeni izleyiciyi silmez.
        let nesil3 = izleyici_hazirla();
        let mut iz3 = rt()
            .block_on(izleyici::baglan(&kod3, &parola3, "EskiPompa"))
            .unwrap();
        let (tx3, rx3) = tokio::sync::mpsc::channel(4);
        iz3.olaylar = rx3;
        let (o3_tx, _o3_rx) = std::sync::mpsc::channel();
        izleyici_pompala(nesil3, Ok(iz3), Arc::new(move |o| o3_tx.send(o).is_ok()));
        let ref3 = mevcut_izleyici().unwrap();

        let (o4_tx, _o4_rx) = std::sync::mpsc::channel();
        izleyici_baglan_gorevi(
            Arc::new(move |o| o4_tx.send(o).is_ok()),
            move |_| async move { izleyici::baglan(&kod4, &parola4, "YeniIz").await },
        );
        assert!(ref3.kapali_mi());
        let ref4 = mevcut_izleyici().unwrap();
        drop(tx3);
        std::thread::sleep(std::time::Duration::from_millis(50));
        let hala_aktif = mevcut_izleyici().expect("Eski pompa yeni izleyiciyi silmemeli");
        assert!(Arc::ptr_eq(&ref4, &hala_aktif));
        assert!(!hala_aktif.kapali_mi());

        izleyici_kapat();
        h1.durdur();
        h2.durdur();
        h3.durdur();
        h4.durdur();
    }

    #[test]
    fn tur12_bulgu1_kapatma_ve_hazirlik_nesli_izleyici_kilidi_altinda_artirir() {
        let _seri = IZLEYICI_TEST_KILIT.blocking_lock();
        izleyici_kapat();
        // Eski çağrı nesli artırıp izleyiciyi almadan önce duraklayamaz: kilit başkasındayken
        // nesil değişmez, kilit alınınca artış ve alma birlikte olur.
        for kapat_yolu in [true, false] {
            let once = IZLEYICI_NESLI.load(Ordering::SeqCst);
            let kilit = izleyici_kilidi();
            let (tx, rx) = std::sync::mpsc::channel();
            let isci = std::thread::spawn(move || {
                if kapat_yolu {
                    izleyici_kapat();
                } else {
                    izleyici_hazirla();
                }
                let _ = tx.send(());
            });
            assert!(rx
                .recv_timeout(std::time::Duration::from_millis(100))
                .is_err());
            assert_eq!(
                IZLEYICI_NESLI.load(Ordering::SeqCst),
                once,
                "nesil izleyici kilidi alinmadan artmamali (kapat_yolu={kapat_yolu})"
            );
            drop(kilit);
            rx.recv_timeout(std::time::Duration::from_secs(2)).unwrap();
            isci.join().unwrap();
            assert_eq!(IZLEYICI_NESLI.load(Ordering::SeqCst), once + 1);
        }
        assert!(mevcut_izleyici().is_none());
    }

    #[test]
    fn tur12_bulgu2_eski_kabul_yeni_oturumun_oyun_kolu_iznini_ezmez() {
        let _seri = IZLEYICI_TEST_KILIT.blocking_lock();
        let _host_seri = HOST_TEST_KILIT.lock().unwrap_or_else(|e| e.into_inner());
        izleyici_kapat();
        let (mut h1, kod1, parola1) = sahte_yerel_host_ac();
        let (mut h2, kod2, parola2) = sahte_yerel_host_ac();
        let kol_durumu =
            || izleyici_kilidi().as_ref().map(|e| (e.nesil, e.kol_izni, e.kol_sirasi));
        let kabul = |oyun_kolu| IzleyiciOlay::Kabul {
            izinler: Izinler {
                kontrol: false,
                pano: false,
                dosya: false,
                oyun_kolu,
            },
            genislik: 64,
            yukseklik: 48,
        };
        let durum_bekle = |beklenen| {
            rt().block_on(async {
                tokio::time::timeout(std::time::Duration::from_secs(2), async {
                    while kol_durumu() != beklenen {
                        tokio::time::sleep(std::time::Duration::from_millis(5)).await;
                    }
                })
                .await
            })
            .expect("kabul olayi oyun kolu iznini yazmali");
        };
        let kol = || izleyici_kol(0, 1, 0, 0, 0, 0, 0, 0);

        // Eski oturum oyun kolu izniyle kabul edilir.
        let nesil1 = izleyici_hazirla();
        let mut iz1 = rt()
            .block_on(izleyici::baglan(&kod1, &parola1, "EskiKol"))
            .unwrap();
        let (tx1, rx1) = tokio::sync::mpsc::channel(4);
        iz1.olaylar = rx1;
        izleyici_pompala(nesil1, Ok(iz1), Arc::new(|_| true));
        tx1.blocking_send(kabul(true)).unwrap();
        durum_bekle(Some((nesil1, true, 0)));
        kol();
        assert_eq!(kol_durumu(), Some((nesil1, true, 1)));

        // Yeni oturum izinsiz ve sıfır sırayla başlar; izin gelmeden kol girdisi düşer.
        let nesil2 = izleyici_hazirla();
        let mut iz2 = rt()
            .block_on(izleyici::baglan(&kod2, &parola2, "YeniKol"))
            .unwrap();
        let (tx2, rx2) = tokio::sync::mpsc::channel(4);
        iz2.olaylar = rx2;
        izleyici_pompala(nesil2, Ok(iz2), Arc::new(|_| true));
        assert_eq!(kol_durumu(), Some((nesil2, false, 0)));
        kol();
        assert_eq!(kol_durumu(), Some((nesil2, false, 0)));
        tx2.blocking_send(kabul(true)).unwrap();
        durum_bekle(Some((nesil2, true, 0)));

        // Nesil kontrolünü geçmiş eski pompa kendi izinsiz kabulünü işlese bile
        // yazım yeni oturuma ulaşmaz; kol girdisi yeni izleyiciden gönderilir.
        izleyici_kol_izni_yaz(nesil1, false);
        assert_eq!(kol_durumu(), Some((nesil2, true, 0)));
        kol();
        assert_eq!(kol_durumu(), Some((nesil2, true, 1)));

        drop(tx1);
        drop(tx2);
        izleyici_kapat();
        h1.durdur();
        h2.durdur();
    }
}

/// Dart'tan gelen oyun kolu durumunu mevcut datagram yoluna verir; sıra numarasını Rust atar.
pub fn izleyici_kol(
    slot: u8,
    dugmeler: u16,
    sol_x: i16,
    sol_y: i16,
    sag_x: i16,
    sag_y: i16,
    sol_tetik: u8,
    sag_tetik: u8,
) {
    let (iz, sira) = {
        let mut kilit = izleyici_kilidi();
        let Some(e) = kilit.as_mut().filter(|e| e.kol_izni) else {
            return;
        };
        let sira = e.kol_sirasi;
        e.kol_sirasi = sira.wrapping_add(1);
        (Arc::clone(&e.iz), sira)
    };
    rt().spawn(async move {
        iz.gonder(Girdi::Kol(afudesk_core::protokol::KolDurumu {
            slot,
            sira,
            dugmeler,
            sol_x,
            sol_y,
            sag_x,
            sag_y,
            sol_tetik,
            sag_tetik,
        }))
        .await;
    });
}

/// Dosyayı karşı tarafa gönderir; ilerleme/sonuç izleyici akışına `tur = "dosya"` olarak gelir.
pub fn izleyici_dosya_gonder(yol: String) {
    let Some(iz) = mevcut_izleyici() else {
        return;
    };
    let _g = rt().enter();
    // Görev arka planda sürer; sonuç olay olarak gelir.
    drop(iz.dosya_gonder(yol));
}

pub fn izleyici_kapat() {
    izleyici_hazirla();
}

/// Zehirlenmiş kilit bir önceki hatanın izidir; içeriği yine de geçerlidir.
fn izleyici_kilidi() -> std::sync::MutexGuard<'static, Option<EtkinIzleyici>> {
    IZLEYICI.lock().unwrap_or_else(|e| e.into_inner())
}

#[flutter_rust_bridge::frb(init)]
pub fn init_app() {
    flutter_rust_bridge::setup_default_user_utils();
    // Android keeps the process alive after the engine is destroyed.
    super::google::onceki_motor_durumunu_temizle();
}

#[flutter_rust_bridge::frb(sync)]
pub fn kayitli_yeniden_adla(kimlik: String, ad: String) {
    if let Some(v) = veri() {
        let _ = guvenilen::guncelle(&guvenilen::kayit_yolu(&v), |k| {
            guvenilen::etiketle(k, &kimlik, Some(ad), false)
        });
    }
}
#[flutter_rust_bridge::frb(sync)]
pub fn guvenilen_yeniden_adla(kimlik: String, ad: String) {
    if let Some(v) = veri() {
        let _ = guvenilen::guncelle(&guvenilen::kayit_yolu(&v), |k| {
            guvenilen::etiketle(k, &kimlik, Some(ad), true)
        });
    }
}
pub async fn cevrimici_kimlikler() -> Vec<String> {
    let kimlik = HOST
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .as_ref()
        .map(|e| e.host.kimlik());
    let kimlikler = afudesk_core::ag::cevrimici_kimlikler(kimlik).await;
    *ACIK_KIMLIKLER.lock().unwrap() = kimlikler.clone();
    kimlikler
}

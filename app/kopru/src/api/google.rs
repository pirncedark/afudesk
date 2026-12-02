//! Account operations contain no printable credentials. JSON is only a small
//! bridge DTO; authorization always stays inside the core.
use super::afudesk;
use afudesk_core::{
    google_baglanti::{self, Erisim},
    google_drive::CihazKaydi,
    google_oauth::{Giris, MasaustuGiris},
    kimlik,
};
use anyhow::{anyhow, ensure, Context, Result};
use serde_json::{json, Value};
use std::{
    future::Future,
    sync::{Arc, Mutex, Once},
};

// Only fixed diagnostic messages are persisted. Panic payloads can contain
// request URLs or credentials, so unknown payloads must never be copied.
fn guvenli_panik_mesaji(mesaj: &str) -> &'static str {
    if mesaj.contains("Expect rustls-platform-verifier to be initialized") {
        "rustls-platform-verifier: Android JNI context is not initialized"
    } else if mesaj.contains("CryptoProvider") {
        "rustls: CryptoProvider is not configured"
    } else {
        "Rust panic (payload omitted)"
    }
}

fn panik_tanisini_kur() {
    static KURULDU: Once = Once::new();
    let Some(klasor) = afudesk::veri() else {
        return;
    };
    KURULDU.call_once(|| {
        let onceki = std::panic::take_hook();
        std::panic::set_hook(Box::new(move |bilgi| {
            use std::io::Write;
            let mesaj = bilgi
                .payload()
                .downcast_ref::<&str>()
                .copied()
                .or_else(|| bilgi.payload().downcast_ref::<String>().map(String::as_str))
                .unwrap_or("");
            // Capture the directory before installing the hook: no application
            // mutex may be locked while unwinding another application mutex.
            let _ = std::fs::create_dir_all(&klasor);
            if let Ok(mut dosya) = std::fs::OpenOptions::new()
                .create(true)
                .append(true)
                .open(klasor.join("google_panic.log"))
            {
                let _ = write!(
                    dosya,
                    "{} | {}",
                    afudesk_core::kod::simdi(),
                    guvenli_panik_mesaji(mesaj)
                );
                if let Some(konum) = bilgi.location() {
                    let _ = write!(dosya, " | {}:{}", konum.file(), konum.line());
                }
                let _ = writeln!(dosya);
            }
            onceki(bilgi);
        }));
    });
}

enum Bekleyen {
    Masaustu(MasaustuGiris, String),
    Android(Giris),
}
// Keep the audience allowlist with the transaction until remote access starts.
static BEKLEYEN: Mutex<Option<(Bekleyen, Vec<String>)>> = Mutex::new(None);
struct AktifMasaustu {
    id: u64,
    iptal_tx: Option<tokio::sync::oneshot::Sender<()>>,
    iptal_edildi: Arc<std::sync::atomic::AtomicBool>,
}
static MASAUSTU_SIRA: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(1);
static AKTIF_MASAUSTU: Mutex<Option<AktifMasaustu>> = Mutex::new(None);

struct MasaustuBeklemeKoruma {
    id: u64,
}
impl Drop for MasaustuBeklemeKoruma {
    fn drop(&mut self) {
        let mut kilit = AKTIF_MASAUSTU.lock().unwrap_or_else(|e| e.into_inner());
        if kilit.as_ref().is_some_and(|a| a.id == self.id) {
            kilit.take();
        }
    }
}

fn bekleyen_temizle() {
    BEKLEYEN.lock().unwrap_or_else(|e| e.into_inner()).take();
    if let Some(mut aktif) = AKTIF_MASAUSTU.lock().unwrap_or_else(|e| e.into_inner()).take() {
        aktif
            .iptal_edildi
            .store(true, std::sync::atomic::Ordering::SeqCst);
        if let Some(tx) = aktif.iptal_tx.take() {
            let _ = tx.send(());
        }
    }
}

fn bekleyen_var_mi() -> bool {
    BEKLEYEN.lock().unwrap_or_else(|e| e.into_inner()).is_some()
        || AKTIF_MASAUSTU
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .is_some()
}

async fn iptalle_bekle<F, T>(
    fut: F,
    iptal_rx: tokio::sync::oneshot::Receiver<()>,
    iptal_edildi: &std::sync::atomic::AtomicBool,
) -> Result<T>
where
    F: Future<Output = Result<T>>,
{
    let mut fut = std::pin::pin!(fut);
    let mut iptal_rx = std::pin::pin!(iptal_rx);
    std::future::poll_fn(|cx| {
        if iptal_edildi.load(std::sync::atomic::Ordering::SeqCst) {
            return std::task::Poll::Ready(Err(anyhow!("G9")));
        }
        match iptal_rx.as_mut().poll(cx) {
            std::task::Poll::Ready(_) => std::task::Poll::Ready(Err(anyhow!("G9"))),
            std::task::Poll::Pending => fut.as_mut().poll(cx),
        }
    })
    .await
}
static HESAP: Mutex<Option<Arc<Erisim>>> = Mutex::new(None);
// Plaintext lives only in memory and the encrypted native session boundary.
// Deliberately no Debug implementation for this DTO.
#[derive(Clone)]
struct KaliciOturum {
    client_id: String,
    refresh_token: String,
    sub: String,
    nonce: String,
    istemciler: Vec<String>,
}
impl KaliciOturum {
    fn yaz(&self) -> String {
        json!({"client_id":self.client_id, "refresh_token":self.refresh_token,
            "sub":self.sub, "nonce":self.nonce, "istemciler":self.istemciler,
            "platform": if self.refresh_token == "android" { "android" } else { "desktop" }})
        .to_string()
    }
    fn oku(veri: &str) -> Result<Self> {
        ensure!(veri.len() <= 65536, "G9");
        let v: Value = serde_json::from_str(veri).context("G9")?;
        let alan = |ad: &str, azami: usize| -> Result<String> {
            Ok(v[ad]
                .as_str()
                .filter(|s| !s.is_empty() && s.len() <= azami)
                .ok_or_else(|| anyhow!("G9"))?
                .to_owned())
        };
        let client_id = alan("client_id", 512)?;
        let istemciler: Vec<String> =
            serde_json::from_value(v["istemciler"].clone()).context("G9")?;
        ensure!(
            !istemciler.is_empty()
                && istemciler.len() <= 4
                && istemciler.contains(&client_id)
                && istemciler
                    .iter()
                    .all(|id| id.ends_with(".apps.googleusercontent.com") && id.len() <= 512),
            "G9"
        );
        Ok(Self {
            client_id,
            refresh_token: alan("refresh_token", 16384)?,
            sub: alan("sub", 256)?,
            nonce: alan("nonce", 256)?,
            istemciler,
        })
    }
}
static KALICI: Mutex<Option<KaliciOturum>> = Mutex::new(None);

// Only the matching encrypted-vault write may acknowledge a rotation.
static KAYIT_SIRA: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(1);
static BEKLEYEN_KAYIT: Mutex<Option<u64>> = Mutex::new(None);
// Tracks the last desktop reachability published to Drive so disabled hosts do
// not keep emitting heartbeats, while still publishing false once on transition.
static SON_YAYIN_ERISIM: std::sync::atomic::AtomicU8 = std::sync::atomic::AtomicU8::new(0);
static MOTOR_NESLI: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);

fn son_yayin_erisim_oku() -> Option<bool> {
    match SON_YAYIN_ERISIM.load(std::sync::atomic::Ordering::SeqCst) {
        1 => Some(false),
        2 => Some(true),
        _ => None,
    }
}

fn son_yayin_erisim_yaz(acik: bool) {
    SON_YAYIN_ERISIM.store(if acik { 2 } else { 1 }, std::sync::atomic::Ordering::SeqCst);
}

fn son_yayin_erisim_temizle() {
    SON_YAYIN_ERISIM.store(0, std::sync::atomic::Ordering::SeqCst);
}

fn motor_gecerli(nesil: u64) -> Result<()> {
    ensure!(
        nesil == MOTOR_NESLI.load(std::sync::atomic::Ordering::SeqCst),
        "G9"
    );
    Ok(())
}

fn oturum_sonucu() -> Value {
    let hesap_guard = HESAP.lock().unwrap();
    let (ad, eposta, erisim) = if let Some(g) = hesap_guard.as_ref() {
        let name = g.hesap.name().unwrap_or("Google hesabın");
        let email = g.hesap.email().unwrap_or("");
        (name.to_owned(), email.to_owned(), Some(g.cihaz.erisim))
    } else {
        ("Google hesabın".to_owned(), "".to_owned(), None)
    };
    json!({
        "ad": ad,
        "kayitNo": *BEKLEYEN_KAYIT.lock().unwrap(),
        "erisim": erisim,
        "eposta": eposta,
        "oturum": KALICI.lock().unwrap().as_ref().map(KaliciOturum::yaz)
    })
}

async fn kalici_yenile(k: KaliciOturum, nesil: u64) -> Result<Value> {
    let (id, access, rotated) = afudesk_core::google_oauth::yenile(
        &k.client_id,
        masaustu_sir(DESKTOP_SECRET)?,
        &k.refresh_token,
    )
    .await?;
    motor_gecerli(nesil)?;
    let istemciler = istemcileri_birlestir(&k.istemciler, ANDROID_DERLENEN);
    if rotated.is_some() {
        *BEKLEYEN_KAYIT.lock().unwrap() = Some(KAYIT_SIRA.fetch_add(1, std::sync::atomic::Ordering::Relaxed));
    }
    let k = KaliciOturum {
        refresh_token: rotated.unwrap_or(k.refresh_token),
        istemciler,
        ..k
    };
    // Preserve rotation even if the following JWKS/Drive requests fail.
    *KALICI.lock().unwrap() = Some(k.clone());
    let mut cihaz = cihaz()?;
    adresleri_yenile(&mut cihaz);
    let g = Erisim::yenilenmis(id, access, k.istemciler.clone(), cihaz, &k.sub, &k.nonce)
        .await
        .context("G4")?;
    motor_gecerli(nesil)?;
    g.dizin.hesabi_dogrula().await.context("G3")?;
    motor_gecerli(nesil)?;
    // Renewal must not recreate a record that was removed from the account.
    g.dizin.yenile(&g.cihaz).await.context("G3")?;
    motor_gecerli(nesil)?;
    son_yayin_erisim_yaz(g.cihaz.erisim);
    google_baglanti::etkinlestir(g.clone());
    *HESAP.lock().unwrap() = Some(g);
    Ok(oturum_sonucu())
}
// Serializes sign-in, sign-out and directory mutations across await points.
static ISLEM: tokio::sync::Mutex<()> = tokio::sync::Mutex::const_new(());

fn masaustu_sir(derlenen: Option<&str>) -> Result<&str> {
    derlenen
        .filter(|s| !s.trim().is_empty())
        .ok_or_else(|| anyhow!("G2"))
}

// Android binaries never embed the desktop credential, even if the build
// machine happens to have the environment variable set.
#[cfg(not(target_os = "android"))]
const DESKTOP_SECRET: Option<&str> = option_env!("AFUDESK_GOOGLE_DESKTOP_CLIENT_SECRET");
#[cfg(target_os = "android")]
const DESKTOP_SECRET: Option<&str> = None;

// Public OAuth client identifier (not a secret); same value as the Android
// build's default in app/android/app/build.gradle.kts. An explicit build-time
// override wins, so Windows hosts accept Android audiences even without CI vars.
const ANDROID_VARSAYILAN: &str =
    "319814222024-kn349dk2ef91e3t7odpgkp6c99khkfo6.apps.googleusercontent.com";
const ANDROID_DERLENEN: Option<&str> = match option_env!("AFUDESK_GOOGLE_ANDROID_CLIENT_ID") {
    Some(id) if !id.is_empty() => Some(id),
    _ => Some(ANDROID_VARSAYILAN),
};

/// Adds the Android audience to a stored session's list without duplicates.
fn istemcileri_birlestir(kayitli: &[String], android: Option<&str>) -> Vec<String> {
    let mut sonuc = kayitli.to_vec();
    if let Some(id) = android.filter(|id| !id.is_empty()) {
        if !sonuc.iter().any(|mevcut| mevcut == id) {
            sonuc.push(id.to_owned());
        }
    }
    sonuc
}

fn web_istemci<'a>(ayarlar: &'a Value, derlenen: Option<&'a str>) -> Option<&'a str> {
    ayarlar["webClientId"]
        .as_str()
        .filter(|id| !id.is_empty())
        .or(derlenen)
}

fn android_istemci<'a>(ayarlar: &'a Value, derlenen: Option<&'a str>) -> Option<&'a str> {
    ayarlar["androidClientId"]
        .as_str()
        .filter(|id| !id.is_empty())
        .or(derlenen)
}

fn istemciler(desktop: Option<&str>, web: Option<&str>, android: Option<&str>) -> Vec<String> {
    let mut sonuc = Vec::new();
    for id in [desktop, web, android].into_iter().flatten() {
        if !id.is_empty() && !sonuc.iter().any(|mevcut| mevcut == id) {
            sonuc.push(id.to_owned());
        }
    }
    sonuc
}
fn cihaz() -> Result<CihazKaydi> {
    let v = afudesk::veri().ok_or_else(|| anyhow!("Cihaz kaydedilemedi, yeniden dene."))?;
    Ok(CihazKaydi {
        v: 1,
        sub: String::new(),
        host: kimlik::yukle_veya_uret(&v.join(kimlik::HOST_DOSYASI))?
            .kimlik()
            .to_string(),
        izleyici: kimlik::yukle_veya_uret(&v.join(kimlik::IZLEYICI_DOSYASI))?
            .kimlik()
            .to_string(),
        ad: afudesk::cihaz_adi(),
        platform: std::env::consts::OS.into(),
        adresler: vec![],
        relaylar: vec![],
        son_gorulme: afudesk_core::kod::simdi(),
        erisim: cfg!(target_os = "android"),
    })
}
fn hesap() -> Result<Arc<Erisim>> {
    HESAP
        .lock()
        .unwrap()
        .clone()
        .ok_or_else(|| anyhow!("Hesabın kapalı, yeniden giriş yap."))
}

// Caller holds ISLEM. Actions also refresh on demand after sleep/resume, rather
// than waiting for the Flutter heartbeat to notice an expired token.
async fn taze_hesap(nesil: u64) -> Result<Arc<Erisim>> {
    let g = hesap()?;
    if yenileme_gerekli(g.hesap.gecerlilik_sonu(), afudesk_core::kod::simdi()) {
        let kalici = KALICI.lock().unwrap().clone();
        // Android renews silently from Kotlin ("androidYenile"); Dart reruns the
        // call after that. There is no desktop secret to refresh with here.
        if let Some(k) = kalici {
            if sessiz_android_mi(&k) {
                // Token henuz gecerliyse (yenileme penceresinde) mevcut erisim
                // kullanilir; Dart heartbeat'i sessiz yenilemeyi ayrica yapar.
                if g.hesap.gecerlilik_sonu() > afudesk_core::kod::simdi() {
                    return Ok(g);
                }
                return Err(anyhow!("android_sessiz"));
            }
            kalici_yenile(k, nesil).await?;
        }
    }
    motor_gecerli(nesil)?;
    hesap()
}

/// Bellekteki (donen refresh_token'li) oturum, ayni hesap/istemci icin
/// diskten okunanin yerine gecer; karsilastirma birlestirilmis listelerle yapilir.
fn oturum_sec(onceki: Option<KaliciOturum>, k: KaliciOturum) -> KaliciOturum {
    onceki
        .filter(|onceki| {
            onceki.client_id == k.client_id
                && onceki.sub == k.sub
                && onceki.nonce == k.nonce
                && onceki.istemciler == k.istemciler
        })
        .unwrap_or(k)
}

fn sessiz_android_mi(k: &KaliciOturum) -> bool {
    k.refresh_token == "android"
}

fn yenileme_penceresi(son: i64, simdi: i64, pencere: i64) -> bool {
    son <= simdi.saturating_add(pencere)
}

fn yenileme_gerekli(son: i64, simdi: i64) -> bool {
    yenileme_penceresi(son, simdi, 300)
}
fn cihaz_durumu_guncelle(
    k: &mut CihazKaydi,
    host_adresleri: Option<(Vec<String>, Vec<String>)>,
    masaustu: bool,
    simdi: i64,
) {
    match host_adresleri {
        Some((adresler, relaylar)) if !adresler.is_empty() || !relaylar.is_empty() => {
            k.adresler = adresler;
            k.relaylar = relaylar;
            k.erisim = true;
        }
        _ if masaustu => {
            k.adresler.clear();
            k.relaylar.clear();
            k.erisim = false;
        }
        _ => {}
    }
    k.son_gorulme = simdi;
}

fn nabiz_yazilmali_mi(masaustu: bool, erisim: bool, son_yayin: Option<bool>) -> bool {
    !masaustu || erisim || son_yayin != Some(false)
}

fn adresleri_yenile(k: &mut CihazKaydi) {
    cihaz_durumu_guncelle(
        k,
        afudesk::host_adresleri(),
        cfg!(not(target_os = "android")),
        afudesk_core::kod::simdi(),
    );
}

// Emit only fixed stage/rule names; never copy arbitrary error-chain text.
fn guvenli_islem_hatasi(e: anyhow::Error) -> anyhow::Error {
    if e.chain().any(|cause| cause.to_string() == "android_sessiz") {
        return anyhow!("android_sessiz");
    }
    let iptal = e.chain().any(|cause| {
        matches!(
            cause.downcast_ref::<afudesk_core::google_oauth::YenilemeHatasi>(),
            Some(afudesk_core::google_oauth::YenilemeHatasi::Iptal)
        )
    });
    let code = if iptal {
        "G6"
    } else {
        ["G2", "G3", "G4", "G5"]
            .into_iter()
            .find(|code| e.chain().any(|cause| cause.to_string() == *code))
            .unwrap_or("G9")
    };
    if code == "G6" {
        anyhow!("Google ile yeniden giriş yap (G6).")
    } else if code == "G2" {
        anyhow!("Google girişi bu sürümde yapılandırılmamış (G2).")
    } else if code == "G4" {
        let neden = e
            .chain()
            .find_map(|cause| cause.downcast_ref::<afudesk_core::google::DogrulamaHatasi>())
            .map_or("diger", |hata| hata.nedeni());
        anyhow!("Google işlemi tamamlanamadı (G4:{neden}), yeniden giriş yap.")
    } else {
        anyhow!("Google işlemi tamamlanamadı ({code}), yeniden giriş yap.")
    }
}

/// Only the native nonce and encrypted-storage DTO cross this boundary.
/// The DTO is passed directly to native DPAPI, never UI or diagnostics.
/// Failures contain only stage codes; underlying text is never returned.
pub async fn google_islem(islem: String, veri: String) -> Result<String> {
    panik_tanisini_kur();
    islem_yap(&islem, &veri)
        .await
        .map(|v| v.to_string())
        .map_err(guvenli_islem_hatasi)
}

/// A new Flutter engine (Android relaunch) starts in the same process: drop the
/// account, pending sign-in and watcher left behind by the previous engine.
pub(super) fn onceki_motor_durumunu_temizle() {
    MOTOR_NESLI.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
    bekleyen_temizle();
    let g = HESAP.lock().unwrap_or_else(|e| e.into_inner()).take();
    KALICI.lock().unwrap_or_else(|e| e.into_inner()).take();
    BEKLEYEN_KAYIT.lock().unwrap_or_else(|e| e.into_inner()).take();
    son_yayin_erisim_temizle();
    if let Some(g) = g {
        google_baglanti::kapat(&g.cihaz.host);
    }
    afudesk::izleyici_kapat();
}

async fn islem_yap(islem: &str, veri: &str) -> Result<Value> {
    let mut islem_kilidi = Some(ISLEM.lock().await);
    let nesil = MOTOR_NESLI.load(std::sync::atomic::Ordering::SeqCst);
    match islem {
        "geriYukle" => {
            ensure!(HESAP.lock().unwrap().is_none(), "already signed in");
            ensure!(veri.len() <= 65536, "G9");
            let mut k = KaliciOturum::oku(veri)?;
            k.istemciler = istemcileri_birlestir(&k.istemciler, ANDROID_DERLENEN);
            if k.refresh_token == "android" {
                *KALICI.lock().unwrap() = Some(k);
                return Err(anyhow!("android_sessiz"));
            }
            let onceki = KALICI.lock().unwrap().clone();
            kalici_yenile(oturum_sec(onceki, k), nesil).await
        }
        "kayitOnay" => {
            let no = veri.parse::<u64>()?;
            let mut bekleyen = BEKLEYEN_KAYIT.lock().unwrap();
            if *bekleyen == Some(no) {
                *bekleyen = None;
            }
            Ok(json!({}))
        }
        "duraklat" | "devral" => {
            // A renewal in flight must not complete after the pause and
            // re-open access.
            bekleyen_temizle();
            son_yayin_erisim_temizle();
            let g = HESAP.lock().unwrap().take();
            if let Some(g) = &g {
                google_baglanti::kapat(&g.cihaz.host);
            }
            if islem == "duraklat" {
                afudesk::host_kes();
                afudesk::izleyici_kapat();
            }
            if let Some(g) = g {
                let mut kayit = g.cihaz.clone();
                kayit.adresler.clear();
                kayit.relaylar.clear();
                kayit.erisim = false;
                // Local access is already revoked; an offline directory cannot
                // block stop/exit. Its last-seen record expires normally.
                let _ = tokio::time::timeout(
                    std::time::Duration::from_secs(2),
                    g.dizin.yenile(&kayit),
                )
                .await;
            }
            Ok(json!({}))
        }
        "baslat" => {
            ensure!(HESAP.lock().unwrap().is_none(), "already signed in");
            ensure!(!bekleyen_var_mi(), "sign-in pending");
            // Dart defines are not Rust compiler environment variables. Accept
            // the desktop ID explicitly from the trusted Flutter application.
            let ayarlar: Value = if veri.is_empty() {
                json!({})
            } else {
                serde_json::from_str(veri)?
            };
            let desktop = ayarlar["desktopClientId"]
                .as_str()
                .filter(|id| !id.is_empty())
                .or(option_env!("AFUDESK_GOOGLE_DESKTOP_CLIENT_ID"));
            // Same trusted BuildConfig value used by Credential Manager. This
            // also works when Gradle is invoked with -P instead of an env var.
            let web = web_istemci(&ayarlar, option_env!("AFUDESK_GOOGLE_WEB_CLIENT_ID"));
            // The desktop host must also accept ID tokens minted for this same
            // project's Android client; no other audience is added.
            let android =
                android_istemci(&ayarlar, ANDROID_DERLENEN);
            let kabul_edilen = istemciler(desktop, web, android);
            let secret = if cfg!(target_os = "android") {
                None
            } else {
                Some(masaustu_sir(DESKTOP_SECRET)?)
            };
            let k = cihaz()?;
            if cfg!(target_os = "android") {
                let id = android.or(web).ok_or_else(|| anyhow!("G2"))?;
                let g = Giris::yeni(id, 1, &k.host, &k.izleyici).context("G2")?;
                let nonce = g.nonce().to_owned();
                *BEKLEYEN.lock().unwrap() = Some((Bekleyen::Android(g), kabul_edilen));
                Ok(json!({"nonce":nonce}))
            } else {
                let id = desktop.ok_or_else(|| anyhow!("G2"))?;
                let g = MasaustuGiris::baslat(id, &k.host, &k.izleyici).await?;
                let url = g.url().to_owned();
                motor_gecerli(nesil)?;
                *BEKLEYEN.lock().unwrap() = Some((
                    Bekleyen::Masaustu(g, secret.ok_or_else(|| anyhow!("G2"))?.to_owned()),
                    kabul_edilen,
                ));
                Ok(json!({"url":url}))
            }
        }
        "androidYenile" => {
            ensure!(!bekleyen_var_mi(), "sign-in pending");
            ensure!(HESAP.lock().unwrap().is_some(), "signed out");
            let k = KALICI
                .lock()
                .unwrap()
                .clone()
                .filter(|k| k.refresh_token == "android")
                .ok_or_else(|| anyhow!(afudesk_core::google_oauth::YenilemeHatasi::Iptal))?;
            let kayit = cihaz()?;
            let g = Giris::yeni(&k.client_id, 1, &kayit.host, &kayit.izleyici).context("G2")?;
            let nonce = g.nonce().to_owned();
            *BEKLEYEN.lock().unwrap() = Some((Bekleyen::Android(g), k.istemciler));
            Ok(json!({"nonce":nonce}))
        }
        "iptal" => {
            bekleyen_temizle();
            Ok(json!({}))
        }
        "tamamla" => {
            let (pending, kabul_edilen) = BEKLEYEN
                .lock()
                .unwrap()
                .take()
                .ok_or_else(|| anyhow!("no transaction"))?;
            let kalici;
            let mut yenilenme_kimligi: Option<(String, String)> = None;
            let mut _masaustu_koruma = None;
            let (id, access) = match pending {
                Bekleyen::Masaustu(g, secret) => {
                    let id = MASAUSTU_SIRA.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
                    let (iptal_tx, iptal_rx) = tokio::sync::oneshot::channel();
                    let iptal_edildi = Arc::new(std::sync::atomic::AtomicBool::new(false));
                    {
                        let mut aktif = AKTIF_MASAUSTU.lock().unwrap_or_else(|e| e.into_inner());
                        // Motor temizliği BEKLEYEN alındıktan sonra, bu kayıt yayımlanmadan
                        // önce çalıştıysa iki kaydı da boş görmüştür: eski nesil kayıt açmadan
                        // hemen kapanır (g düşer, dinleme soketi kapanır). Sonraki temizlik
                        // ise kilit sırası gereği yayımlanan kaydı bulup iptal eder.
                        motor_gecerli(nesil)?;
                        if let Some(mut onceki) = aktif.take() {
                            onceki
                                .iptal_edildi
                                .store(true, std::sync::atomic::Ordering::SeqCst);
                            if let Some(tx) = onceki.iptal_tx.take() {
                                let _ = tx.send(());
                            }
                        }
                        *aktif = Some(AktifMasaustu {
                            id,
                            iptal_tx: Some(iptal_tx),
                            iptal_edildi: iptal_edildi.clone(),
                        });
                    }
                    _masaustu_koruma = Some(MasaustuBeklemeKoruma { id });
                    // Release ISLEM before waiting up to 300s on the loopback socket so
                    // iptal/duraklat/cikis and other Google operations do not block.
                    drop(islem_kilidi.take());
                    let token = iptalle_bekle(
                        async {
                            let kod = g.kod_bekle().await?;
                            Ok(kod.oturum(Some(&secret)).await?)
                        },
                        iptal_rx,
                        &iptal_edildi,
                    )
                    .await?;
                    islem_kilidi = Some(ISLEM.lock().await);
                    motor_gecerli(nesil)?;
                    ensure!(
                        !iptal_edildi.load(std::sync::atomic::Ordering::SeqCst),
                        "G9"
                    );
                    ensure!(HESAP.lock().unwrap().is_none(), "already signed in");
                    if let Some(refresh) = token.refresh_token {
                        kalici = Some(KaliciOturum {
                            client_id: token.client_id,
                            refresh_token: refresh,
                            sub: token.hesap.sub().into(),
                            nonce: token.hesap.nonce().into(),
                            istemciler: kabul_edilen.clone(),
                        });
                    } else {
                        return Err(anyhow!("G3"));
                    }
                    (token.id_token, token.access_token)
                }
                Bekleyen::Android(g) => {
                    let v: Value = serde_json::from_str(veri)?;
                    let id = v["idToken"].as_str().ok_or_else(|| anyhow!("id"))?;
                    let access = v["accessToken"]
                        .as_str()
                        .ok_or_else(|| anyhow!("access"))?
                        .to_owned();
                    if v["yenilenmis"].as_bool() == Some(true) {
                        let kayitli = KALICI
                            .lock()
                            .unwrap()
                            .clone()
                            .filter(|k| k.refresh_token == "android")
                            .ok_or_else(|| {
                                anyhow!(afudesk_core::google_oauth::YenilemeHatasi::Iptal)
                            })?;
                        yenilenme_kimligi = Some((kayitli.sub.clone(), kayitli.nonce.clone()));
                        kalici = Some(KaliciOturum {
                            client_id: kabul_edilen
                                .first()
                                .cloned()
                                .unwrap_or_else(|| "android".into()),
                            refresh_token: "android".into(),
                            sub: kayitli.sub,
                            nonce: kayitli.nonce,
                            istemciler: kabul_edilen.clone(),
                        });
                    } else {
                        let d = afudesk_core::google::Dogrulayici::google_dan(kabul_edilen.clone())
                            .await
                            .context("G5")?;
                        let identity = d.dogrula(id, afudesk_core::kod::simdi()).context("G4")?;
                        if identity.nonce() != g.nonce() {
                            return Err(
                                anyhow!(afudesk_core::google::DogrulamaHatasi::NONCE)
                                    .context("G4"),
                            );
                        }
                        kalici = Some(KaliciOturum {
                            client_id: kabul_edilen
                                .first()
                                .cloned()
                                .unwrap_or_else(|| "android".into()),
                            refresh_token: "android".into(),
                            sub: identity.sub().into(),
                            nonce: identity.nonce().into(),
                            istemciler: kabul_edilen.clone(),
                        });
                    }
                    (id.to_owned(), access)
                }
            };
            let _islem_tut = islem_kilidi;
            let mut k = cihaz()?;
            adresleri_yenile(&mut k);
            let yenilendi = yenilenme_kimligi.is_some();
            let g = if let Some((sub, nonce)) = yenilenme_kimligi {
                Erisim::yenilenmis(id, access, kabul_edilen, k, &sub, &nonce)
                    .await
                    .context("G4")?
            } else {
                Erisim::yeni(id, access, kabul_edilen, k)
                    .await
                    .context("G4")?
            };
            motor_gecerli(nesil)?;
            g.dizin.hesabi_dogrula().await.context("G3")?;
            motor_gecerli(nesil)?;
            if yenilendi {
                g.dizin.yenile(&g.cihaz).await.context("G3")?;
            } else {
                g.dizin.kaydet(&g.cihaz).await.context("G3")?;
            }
            motor_gecerli(nesil)?;
            son_yayin_erisim_yaz(g.cihaz.erisim);
            google_baglanti::etkinlestir(g.clone());
            *HESAP.lock().unwrap() = Some(g);
            *BEKLEYEN_KAYIT.lock().unwrap() = None;
            *KALICI.lock().unwrap() = kalici;
            Ok(oturum_sonucu())
        }
        "liste" => {
            let g = taze_hesap(nesil).await?;
            ensure!(
                g.hesap.gecerlilik_sonu() > afudesk_core::kod::simdi(),
                "expired"
            );
            let list = g.dizin.liste().await?;
            let cihazlar = json!(list.into_iter().filter(|k| k.host != g.cihaz.host)
                .map(|k| json!({"id":k.host,"ad":k.ad,"cevrimici":k.erisim && k.guncel(g.hesap.sub(),afudesk_core::kod::simdi())})).collect::<Vec<_>>());
            if BEKLEYEN_KAYIT.lock().unwrap().is_some() {
                let mut sonuc = oturum_sonucu();
                sonuc["cihazlar"] = cihazlar;
                return Ok(sonuc);
            }
            Ok(cihazlar)
        }
        "yenile" => {
            let g = hesap()?;
            let pencere = if veri == "kanit" { 900 } else { 300 };
            if yenileme_penceresi(g.hesap.gecerlilik_sonu(), afudesk_core::kod::simdi(), pencere) {
                let kalici = KALICI.lock().unwrap().clone();
                if let Some(k) = kalici {
                    if k.refresh_token == "android" {
                        return Err(anyhow!("android_sessiz"));
                    }
                    return kalici_yenile(k, nesil).await;
                }
            }
            ensure!(
                g.hesap.gecerlilik_sonu() > afudesk_core::kod::simdi(),
                "expired"
            );
            let mut k = g.cihaz.clone();
            adresleri_yenile(&mut k);
            let masaustu = cfg!(not(target_os = "android"));
            let son_yayin = son_yayin_erisim_oku();
            if nabiz_yazilmali_mi(masaustu, k.erisim, son_yayin) {
                g.dizin.yenile(&k).await?;
                motor_gecerli(nesil)?;
                son_yayin_erisim_yaz(k.erisim);
            }
            if BEKLEYEN_KAYIT.lock().unwrap().is_some() {
                return Ok(oturum_sonucu());
            }
            Ok(json!({}))
        }
        "cikar" => {
            let g = taze_hesap(nesil).await?;
            let list = g.dizin.liste().await?;
            let k = list
                .iter()
                .find(|k| k.host == veri)
                .ok_or_else(|| anyhow!("device"))?;
            g.dizin.kaldir(&k.izleyici).await?;
            Ok(json!({}))
        }
        "cikis" | "erisimKapat" => {
            son_yayin_erisim_temizle();
            BEKLEYEN_KAYIT.lock().unwrap().take();
            KALICI.lock().unwrap().take();
            bekleyen_temizle();
            let g = HESAP.lock().unwrap().take();
            afudesk::host_kes();
            afudesk::izleyici_kapat();
            if let Some(g) = g {
                // Revoke locally even if Drive is unreachable.
                google_baglanti::kapat(&g.cihaz.host);
                g.dizin.kaldir(&g.cihaz.izleyici).await?;
            }
            Ok(json!({}))
        }
        _ => Err(anyhow!("operation")),
    }
}

pub(super) async fn etkin_hesap() -> Result<Arc<Erisim>> {
    let _islem = ISLEM.lock().await;
    let nesil = MOTOR_NESLI.load(std::sync::atomic::Ordering::SeqCst);
    taze_hesap(nesil).await
}

#[cfg(test)]
mod tests {
    use super::*;
    use afudesk_core::google::Dogrulayici;

    static TEST_SERI: tokio::sync::Mutex<()> = tokio::sync::Mutex::const_new(());

    fn sahte_bekleyen() {
        let g = Giris::yeni("id.apps.googleusercontent.com", 1, "h", "v").unwrap();
        *BEKLEYEN.lock().unwrap() = Some((Bekleyen::Android(g), vec![]));
    }

    #[tokio::test]
    async fn duraklat_bekleyen_girisi_temizler() {
        let _seri = TEST_SERI.lock().await;
        let _iz_seri = afudesk::IZLEYICI_TEST_KILIT.lock().await;
        sahte_bekleyen();
        islem_yap("duraklat", "").await.unwrap();
        assert!(BEKLEYEN.lock().unwrap().is_none());
    }

    #[tokio::test]
    async fn onceki_motor_durumu_iki_kez_temizlenebilir() {
        let _seri = TEST_SERI.lock().await;
        let _iz_seri = afudesk::IZLEYICI_TEST_KILIT.lock().await;
        sahte_bekleyen();
        onceki_motor_durumunu_temizle();
        assert!(BEKLEYEN.lock().unwrap().is_none());
        assert!(HESAP.lock().unwrap().is_none());
        onceki_motor_durumunu_temizle();
        assert!(HESAP.lock().unwrap().is_none());
    }

    #[test]
    fn bozuk_kasa_google_iptali_sayilmaz() {
        let hata = KaliciOturum::oku("{}").err().unwrap();
        assert!(!guvenli_islem_hatasi(hata).to_string().contains("(G6)"));
    }

    #[test]
    fn uyari_yalniz_google_invalid_grant_icin_gosterilir() {
        use afudesk_core::google_oauth::YenilemeHatasi;
        assert!(guvenli_islem_hatasi(anyhow!(YenilemeHatasi::Iptal))
            .to_string()
            .contains("(G6)"));
        for hata in [
            anyhow!(YenilemeHatasi::Ag),
            anyhow!("G6"),
            anyhow!("G2"),
            anyhow!("G4"),
        ] {
            assert!(!guvenli_islem_hatasi(hata).to_string().contains("(G6)"));
        }
    }

    #[test]
    fn token_bes_dakika_once_ve_suresi_dolunca_yenilenir() {
        assert!(!yenileme_gerekli(1301, 1000));
        assert!(yenileme_gerekli(1300, 1000));
        assert!(yenileme_gerekli(1000, 1000));
        assert!(yenileme_gerekli(999, 1000));
    }

    #[test]
    fn panik_tanisi_token_ve_sir_yazmaz() {
        assert_eq!(
            guvenli_panik_mesaji("Expect rustls-platform-verifier to be initialized; secret-token"),
            "rustls-platform-verifier: Android JNI context is not initialized"
        );
        assert_eq!(
            guvenli_panik_mesaji("CryptoProvider: secret-token"),
            "rustls: CryptoProvider is not configured"
        );
        assert_eq!(
            guvenli_panik_mesaji("secret-token"),
            "Rust panic (payload omitted)"
        );
    }

    #[test]
    fn g4_yalniz_sabit_kural_adini_aktarir() {
        let fixture: Value =
            serde_json::from_str(include_str!("../../../../rust/tests/fixtures/google.json"))
                .unwrap();
        let d = Dogrulayici::yeni(
            vec!["test.apps.googleusercontent.com".into()],
            &fixture["jwks"].to_string(),
        )
        .unwrap();
        for (name, reason) in [("wrong_aud", "aud"), ("bad_signature", "imza")] {
            let hata = d
                .dogrula(fixture[name].as_str().unwrap(), 1_700_000_100)
                .unwrap_err();
            assert_eq!(
                guvenli_islem_hatasi(anyhow!(hata).context("G4")).to_string(),
                format!("Google işlemi tamamlanamadı (G4:{reason}), yeniden giriş yap.")
            );
        }
        let hata = anyhow!(afudesk_core::google::DogrulamaHatasi::NONCE)
            .context("token=secret sub=private user@example.com")
            .context("G4");
        assert_eq!(
            guvenli_islem_hatasi(hata).to_string(),
            "Google işlemi tamamlanamadı (G4:nonce), yeniden giriş yap."
        );
        let hata = anyhow!("token=secret").context("G4");
        assert_eq!(
            guvenli_islem_hatasi(hata).to_string(),
            "Google işlemi tamamlanamadı (G4:diger), yeniden giriş yap."
        );
        let hata = anyhow!(afudesk_core::google::DogrulamaHatasi::NONCE).context("G3");
        assert_eq!(
            guvenli_islem_hatasi(hata).to_string(),
            "Google işlemi tamamlanamadı (G3), yeniden giriş yap."
        );
    }

    #[test]
    fn masaustu_sir_zorunludur_ve_hataya_yansitilmaz() {
        for eksik in [None, Some(""), Some(" \r\n\t")] {
            assert_eq!(masaustu_sir(eksik).unwrap_err().to_string(), "G2");
        }
        assert_eq!(
            masaustu_sir(Some("test-desktop-credential")).unwrap(),
            "test-desktop-credential"
        );
    }

    #[cfg(not(target_os = "android"))]
    #[tokio::test]
    async fn masaustu_sir_yoksa_tarayicidan_once_g2_doner() {
        let _seri = TEST_SERI.lock().await;
        if option_env!("AFUDESK_GOOGLE_DESKTOP_CLIENT_SECRET").is_some_and(|s| !s.trim().is_empty())
        {
            return;
        }
        let hata = google_islem(
            "baslat".into(),
            json!({"desktopClientId":"desktop.apps.googleusercontent.com"}).to_string(),
        )
        .await
        .unwrap_err();
        assert_eq!(
            hata.to_string(),
            "Google girişi bu sürümde yapılandırılmamış (G2)."
        );
    }

    #[test]
    fn android_buildconfig_derleme_ortami_olmadan_audience_saglar() {
        let ayarlar = json!({"webClientId":"test.apps.googleusercontent.com"});
        let ids = istemciler(None, web_istemci(&ayarlar, None), None);
        let fixture: Value =
            serde_json::from_str(include_str!("../../../../rust/tests/fixtures/google.json"))
                .unwrap();
        let d = Dogrulayici::yeni(ids, &fixture["jwks"].to_string()).unwrap();
        assert!(d
            .dogrula(fixture["token"].as_str().unwrap(), 1_700_000_100)
            .is_ok());
        assert!(d
            .dogrula(fixture["wrong_aud"].as_str().unwrap(), 1_700_000_100)
            .is_err());
        assert_eq!(
            web_istemci(&ayarlar, Some("old.apps.googleusercontent.com")),
            Some("test.apps.googleusercontent.com")
        );
        assert_eq!(
            web_istemci(
                &json!({"webClientId":""}),
                Some("env.apps.googleusercontent.com")
            ),
            Some("env.apps.googleusercontent.com")
        );
    }

    #[tokio::test]
    async fn bilinmeyen_hata_yalniz_guvenli_kod_dondurur() {
        let _seri = TEST_SERI.lock().await;
        let e = google_islem("secret-operation".into(), "secret-token".into())
            .await
            .unwrap_err()
            .to_string();
        assert!(e.contains("(G9)"));
        assert!(!e.contains("secret"));
    }

    #[test]
    fn web_ve_desktop_audience_kabul_edilir_yabanci_reddedilir() {
        let fixture: Value =
            serde_json::from_str(include_str!("../../../../rust/tests/fixtures/google.json"))
                .unwrap();
        // The signed fixture is used in each role independently: either web or
        // desktop tokens must verify while both IDs are configured on the peer.
        for ids in [
            istemciler(
                Some("desktop.apps.googleusercontent.com"),
                Some("test.apps.googleusercontent.com"),
                None,
            ),
            istemciler(
                Some("test.apps.googleusercontent.com"),
                Some("web.apps.googleusercontent.com"),
                None,
            ),
        ] {
            assert_eq!(ids.len(), 2);
            let d = Dogrulayici::yeni(ids, &fixture["jwks"].to_string()).unwrap();
            assert!(d
                .dogrula(fixture["token"].as_str().unwrap(), 1_700_000_100)
                .is_ok());
            for name in ["wrong_aud", "bad_signature", "expired", "wrong_iss"] {
                assert!(
                    d.dogrula(fixture[name].as_str().unwrap(), 1_700_000_100)
                        .is_err(),
                    "{name}"
                );
            }
        }
    }

    #[test]
    fn android_istemci_kimligi_ayari_varken_audience_olarak_kabul_edilir() {
        let ayarlar = json!({
            "desktopClientId": "desktop.apps.googleusercontent.com",
            "webClientId": "web.apps.googleusercontent.com",
            "androidClientId": "test.apps.googleusercontent.com",
        });
        let fixture: Value =
            serde_json::from_str(include_str!("../../../../rust/tests/fixtures/google.json"))
                .unwrap();

        let ids_android = istemciler(
            ayarlar["desktopClientId"].as_str(),
            web_istemci(&ayarlar, None),
            android_istemci(&ayarlar, None),
        );
        assert_eq!(ids_android.len(), 3);
        assert!(ids_android
            .iter()
            .any(|id| id == ayarlar["androidClientId"].as_str().unwrap()));
        let d_android = Dogrulayici::yeni(ids_android, &fixture["jwks"].to_string()).unwrap();
        assert!(d_android
            .dogrula(fixture["token"].as_str().unwrap(), 1_700_000_100)
            .is_ok());
        assert!(d_android
            .dogrula(fixture["wrong_aud"].as_str().unwrap(), 1_700_000_100)
            .is_err());

        let ids_masaustu = istemciler(
            ayarlar["desktopClientId"].as_str(),
            web_istemci(&ayarlar, None),
            None,
        );
        assert_eq!(ids_masaustu.len(), 2);
        assert!(!ids_masaustu
            .iter()
            .any(|id| id == ayarlar["androidClientId"].as_str().unwrap()));
        let d_masaustu = Dogrulayici::yeni(ids_masaustu, &fixture["jwks"].to_string()).unwrap();
        assert!(d_masaustu
            .dogrula(fixture["token"].as_str().unwrap(), 1_700_000_100)
            .is_err());
    }

    #[test]
    fn eski_kalici_oturuma_android_istemcisi_tekrarsiz_eklenir() {
        let eski = vec![
            "desktop.apps.googleusercontent.com".to_owned(),
            "web.apps.googleusercontent.com".to_owned(),
        ];
        let yeni = istemcileri_birlestir(&eski, Some(ANDROID_VARSAYILAN));
        assert_eq!(yeni.len(), 3);
        assert_eq!(yeni[2], ANDROID_VARSAYILAN);
        assert_eq!(istemcileri_birlestir(&yeni, Some(ANDROID_VARSAYILAN)), yeni);
        assert_eq!(istemcileri_birlestir(&eski, Some("")), eski);
        // Derleme zamani varsayilan bos olamaz; Windows host Android audience kabul eder.
        assert!(ANDROID_DERLENEN.is_some_and(|id| id.ends_with(".apps.googleusercontent.com")));
    }

    #[test]
    fn android_istemci_ayari_ve_tekrarsiz_istemci_listesi() {
        let ayarlar = json!({"androidClientId": "android.apps.googleusercontent.com"});
        assert_eq!(
            android_istemci(&ayarlar, Some("env.apps.googleusercontent.com")),
            Some("android.apps.googleusercontent.com")
        );
        assert_eq!(
            android_istemci(
                &json!({"androidClientId": ""}),
                Some("env.apps.googleusercontent.com")
            ),
            Some("env.apps.googleusercontent.com")
        );
        assert_eq!(android_istemci(&json!({}), None), None);

        let ids = istemciler(
            Some("desktop.apps.googleusercontent.com"),
            Some("web.apps.googleusercontent.com"),
            Some("web.apps.googleusercontent.com"),
        );
        assert_eq!(
            ids,
            vec![
                "desktop.apps.googleusercontent.com".to_owned(),
                "web.apps.googleusercontent.com".to_owned(),
            ]
        );
    }

    #[test]
    fn kalici_oturum_uc_istemci_ve_android_sessiz_korunur() {
        let uc = KaliciOturum {
            client_id: "android.apps.googleusercontent.com".into(),
            refresh_token: "android".into(),
            sub: "sub-1".into(),
            nonce: "nonce-1".into(),
            istemciler: vec![
                "desktop.apps.googleusercontent.com".into(),
                "web.apps.googleusercontent.com".into(),
                "android.apps.googleusercontent.com".into(),
            ],
        };
        let okunan = KaliciOturum::oku(&uc.yaz()).unwrap();
        assert_eq!(okunan.istemciler.len(), 3);
        assert_eq!(okunan.refresh_token, "android");

        let bes = json!({
            "client_id": "android.apps.googleusercontent.com",
            "refresh_token": "android",
            "sub": "sub-1",
            "nonce": "nonce-1",
            "istemciler": [
                "desktop.apps.googleusercontent.com",
                "web.apps.googleusercontent.com",
                "android.apps.googleusercontent.com",
                "extra.apps.googleusercontent.com",
                "extra2.apps.googleusercontent.com"
            ]
        })
        .to_string();
        assert_eq!(KaliciOturum::oku(&bes).err().unwrap().to_string(), "G9");
        let dort = KaliciOturum {
            istemciler: vec![
                "desktop.apps.googleusercontent.com".into(),
                "web.apps.googleusercontent.com".into(),
                "android.apps.googleusercontent.com".into(),
                "extra.apps.googleusercontent.com".into(),
            ],
            ..uc
        };
        assert_eq!(KaliciOturum::oku(&dort.yaz()).unwrap().istemciler.len(), 4);

        assert_eq!(
            guvenli_islem_hatasi(anyhow!("android_sessiz")).to_string(),
            "android_sessiz"
        );
    }

    #[test]
    fn donen_refresh_token_birlestirilmis_istemci_listesiyle_korunur() {
        let diskte = KaliciOturum {
            client_id: "desktop.apps.googleusercontent.com".into(),
            refresh_token: "eski".into(),
            sub: "sub-1".into(),
            nonce: "nonce-1".into(),
            istemciler: vec!["desktop.apps.googleusercontent.com".into()],
        };
        let mut bellekte = diskte.clone();
        bellekte.refresh_token = "yeni-donen".into();
        bellekte.istemciler =
            istemcileri_birlestir(&bellekte.istemciler, Some("android.apps.googleusercontent.com"));
        // Eski davranis: ham liste (1) != bellek listesi (2) -> yeni token atilirdi.
        let mut k = diskte.clone();
        assert_ne!(k.istemciler, bellekte.istemciler);
        k.istemciler =
            istemcileri_birlestir(&k.istemciler, Some("android.apps.googleusercontent.com"));
        assert_eq!(oturum_sec(Some(bellekte.clone()), k.clone()).refresh_token, "yeni-donen");
        // Baska hesap bellekteki tokeni kullanamaz.
        let mut baska = k.clone();
        baska.sub = "sub-2".into();
        assert_eq!(oturum_sec(Some(bellekte), baska).refresh_token, "eski");
    }

    #[test]
    fn bos_yapilandirma_kimlik_dogrulamasini_acmaz() {
        let fixture: Value =
            serde_json::from_str(include_str!("../../../../rust/tests/fixtures/google.json"))
                .unwrap();
        let ids = istemciler(Some(""), None, None);
        assert!(ids.is_empty());
        assert!(Dogrulayici::yeni(ids, &fixture["jwks"].to_string()).is_err());
    }

    fn test_cihaz_kaydi() -> CihazKaydi {
        CihazKaydi {
            v: 1,
            sub: "sub-1".into(),
            host: "host-1".into(),
            izleyici: "viewer-1".into(),
            ad: "PC".into(),
            platform: "windows".into(),
            adresler: vec!["1.2.3.4:1234".into()],
            relaylar: vec!["https://relay.example/".into()],
            son_gorulme: 100,
            erisim: true,
        }
    }

    #[test]
    fn bulgu_7_masaustunde_host_durunca_erisim_kapanir_ve_adresler_temizlenir() {
        let mut k = test_cihaz_kaydi();
        cihaz_durumu_guncelle(&mut k, None, true, 200);
        assert!(!k.erisim);
        assert!(k.adresler.is_empty());
        assert!(k.relaylar.is_empty());
        assert_eq!(k.son_gorulme, 200);

        cihaz_durumu_guncelle(
            &mut k,
            Some((vec!["5.6.7.8:9999".into()], vec!["https://r/".into()])),
            true,
            300,
        );
        assert!(k.erisim);
        assert_eq!(k.adresler, vec!["5.6.7.8:9999"]);
        assert_eq!(k.relaylar, vec!["https://r/"]);
        assert_eq!(k.son_gorulme, 300);

        let mut android = test_cihaz_kaydi();
        android.adresler.clear();
        android.relaylar.clear();
        cihaz_durumu_guncelle(&mut android, None, false, 400);
        assert!(android.erisim);
        assert_eq!(android.son_gorulme, 400);
    }

    #[test]
    fn bulgu_7_kapali_hostta_nabiz_yalniz_durum_degisince_yazilir() {
        assert!(nabiz_yazilmali_mi(true, false, None));
        assert!(nabiz_yazilmali_mi(true, false, Some(true)));
        assert!(!nabiz_yazilmali_mi(true, false, Some(false)));
        assert!(nabiz_yazilmali_mi(true, true, Some(false)));
        assert!(nabiz_yazilmali_mi(true, true, Some(true)));
        assert!(nabiz_yazilmali_mi(false, true, Some(true)));
        assert!(nabiz_yazilmali_mi(false, false, Some(false)));
    }

    #[tokio::test]
    async fn bulgu_6_kayit_onay_yalniz_eslesen_sira_numarasini_temizler() {
        let _seri = TEST_SERI.lock().await;
        *BEKLEYEN_KAYIT.lock().unwrap() = Some(4);
        islem_yap("kayitOnay", "3").await.unwrap();
        assert_eq!(*BEKLEYEN_KAYIT.lock().unwrap(), Some(4));
        islem_yap("kayitOnay", "4").await.unwrap();
        assert_eq!(*BEKLEYEN_KAYIT.lock().unwrap(), None);
    }

    #[tokio::test]
    async fn bulgu_2_devral_bekleyen_girisi_temizler() {
        let _seri = TEST_SERI.lock().await;
        sahte_bekleyen();
        islem_yap("devral", "").await.unwrap();
        assert!(BEKLEYEN.lock().unwrap().is_none());
    }

    #[tokio::test]
    async fn bulgu_3_motor_temizligi_tokio_icinde_panik_atmaz_ve_eski_nesli_gecersiz_kilar() {
        let _seri = TEST_SERI.lock().await;
        let _iz_seri = afudesk::IZLEYICI_TEST_KILIT.lock().await;
        let nesil = MOTOR_NESLI.load(std::sync::atomic::Ordering::SeqCst);
        onceki_motor_durumunu_temizle();
        assert!(motor_gecerli(nesil).is_err());
        let yeni = MOTOR_NESLI.load(std::sync::atomic::Ordering::SeqCst);
        assert!(motor_gecerli(yeni).is_ok());
    }

    #[test]
    fn tur9_bulgu2_bos_adres_ve_relay_masaustunde_erisim_kapali_yazar() {
        let mut k = test_cihaz_kaydi();
        cihaz_durumu_guncelle(&mut k, Some((vec![], vec![])), true, 200);
        assert!(!k.erisim);
        assert!(k.adresler.is_empty());
        assert!(k.relaylar.is_empty());
        assert_eq!(k.son_gorulme, 200);

        cihaz_durumu_guncelle(
            &mut k,
            Some((vec!["1.2.3.4:5".into()], vec![])),
            true,
            250,
        );
        assert!(k.erisim);
        assert_eq!(k.adresler, vec!["1.2.3.4:5"]);
        assert!(k.relaylar.is_empty());

        cihaz_durumu_guncelle(
            &mut k,
            Some((vec![], vec!["https://relay.example/".into()])),
            true,
            300,
        );
        assert!(k.erisim);
        assert!(k.adresler.is_empty());
        assert_eq!(k.relaylar, vec!["https://relay.example/"]);

        let mut android = test_cihaz_kaydi();
        android.adresler.clear();
        android.relaylar.clear();
        cihaz_durumu_guncelle(&mut android, Some((vec![], vec![])), false, 400);
        assert!(android.erisim);
    }
    #[cfg(not(target_os = "android"))]
    async fn sahte_masaustu_bekleyen() -> u16 {
        let g = MasaustuGiris::baslat("id.apps.googleusercontent.com", "h", "v")
            .await
            .unwrap();
        let url = g.url().to_owned();
        let port_str: String = url
            .split("127.0.0.1%3A")
            .nth(1)
            .unwrap()
            .chars()
            .take_while(|c| c.is_ascii_digit())
            .collect();
        let port: u16 = port_str.parse().unwrap();
        *BEKLEYEN.lock().unwrap() = Some((Bekleyen::Masaustu(g, "secret".into()), vec![]));
        port
    }

    #[cfg(not(target_os = "android"))]
    async fn aktif_masaustu_bekle() {
        tokio::time::timeout(std::time::Duration::from_secs(2), async {
            loop {
                if BEKLEYEN.lock().unwrap().is_none() && AKTIF_MASAUSTU.lock().unwrap().is_some()
                {
                    break;
                }
                tokio::time::sleep(std::time::Duration::from_millis(5)).await;
            }
        })
        .await
        .expect("tamamla dinlemeye gecmedi");
    }

    #[cfg(not(target_os = "android"))]
    #[tokio::test]
    async fn tur11_bulgu1_kod_beklerken_iptal_ve_diger_islemler_kilitlenmez() {
        let _seri = TEST_SERI.lock().await;
        bekleyen_temizle();
        let port = sahte_masaustu_bekleyen().await;
        let tamamla = tokio::spawn(async { islem_yap("tamamla", "").await });
        aktif_masaustu_bekle().await;

        let liste = tokio::time::timeout(
            std::time::Duration::from_secs(2),
            islem_yap("liste", ""),
        )
        .await
        .expect("liste ISLEM kilidinde takilmamali");
        assert!(liste.is_err());

        let baslat = tokio::time::timeout(
            std::time::Duration::from_secs(2),
            islem_yap("baslat", ""),
        )
        .await
        .expect("baslat ISLEM kilidinde takilmamali");
        assert_eq!(baslat.unwrap_err().to_string(), "sign-in pending");

        let etkin = tokio::time::timeout(std::time::Duration::from_secs(2), etkin_hesap())
            .await
            .expect("etkin_hesap ISLEM kilidinde takilmamali");
        assert!(etkin.is_err());

        tokio::time::timeout(
            std::time::Duration::from_secs(2),
            islem_yap("iptal", ""),
        )
        .await
        .expect("iptal ISLEM kilidinde takilmamali")
        .unwrap();

        let sonuc = tokio::time::timeout(std::time::Duration::from_secs(2), tamamla)
            .await
            .expect("iptal sonrasinda kod_bekle hemen donmeli")
            .unwrap();
        assert!(sonuc.is_err());
        assert!(!bekleyen_var_mi());
        assert!(std::net::TcpStream::connect(("127.0.0.1", port)).is_err());
    }

    #[cfg(not(target_os = "android"))]
    #[tokio::test]
    async fn tur11_bulgu1_duraklat_cikis_ve_motor_temizligi_kod_beklemeyi_keser() {
        let _seri = TEST_SERI.lock().await;
        let _iz_seri = afudesk::IZLEYICI_TEST_KILIT.lock().await;
        for aksiyon in ["duraklat", "cikis", "motor"] {
            bekleyen_temizle();
            let port = sahte_masaustu_bekleyen().await;
            let tamamla = tokio::spawn(async { islem_yap("tamamla", "").await });
            aktif_masaustu_bekle().await;

            if aksiyon == "motor" {
                onceki_motor_durumunu_temizle();
            } else {
                tokio::time::timeout(
                    std::time::Duration::from_secs(2),
                    islem_yap(aksiyon, ""),
                )
                .await
                .expect("temizleme islemi takilmamali")
                .unwrap();
            }

            let sonuc = tokio::time::timeout(std::time::Duration::from_secs(2), tamamla)
                .await
                .expect("temizleme sonrasinda tamamla hemen donmeli")
                .unwrap();
            assert!(sonuc.is_err(), "{aksiyon}");
            assert!(!bekleyen_var_mi(), "{aksiyon}");
            assert!(std::net::TcpStream::connect(("127.0.0.1", port)).is_err());
        }
    }

    #[tokio::test]
    async fn tur11_bulgu1_iptal_bayragi_hazir_gelecekte_bile_iptali_oncelikler() {
        let (_tx, rx) = tokio::sync::oneshot::channel::<()>();
        let bayrak = std::sync::atomic::AtomicBool::new(true);
        let sonuc = iptalle_bekle(async { Ok::<_, anyhow::Error>(42) }, rx, &bayrak).await;
        assert!(sonuc.is_err());
    }

    #[cfg(not(target_os = "android"))]
    #[tokio::test(flavor = "multi_thread", worker_threads = 2)]
    async fn tur12_bulgu3_kayit_yayimlanmadan_once_motor_temizligi_girisi_kapatir() {
        let _seri = TEST_SERI.lock().await;
        bekleyen_temizle();
        let port = sahte_masaustu_bekleyen().await;
        // Etkin kaydı tutup tamamla'yı BEKLEYEN alındıktan sonraki pencerede durdur.
        let tamamla = {
            let aktif = AKTIF_MASAUSTU.lock().unwrap_or_else(|e| e.into_inner());
            let tamamla = tokio::spawn(async { islem_yap("tamamla", "").await });
            let son = std::time::Instant::now() + std::time::Duration::from_secs(2);
            while BEKLEYEN.lock().unwrap().is_some() {
                assert!(std::time::Instant::now() < son, "tamamla bekleyeni almadi");
                std::thread::sleep(std::time::Duration::from_millis(5));
            }
            // Bu pencerede çalışan motor temizliği nesli artırır ve iki kaydı da boş görür.
            assert!(aktif.is_none());
            MOTOR_NESLI.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
            tamamla
        };
        let sonuc = tokio::time::timeout(std::time::Duration::from_secs(2), tamamla)
            .await
            .expect("eski nesil tamamla dinlemeye gecmeden hemen donmeli")
            .unwrap();
        assert!(sonuc.is_err());
        // Yeni giriş ("baslat") önceki işlemin kalan süresince reddedilmez.
        assert!(!bekleyen_var_mi());
        assert!(std::net::TcpStream::connect(("127.0.0.1", port)).is_err());
    }
}

//! Windows Sunshine installation and its loopback-only pairing API.
//! API contract (getCSRFToken, getPendingPairings, savePin):
//! https://github.com/LizardByte/Sunshine/blob/v2026.914.233613/src/confighttp.cpp
use rustls::{
    client::danger::{HandshakeSignatureValid, ServerCertVerified, ServerCertVerifier},
    crypto::{ring::default_provider, verify_tls12_signature, verify_tls13_signature},
    pki_types::{pem::PemObject, CertificateDer, ServerName, UnixTime},
    DigitallySignedStruct, SignatureScheme,
};
use serde::Deserialize;
use std::{
    path::{Path, PathBuf},
    sync::Arc,
    time::Duration,
};

#[derive(Debug, Default)]
pub struct SunshineDurumu {
    pub kurulu: bool,
    pub servis_calisiyor: Option<bool>,
    pub surum: Option<String>,
    pub yalniz_yerel: Option<bool>,
    /// Families associated with detected PCI vendors; encoding capability is unmeasured.
    pub encoder_adaylari: Vec<String>,
}

fn encoder_ailesi(pnp_id: &str) -> Option<&'static str> {
    let id = pnp_id.to_ascii_uppercase();
    let device = id.strip_prefix("PCI\\")?.split('\\').next()?;
    match device
        .split('&')
        .find_map(|part| part.strip_prefix("VEN_"))?
    {
        "10DE" => Some("NVENC"),
        "1002" => Some("AMF"),
        "8086" => Some("QSV"),
        _ => None,
    }
}

#[derive(Deserialize, Default)]
struct Kurulum {
    exe: Option<PathBuf>,
    servis: Option<bool>,
    surum: Option<String>,
    gpu: Vec<String>,
}

#[cfg(windows)]
fn kurulum() -> Kurulum {
    use std::os::windows::process::CommandExt;
    // No secrets or user input are passed to this inventory process.
    let script = r#"
[Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)
$service = Get-CimInstance Win32_Service -Filter "Name='SunshineService' OR Name='SunshineSvc'" -OperationTimeoutSec 5 -ErrorAction SilentlyContinue | Sort-Object Name | Select-Object -First 1
$dirs = @()
if ($service.PathName -match '^"?(.*?)[\\/]tools[\\/]sunshinesvc\.exe"?(?:\s|$)') { $dirs += $Matches[1] }
$dirs += @($env:ProgramW6432, $env:ProgramFiles, ${env:ProgramFiles(x86)}) | Where-Object { $_ } | ForEach-Object { Join-Path $_ 'Sunshine' }
$file = $dirs | ForEach-Object { Get-Item -LiteralPath (Join-Path $_ 'sunshine.exe') -ErrorAction SilentlyContinue } | Select-Object -First 1
$gpu = @(Get-CimInstance Win32_VideoController -OperationTimeoutSec 5 -ErrorAction SilentlyContinue | ForEach-Object { if ($_.PNPDeviceID) { $_.PNPDeviceID } })
$running = $null
if ($service) { $running = $service.State -eq 'Running' }
@{exe=$file.FullName;surum=$file.VersionInfo.ProductVersion;servis=$running;gpu=$gpu} | ConvertTo-Json -Compress
"#;
    let mut bilgi: Kurulum = std::env::var_os("SystemRoot")
        .and_then(|root| {
            std::process::Command::new(
                PathBuf::from(root).join(r"System32\WindowsPowerShell\v1.0\powershell.exe"),
            )
            .creation_flags(0x08000000)
            .args(["-NoProfile", "-NonInteractive", "-Command", script])
            .output()
            .ok()
        })
        .filter(|o| o.status.success())
        .and_then(|o| serde_json::from_slice(&o.stdout).ok())
        .unwrap_or_default();
    if bilgi.exe.is_none() {
        bilgi.exe = ["ProgramW6432", "ProgramFiles", "ProgramFiles(x86)"]
            .into_iter()
            .filter_map(std::env::var_os)
            .map(|p| PathBuf::from(p).join(r"Sunshine\sunshine.exe"))
            .find(|p| p.is_file());
    }
    bilgi
}

#[cfg(not(windows))]
fn kurulum() -> Kurulum {
    Kurulum::default()
}

fn config_dizini(exe: &Path) -> Option<PathBuf> {
    Some(exe.parent()?.join("config"))
}

/// Sunshine keeps the first setting and consumes bracketed lists across lines.
/// Match exact keys/values so unknown spellings can never enable local pairing.
fn ayar<'a>(metin: &'a str, anahtar: &str) -> Option<&'a str> {
    let mut derinlik = 0;
    for line in metin.lines() {
        let liste_metni = if derinlik > 0 {
            line
        } else {
            let Some((key, raw)) = line.split_once('=') else {
                continue;
            };
            if key.contains('#') {
                continue;
            }
            let raw = raw.trim_start_matches([' ', '\t']);
            if key.trim_matches([' ', '\t']) == anahtar {
                return Some(raw.split('#').next().unwrap_or_default());
            }
            if !raw.starts_with('[') {
                continue;
            }
            raw
        };
        for ch in liste_metni.bytes() {
            match ch {
                b'[' => derinlik += 1,
                b']' => {
                    derinlik -= 1;
                    if derinlik == 0 {
                        break;
                    }
                }
                _ => {}
            }
        }
    }
    None
}

pub(super) fn yalniz_yerel(metin: &str) -> bool {
    ayar(metin, "origin_web_ui_allowed") == Some("pc")
}

pub fn durum() -> SunshineDurumu {
    let k = kurulum();
    let yalniz_yerel = k
        .exe
        .as_deref()
        .and_then(config_dizini)
        .and_then(|root| std::fs::read_to_string(root.join("sunshine.conf")).ok())
        .map(|s| yalniz_yerel(&s));
    let mut adaylar = Vec::<String>::new();
    for id in &k.gpu {
        if let Some(aile) = encoder_ailesi(id) {
            if !adaylar.iter().any(|v| v == aile) {
                adaylar.push(aile.to_owned());
            }
        }
    }
    SunshineDurumu {
        kurulu: k.exe.is_some() || k.servis.is_some(),
        servis_calisiyor: k.servis,
        surum: k.surum.filter(|v| !v.trim().is_empty()),
        yalniz_yerel,
        encoder_adaylari: adaylar,
    }
}

/// Sunshine uses a self-signed identity without a localhost SAN. Pin its exact
/// installed certificate and verify handshake signatures with rustls/ring.
#[derive(Debug)]
struct YerelSertifika(CertificateDer<'static>);

impl ServerCertVerifier for YerelSertifika {
    fn verify_server_cert(
        &self,
        leaf: &CertificateDer<'_>,
        _: &[CertificateDer<'_>],
        name: &ServerName<'_>,
        _: &[u8],
        _: UnixTime,
    ) -> Result<ServerCertVerified, rustls::Error> {
        if leaf == &self.0
            && matches!(name, ServerName::IpAddress(ip) if std::net::IpAddr::from(*ip).is_loopback())
        {
            Ok(ServerCertVerified::assertion())
        } else {
            Err(rustls::Error::InvalidCertificate(
                rustls::CertificateError::ApplicationVerificationFailure,
            ))
        }
    }

    fn verify_tls12_signature(
        &self,
        msg: &[u8],
        cert: &CertificateDer<'_>,
        sig: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, rustls::Error> {
        verify_tls12_signature(
            msg,
            cert,
            sig,
            &default_provider().signature_verification_algorithms,
        )
    }
    fn verify_tls13_signature(
        &self,
        msg: &[u8],
        cert: &CertificateDer<'_>,
        sig: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, rustls::Error> {
        verify_tls13_signature(
            msg,
            cert,
            sig,
            &default_provider().signature_verification_algorithms,
        )
    }
    fn supported_verify_schemes(&self) -> Vec<SignatureScheme> {
        default_provider()
            .signature_verification_algorithms
            .supported_schemes()
    }
}

const BAGLANTI_HATASI: &str =
    "Sunshine’a ulaşılamadı, bu bilgisayarda Sunshine’ı açıp yeniden deneyin.";
const API_YOK: &str = "Eşleştirme arayüzü bulunamadı, Sunshine’ı güncelleyin.";
const SERTIFIKA_HATASI: &str = "Sunshine sertifikası doğrulanamadı, yerel kurulumu kontrol edin.";

fn yerel_istemci() -> Result<reqwest::Client, String> {
    let root = kurulum()
        .exe
        .as_deref()
        .and_then(config_dizini)
        .ok_or(BAGLANTI_HATASI)?;
    let metin = std::fs::read_to_string(root.join("sunshine.conf"))
        .map_err(|_| "Sunshine ayarları okunamadı, yerel kurulumu kontrol edin.")?;
    if !yalniz_yerel(&metin) {
        return Err(
            "Sunshine yönetimine yalnızca bu bilgisayardan erişime izin verip yeniden deneyin."
                .into(),
        );
    }
    let cert = Path::new(
        ayar(&metin, "cert")
            .filter(|s| !s.is_empty())
            .unwrap_or("credentials/cacert.pem"),
    );
    // Only trust files inside the local Sunshine configuration directory.
    if cert.components().any(|c| {
        !matches!(
            c,
            std::path::Component::Normal(_) | std::path::Component::CurDir
        )
    }) && !cert.starts_with(root.as_path())
    {
        return Err(SERTIFIKA_HATASI.into());
    }
    let cert = root
        .join(cert)
        .canonicalize()
        .map_err(|_| SERTIFIKA_HATASI)?;
    let root = root.canonicalize().map_err(|_| SERTIFIKA_HATASI)?;
    if !cert.starts_with(&root) {
        return Err(SERTIFIKA_HATASI.into());
    }
    let pin = CertificateDer::from_pem_file(cert).map_err(|_| SERTIFIKA_HATASI)?;
    let tls = rustls::ClientConfig::builder_with_provider(Arc::new(default_provider()))
        .with_safe_default_protocol_versions()
        .map_err(|_| SERTIFIKA_HATASI)?
        .dangerous()
        .with_custom_certificate_verifier(Arc::new(YerelSertifika(pin)))
        .with_no_client_auth();
    reqwest::Client::builder()
        .tls_backend_preconfigured(tls)
        .no_proxy()
        .redirect(reqwest::redirect::Policy::none())
        .https_only(true)
        .connect_timeout(Duration::from_secs(5))
        .timeout(Duration::from_secs(65))
        .build()
        .map_err(|_| BAGLANTI_HATASI.into())
}

async fn api_oku<T: serde::de::DeserializeOwned>(
    istek: reqwest::RequestBuilder,
) -> Result<T, String> {
    let yanit = istek.send().await.map_err(|_| BAGLANTI_HATASI)?;
    if yanit.status() == reqwest::StatusCode::UNAUTHORIZED {
        return Err("Sunshine oturumu açılamadı, kullanıcı adını ve parolayı kontrol edin.".into());
    }
    if !yanit.status().is_success() {
        return Err(API_YOK.into());
    }
    yanit.json().await.map_err(|_| API_YOK.into())
}

#[derive(Deserialize)]
struct Bekleyen {
    id: String,
}

fn tek_istek(istekler: &[Bekleyen]) -> Result<&str, &'static str> {
    match istekler {
        [] => Err("Eşleştirme isteği bulunamadı, Moonlight’ta bilgisayarı seçin."),
        [istek] if istek.id.len() == 32 && istek.id.bytes().all(|b| b.is_ascii_hexdigit()) => {
            Ok(&istek.id)
        }
        [_] => Err(API_YOK),
        _ => Err("Birden fazla cihaz eşleşme bekliyor, diğer istekleri kapatıp yeniden deneyin."),
    }
}

pub async fn pin_eslestir(
    kullanici: &str,
    parola: &str,
    pin: &str,
    cihaz_adi: &str,
) -> Result<(), String> {
    if kullanici.is_empty() || kullanici.contains(':') || parola.is_empty() {
        return Err("Sunshine kullanıcı adını ve parolasını girin.".into());
    }
    if pin.len() != 4 || !pin.bytes().all(|b| b.is_ascii_digit()) {
        return Err("Moonlight’ta görünen dört haneli PIN’i girin.".into());
    }
    if cihaz_adi.trim().is_empty() || cihaz_adi.len() > 128 {
        return Err("Cihaz için kısa bir ad girin.".into());
    }
    let client = tokio::task::spawn_blocking(yerel_istemci)
        .await
        .map_err(|_| BAGLANTI_HATASI)??;
    const CSRF: &str = "https://127.0.0.1:47990/api/csrf-token";
    const PIN: &str = "https://127.0.0.1:47990/api/pin";
    #[derive(Deserialize)]
    struct Liste {
        pairings: Vec<Bekleyen>,
    }
    #[derive(Deserialize)]
    struct Token {
        csrf_token: String,
    }
    #[derive(Deserialize)]
    struct Sonuc {
        status: bool,
    }
    let liste: Liste = api_oku(client.get(PIN).basic_auth(kullanici, Some(parola))).await?;
    let id = tek_istek(&liste.pairings)?;
    let token: Token = api_oku(client.get(CSRF).basic_auth(kullanici, Some(parola))).await?;
    let yanit: Sonuc = api_oku(
        client
            .post(PIN)
            .basic_auth(kullanici, Some(parola))
            .header("X-CSRF-Token", token.csrf_token)
            .json(&serde_json::json!({"pairing_id":id, "pin":pin, "name":cihaz_adi})),
    )
    .await?;
    if !yanit.status {
        return Err(
            "Eşleştirme tamamlanamadı, Moonlight’tan yeni bir PIN alıp yeniden deneyin.".into(),
        );
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn sunshine_ayarlarini_dosyadaki_sirayla_okur() {
        for metin in [
            "origin_web_ui_allowed = lan\norigin_web_ui_allowed = pc",
            "# origin_web_ui_allowed = pc",
            "ORIGIN_WEB_UI_ALLOWED = pc",
            "origin_web_ui_allowed = PC",
            "prepare = [\norigin_web_ui_allowed = pc\n]",
        ] {
            assert_ne!(ayar(metin, "origin_web_ui_allowed"), Some("pc"));
        }
        assert_eq!(
            ayar("origin_web_ui_allowed = pc\r\n", "origin_web_ui_allowed"),
            Some("pc")
        );
    }

    #[test]
    fn gpu_ailesi_pci_uretici_kimliginden_okunur() {
        assert_eq!(encoder_ailesi(r"PCI\VEN_10DE&DEV_1380"), Some("NVENC"));
        assert_eq!(encoder_ailesi(r"PCI\VEN_1002&DEV_1638"), Some("AMF"));
        assert_eq!(encoder_ailesi(r"PCI\VEN_8086&DEV_9A49"), Some("QSV"));
        assert_eq!(encoder_ailesi(r"ROOT\VEN_8086"), None);
    }

    #[test]
    fn eslestirme_tek_ve_gecerli_istek_gerektirir() {
        assert!(tek_istek(&[]).is_err());
        assert!(tek_istek(&[Bekleyen { id: "abc".into() }]).is_err());
        let id = "0123456789abcdef0123456789abcdef";
        let istek = || Bekleyen { id: id.into() };
        assert_eq!(tek_istek(&[istek()]), Ok(id));
        assert!(tek_istek(&[istek(), istek()]).is_err());
    }

    #[test]
    fn tls_sadece_yerel_adres_ve_kayitli_sertifikayi_kabul_eder() {
        let cert = CertificateDer::from(vec![1, 2]);
        let verifier = YerelSertifika(cert.clone());
        let check = |addr: &'static str, leaf: &CertificateDer<'_>| {
            verifier
                .verify_server_cert(
                    leaf,
                    &[],
                    &ServerName::try_from(addr).unwrap(),
                    &[],
                    UnixTime::now(),
                )
                .is_ok()
        };
        assert!(check("127.0.0.1", &cert));
        assert!(!check("10.0.0.1", &cert));
        assert!(!check("127.0.0.1", &CertificateDer::from(vec![2, 1])));
    }
}

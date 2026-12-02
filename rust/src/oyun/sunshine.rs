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
    pub yonetim_portu: Option<u16>,
    pub servis_calisiyor: Option<bool>,
    pub servis_adi: Option<String>,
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
    servis_adi: Option<String>,
    surum: Option<String>,
    gpu: Vec<String>,
}

#[cfg(windows)]
fn kurulum() -> Result<Kurulum, String> {
    use std::os::windows::process::CommandExt;
    // No secrets or user input are passed to this inventory process.
    let script = r#"
[Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)
$service = Get-CimInstance Win32_Service -Filter "Name='SunshineService' OR Name='SunshineSvc'" -OperationTimeoutSec 3 -ErrorAction SilentlyContinue | Sort-Object Name | Select-Object -First 1
$dirs = @()
if ($service.PathName -match '^"?(.*?)[\\/]tools[\\/]sunshinesvc\.exe"?(?:\s|$)') { $dirs += $Matches[1] }
elseif ($service.PathName -match '^"?(.*?)[\\/]tools[\\/]sunshinesvc\.exe"?(?:\s|$)') { $dirs += $Matches[1] }
$dirs += @($env:ProgramW6432, $env:ProgramFiles, ${env:ProgramFiles(x86)}) | Where-Object { $_ } | ForEach-Object { Join-Path $_ 'Sunshine' }
$file = $dirs | ForEach-Object { Get-Item -LiteralPath (Join-Path $_ 'sunshine.exe') -ErrorAction SilentlyContinue } | Select-Object -First 1
$gpu = @(Get-CimInstance Win32_VideoController -OperationTimeoutSec 3 -ErrorAction SilentlyContinue | ForEach-Object { if ($_.PNPDeviceID) { $_.PNPDeviceID } })
$running = $null
if ($service) { $running = $service.State -eq 'Running' }
@{exe=$file.FullName;surum=$file.VersionInfo.ProductVersion;servis=$running;servis_adi=$service.Name;gpu=$gpu} | ConvertTo-Json -Compress
"#;
    use std::{io::Read, process::Stdio, time::Instant};
    const SURE_HATASI: &str = "Sunshine denetimi tamamlanamadı, yeniden dene.";
    let son = Instant::now() + Duration::from_secs(8);
    let cocuk = std::env::var_os("SystemRoot").and_then(|root| {
        std::process::Command::new(
            PathBuf::from(root).join(r"System32\WindowsPowerShell\v1.0\powershell.exe"),
        )
        .creation_flags(0x08000000)
        .args(["-NoProfile", "-NonInteractive", "-Command", script])
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()
        .ok()
    });
    let mut bilgi = Kurulum::default();
    if let Some(mut cocuk) = cocuk {
        let mut stdout = cocuk.stdout.take().expect("stdout piped");
        let (gonder, al) = std::sync::mpsc::channel();
        std::thread::spawn(move || {
            let mut veri = Vec::new();
            let bilgi = stdout
                .read_to_end(&mut veri)
                .ok()
                .and_then(|_| serde_json::from_slice::<Kurulum>(&veri).ok());
            let _ = gonder.send(bilgi);
        });
        loop {
            match cocuk.try_wait() {
                Ok(Some(durum)) => {
                    if !durum.success() {
                        return Err(SURE_HATASI.into());
                    }
                    bilgi = al
                        .recv_timeout(
                            son.saturating_duration_since(Instant::now())
                                .max(Duration::from_millis(100)),
                        )
                        .map_err(|_| SURE_HATASI)?
                        .ok_or(SURE_HATASI)?;
                    break;
                }
                Ok(None) if Instant::now() < son => {
                    std::thread::sleep(
                        Duration::from_millis(25)
                            .min(son.saturating_duration_since(Instant::now())),
                    );
                }
                _ => {
                    let _ = cocuk.kill();
                    std::thread::spawn(move || cocuk.wait());
                    return Err(SURE_HATASI.into());
                }
            }
        }
    }
    if bilgi.exe.is_none() {
        bilgi.exe = ["ProgramW6432", "ProgramFiles", "ProgramFiles(x86)"]
            .into_iter()
            .filter_map(std::env::var_os)
            .map(|p| PathBuf::from(p).join(r"Sunshine\sunshine.exe"))
            .find(|p| p.is_file());
    }
    Ok(bilgi)
}

#[cfg(not(windows))]
fn kurulum() -> Result<Kurulum, String> {
    Ok(Kurulum::default())
}

fn config_dizini(exe: &Path) -> Option<PathBuf> {
    Some(exe.parent()?.join("config"))
}

/// Sunshine keeps the first setting and consumes bracketed lists across lines.
/// Match exact keys/values so unknown spellings can never enable local pairing.
fn ayar<'a>(metin: &'a str, anahtar: &str) -> Option<&'a str> {
    let metin = metin.strip_prefix('\u{feff}').unwrap_or(metin);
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
                return Some(raw.split('#').next().unwrap_or_default().trim());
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

pub fn durum() -> Result<SunshineDurumu, String> {
    let k = kurulum()?;
    let conf = k
        .exe
        .as_deref()
        .and_then(config_dizini)
        .and_then(|root| std::fs::read_to_string(root.join("sunshine.conf")).ok());
    let yalniz_yerel = conf.as_deref().map(yalniz_yerel);
    let mut adaylar = Vec::<String>::new();
    for id in &k.gpu {
        if let Some(aile) = encoder_ailesi(id) {
            if !adaylar.iter().any(|v| v == aile) {
                adaylar.push(aile.to_owned());
            }
        }
    }
    Ok(SunshineDurumu {
        yonetim_portu: conf.as_deref().and_then(|s| yonetim_portu(s).ok()),
        kurulu: sunshine_kurulu(&k),
        servis_calisiyor: k.servis,
        servis_adi: k.servis_adi,
        surum: k.surum.filter(|v| !v.trim().is_empty()),
        yalniz_yerel,
        encoder_adaylari: adaylar,
    })
}

/// Only the two known Sunshine service names may reach the elevated command.
fn servis_adi_sec(ad: Option<&str>) -> Option<&'static str> {
    ["SunshineService", "SunshineSvc"]
        .into_iter()
        .find(|bilinen| Some(*bilinen) == ad)
}

#[cfg(windows)]
fn yetkili_calistir(arac: &str, parametre: &str, zaman_asimi: u32) -> Result<u32, ()> {
    use std::os::windows::ffi::OsStrExt;
    use windows_sys::Win32::{
        Foundation::{CloseHandle, GetLastError},
        System::Threading::{GetExitCodeProcess, WaitForSingleObject},
        UI::Shell::{
            SHGetFolderPathW, ShellExecuteExW, CSIDL_SYSTEM, SEE_MASK_NOCLOSEPROCESS,
            SHELLEXECUTEINFOW,
        },
    };
    let genis = |s: &str| {
        std::ffi::OsStr::new(s)
            .encode_wide()
            .chain(Some(0))
            .collect::<Vec<u16>>()
    };
    let fiil = genis("runas");
    let mut sistem = [0u16; 260];
    // Resolve the system folder independently of the caller's environment.
    if unsafe {
        SHGetFolderPathW(
            std::ptr::null_mut(),
            CSIDL_SYSTEM as i32,
            std::ptr::null_mut(),
            0,
            sistem.as_mut_ptr(),
        )
    } != 0
    {
        return Err(());
    }
    let uzunluk = sistem.iter().position(|c| *c == 0).ok_or(())?;
    let dizin = String::from_utf16(&sistem[..uzunluk]).map_err(|_| ())?;
    let dosya = genis(&format!("{dizin}\\{arac}"));
    let parametre = genis(parametre);
    // SAFETY: all strings are NUL-terminated and outlive the call.
    unsafe {
        let mut bilgi: SHELLEXECUTEINFOW = std::mem::zeroed();
        bilgi.cbSize = std::mem::size_of::<SHELLEXECUTEINFOW>() as u32;
        bilgi.fMask = SEE_MASK_NOCLOSEPROCESS;
        bilgi.lpVerb = fiil.as_ptr();
        bilgi.lpFile = dosya.as_ptr();
        bilgi.lpParameters = parametre.as_ptr();
        bilgi.lpDirectory = sistem.as_ptr();
        bilgi.nShow = 0;
        if ShellExecuteExW(&mut bilgi) == 0 {
            return match GetLastError() {
                1223 => Ok(1223),
                _ => Err(()),
            };
        }
        if bilgi.hProcess.is_null() {
            return Err(());
        }
        let mut kod = 1u32;
        let bitti = WaitForSingleObject(bilgi.hProcess, zaman_asimi) == 0
            && GetExitCodeProcess(bilgi.hProcess, &mut kod) != 0;
        CloseHandle(bilgi.hProcess);
        bitti.then_some(kod).ok_or(())
    }
}

#[cfg(windows)]
fn servis_baslat(ad: &str) -> Result<(), String> {
    match yetkili_calistir("sc.exe", &format!("start {ad}"), 30_000) {
        Ok(0 | 1056) => Ok(()),
        Ok(1223) => Err("Başlatma iptal edildi.".into()),
        _ => Err("Sunshine başlatılamadı.".into()),
    }
}

pub const SABIT_SURUM: &str = "v2026.914.233613";

#[cfg(any(windows, test))]
fn kurulum_sonucu(sonuc: Result<u32, ()>) -> Result<(), String> {
    match sonuc {
        Ok(0) => Ok(()),
        Ok(1223) => Err("Kurulum iptal edildi, hazır olduğunda yeniden dene.".into()),
        Ok(20) => Err("Bu bilgisayar desteklenmiyor, 64 bit Windows kullan.".into()),
        Ok(21) => Err("Kurulum dosyası indirilemedi, bağlantını kontrol edip yeniden dene.".into()),
        Ok(22) => Err("Kurulum dosyası doğrulanamadı, yeniden dene.".into()),
        Ok(24) => Err("Yayın hizmeti başlatılamadı, bilgisayarı yeniden başlatıp dene.".into()),
        Ok(25) => Err("Oyun yayını ayarlanamadı, yeniden dene.".into()),
        _ => Err("Oyun yayını kurulamadı, yeniden dene.".into()),
    }
}

fn sunshine_kurulu(k: &Kurulum) -> bool {
    k.exe.is_some() || k.servis.is_some()
}

#[cfg(windows)]
pub fn kur() -> Result<(), String> {
    use base64::{engine::general_purpose::STANDARD, Engine};
    static KURULUM: std::sync::Mutex<()> = std::sync::Mutex::new(());
    let _kilit = match KURULUM.try_lock() {
        Ok(k) => k,
        Err(std::sync::TryLockError::Poisoned(e)) => e.into_inner(),
        Err(std::sync::TryLockError::WouldBlock) => {
            return Err("Kurulum sürüyor, tamamlanmasını bekle.".into());
        }
    };
    let k = kurulum()?;
    let (script, zaman_asimi) = if sunshine_kurulu(&k) {
        (yerel_guncelle_betigi(), 120_000)
    } else {
        (kurulum_betigi(), 960_000)
    };
    let kod = STANDARD.encode(
        script
            .encode_utf16()
            .flat_map(u16::to_le_bytes)
            .collect::<Vec<_>>(),
    );
    kurulum_sonucu(yetkili_calistir(
        r"WindowsPowerShell\v1.0\powershell.exe",
        &format!("-NoLogo -NoProfile -NonInteractive -EncodedCommand {kod}"),
        zaman_asimi,
    ))
}

#[cfg(not(windows))]
pub fn kur() -> Result<(), String> {
    Err("Oyun yayınını hazırlamak için Windows kullan.".into())
}

#[cfg(windows)]
const SERVIS_VE_CONF_ORTAK_PS: &str = r#"
function Find-SunshineService([string]$prefer) {
    [void][Reflection.Assembly]::Load('System.ServiceProcess, Version=4.0.0.0, Culture=neutral, PublicKeyToken=b03f5f7f11d50a3a')
    $names = if ($prefer) { @($prefer) } else { @('SunshineService','SunshineSvc') }
    foreach ($name in $names) {
        $cand = [System.ServiceProcess.ServiceController]::new($name)
        try {
            $cand.Refresh()
            if ($null -ne $cand.Status) { return $cand }
        } catch { }
        $cand.Dispose()
    }
    return $null
}

function Find-SunshineConf([string]$svcName) {
    $dirs = @()
    try {
        $img = (Get-ItemProperty -LiteralPath ('HKLM:\SYSTEM\CurrentControlSet\Services\' + $svcName) -Name ImagePath -ErrorAction Stop).ImagePath
        if ($img) {
            $img = [Environment]::ExpandEnvironmentVariables($img)
            if ($img -match '^"?(.*?)[\\/]tools[\\/]sunshinesvc\.exe"?(?:\s|$)') { $dirs += $Matches[1] }
            elseif ($img -match '^"?(.*?)[\\/]sunshinesvc\.exe"?(?:\s|$)') { $dirs += $Matches[1] }
        }
    } catch { }
    $dirs += @([Environment]::GetFolderPath('ProgramFiles'), [Environment]::GetFolderPath('ProgramFilesX86')) | Where-Object { $_ } | ForEach-Object { [IO.Path]::Combine($_, 'Sunshine') }
    $root = $dirs | Where-Object { [IO.File]::Exists([IO.Path]::Combine($_, 'sunshine.exe')) } | Select-Object -First 1
    if (!$root) { throw 'root' }
    return [IO.Path]::Combine([IO.Path]::Combine($root, 'config'), 'sunshine.conf')
}

function Write-SunshineConfBytes([string]$confPath, [byte[]]$outBytes) {
    $confDir = [IO.Path]::GetDirectoryName($confPath)
    [void][IO.Directory]::CreateDirectory($confDir)
    $exists = [IO.File]::Exists($confPath)
    if ($exists -and (([IO.File]::GetAttributes($confPath) -band [IO.FileAttributes]::ReparsePoint) -ne 0)) {
        throw 'reparse'
    }
    $tmp = $confPath + '.tmp-' + [Guid]::NewGuid().ToString('N')
    try {
        [IO.File]::WriteAllBytes($tmp, $outBytes)
        if ($exists) {
            [IO.File]::Replace($tmp, $confPath, [System.Management.Automation.Language.NullString]::Value)
        } else {
            [IO.File]::Move($tmp, $confPath)
        }
    } finally {
        try { if ([IO.File]::Exists($tmp)) { [IO.File]::Delete($tmp) } } catch { }
    }
}

function Stop-SunshineService($svc) {
    $svc.Refresh()
    if ($svc.Status -eq 'StartPending' -or $svc.Status -eq 'ContinuePending') {
        $svc.WaitForStatus('Running', [TimeSpan]::FromSeconds(30))
        $svc.Refresh()
    }
    if ($svc.Status -eq 'Running' -or $svc.Status -eq 'Paused' -or $svc.Status -eq 'PausePending') {
        $svc.Stop()
        $svc.WaitForStatus('Stopped', [TimeSpan]::FromSeconds(30))
    } elseif ($svc.Status -eq 'StopPending') {
        $svc.WaitForStatus('Stopped', [TimeSpan]::FromSeconds(30))
    }
}

function Start-SunshineService($svc) {
    $svc.Refresh()
    if ($svc.Status -eq 'Stopped') { $svc.Start() }
    elseif ($svc.Status -eq 'Paused') { $svc.Continue() }
    $svc.WaitForStatus('Running', [TimeSpan]::FromSeconds(30))
}
"#;

#[cfg(windows)]
const CONF_GUNCELLE_PS: &str = r#"
function Update-SunshineLocalText([string]$text) {
    $eol = if ($text.Contains("`r`n")) { "`r`n" } elseif ($text.Contains("`n")) { "`n" } else { "`r`n" }
    $sb = [Text.StringBuilder]::new($text.Length + 32)
    $depth = 0
    $updated = $false
    $pos = 0
    $len = $text.Length
    $ws = [char[]]@(' ', "`t")
    while ($pos -lt $len) {
        $nl = $text.IndexOf([char]"`n", $pos)
        if ($nl -ge 0) {
            $rawLine = $text.Substring($pos, $nl - $pos + 1)
            $pos = $nl + 1
        } else {
            $rawLine = $text.Substring($pos)
            $pos = $len
        }
        if ($rawLine.EndsWith("`r`n")) {
            $line = $rawLine.Substring(0, $rawLine.Length - 2)
            $ending = "`r`n"
        } elseif ($rawLine.EndsWith("`n")) {
            $line = $rawLine.Substring(0, $rawLine.Length - 1)
            $ending = "`n"
        } else {
            $line = $rawLine
            $ending = ''
        }
        $changed = $false
        $listText = $null
        if ($depth -gt 0) {
            $listText = $line
        } else {
            $eq = $line.IndexOf([char]'=')
            if ($eq -ge 0) {
                $key = $line.Substring(0, $eq)
                $val = $line.Substring($eq + 1)
                if ($key.IndexOf([char]'#') -lt 0) {
                    if ($key.Trim($ws) -ceq 'origin_web_ui_allowed') {
                        $changed = $true
                        $updated = $true
                    } else {
                        $valTrim = $val.TrimStart($ws)
                        if ($valTrim.StartsWith('[')) { $listText = $valTrim }
                    }
                }
            }
        }
        if ($null -ne $listText) {
            for ($i = 0; $i -lt $listText.Length; $i++) {
                $ch = $listText[$i]
                if ($ch -eq '[') { $depth++ }
                elseif ($ch -eq ']') {
                    if ($depth -gt 0) { $depth-- }
                    if ($depth -eq 0) { break }
                }
            }
        }
        if ($changed) {
            [void]$sb.Append('origin_web_ui_allowed = pc').Append($ending)
        } else {
            [void]$sb.Append($rawLine)
        }
    }
    if (-not $updated) {
        if ($len -gt 0 -and -not $text.EndsWith("`n")) {
            [void]$sb.Append($eol)
        }
        [void]$sb.Append('origin_web_ui_allowed = pc').Append($eol)
    }
    return $sb.ToString()
}

function Update-SunshineLocalConf([string]$confPath) {
    $exists = [IO.File]::Exists($confPath)
    if ($exists -and (([IO.File]::GetAttributes($confPath) -band [IO.FileAttributes]::ReparsePoint) -ne 0)) {
        throw 'reparse'
    }
    [byte[]]$raw = @()
    if ($exists) { $raw = [IO.File]::ReadAllBytes($confPath) }
    $hasBom = ($raw.Length -ge 3 -and $raw[0] -eq 0xEF -and $raw[1] -eq 0xBB -and $raw[2] -eq 0xBF)
    $utf8 = [Text.UTF8Encoding]::new($false, $true)
    $text = if ($hasBom) {
        if ($raw.Length -gt 3) { $utf8.GetString($raw, 3, $raw.Length - 3) } else { '' }
    } else {
        if ($raw.Length -gt 0) { $utf8.GetString($raw) } else { '' }
    }
    $outText = Update-SunshineLocalText $text
    $body = $utf8.GetBytes($outText)
    if ($hasBom) {
        $outBytes = New-Object byte[] ($body.Length + 3)
        $outBytes[0] = 0xEF; $outBytes[1] = 0xBB; $outBytes[2] = 0xBF
        [Array]::Copy($body, 0, $outBytes, 3, $body.Length)
    } else {
        $outBytes = $body
    }
    Write-SunshineConfBytes $confPath $outBytes
}

function Set-SunshineLocal {
    $svc = Find-SunshineService ''
    if (!$svc) { return 24 }
    try {
        try {
            $confPath = Find-SunshineConf $svc.ServiceName
            Update-SunshineLocalConf $confPath
        } catch { return 25 }
        Stop-SunshineService $svc
        Start-SunshineService $svc
        return 0
    } catch { return 24 } finally { $svc.Dispose() }
}
"#;

#[cfg(windows)]
fn yerel_guncelle_betigi() -> String {
    format!("$ErrorActionPreference = 'Stop'\n{SERVIS_VE_CONF_ORTAK_PS}\n{CONF_GUNCELLE_PS}\nexit (Set-SunshineLocal)")
}

#[cfg(windows)]
fn kurulum_betigi() -> String {
    KURULUM_BETIGI
        .replace("@VERSION@", SABIT_SURUM)
        .replace("@ORTAK@", SERVIS_VE_CONF_ORTAK_PS)
        .replace("@CONF_GUNCELLE@", CONF_GUNCELLE_PS)
}

#[cfg(windows)]
const KURULUM_BETIGI: &str = r#"
$ErrorActionPreference = 'Stop'
@ORTAK@
@CONF_GUNCELLE@
$arch = $env:PROCESSOR_ARCHITEW6432
if (!$arch) { $arch = $env:PROCESSOR_ARCHITECTURE }
switch ($arch) {
    AMD64 { $arch = 'AMD64'; $hash = '1d7fed8beecd5889dc7ff14cf9f42d6d38f37c3066c13c6c2a5f4e91847e0ccf' }
    ARM64 { $arch = 'ARM64'; $hash = '1e211404b924fcf421657c71e1aaa95cf1f76e172cacf8ff8430beacc0e30e4a' }
    default { exit 20 }
}
$url = "https://github.com/LizardByte/Sunshine/releases/download/@VERSION@/Sunshine-Windows-$arch-installer.msi"
$exitCode = 21
$dir = $null
$msi = $null
try {
    if ([Net.ServicePointManager]::SecurityProtocol -ne [Net.SecurityProtocolType]::SystemDefault) {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    }
    [void][Reflection.Assembly]::Load('System.Net.Http, Version=4.0.0.0, Culture=neutral, PublicKeyToken=b03f5f7f11d50a3a')
    $http = [Net.Http.HttpClient]::new()
    try {
        $http.Timeout = [TimeSpan]::FromMinutes(5)
        $http.MaxResponseContentBufferSize = 64MB
        $bytes = $http.GetByteArrayAsync($url).GetAwaiter().GetResult()
    } finally { $http.Dispose() }
    $exitCode = 22
    $sha = [Security.Cryptography.SHA256]::Create()
    try { $actual = [BitConverter]::ToString($sha.ComputeHash($bytes)).Replace('-', '') }
    finally { $sha.Dispose() }
    if ($actual -ne $hash) { throw 'digest' }

    # Stage verified bytes under Program Files so unprivileged users cannot swap the MSI.
    $exitCode = 23
    $dir = [IO.Path]::Combine([Environment]::GetFolderPath('ProgramFiles'), 'AfuDesk-' + [Guid]::NewGuid().ToString('N'))
    [void][IO.Directory]::CreateDirectory($dir)
    $msi = [IO.Path]::Combine($dir, 'Sunshine.msi')
    [IO.File]::WriteAllBytes($msi, $bytes)
    $info = [Diagnostics.ProcessStartInfo]::new()
    $info.FileName = [IO.Path]::Combine([Environment]::SystemDirectory, 'msiexec.exe')
    $info.Arguments = '/i "' + $msi + '" /qn /norestart'
    $info.WorkingDirectory = $dir
    $info.UseShellExecute = $false
    $process = [Diagnostics.Process]::Start($info)
    try {
        if (-not $process.WaitForExit(600000)) {
            try { $process.Kill() } catch { }
            throw 'timeout'
        }
        if ($process.ExitCode -notin 0,3010) { throw 'install' }
    } finally { $process.Dispose() }

    $exitCode = Set-SunshineLocal
} catch { } finally {
    try { if ($msi -and [IO.File]::Exists($msi)) { [IO.File]::Delete($msi) } } catch { }
    try { if ($dir -and [IO.Directory]::Exists($dir)) { [IO.Directory]::Delete($dir) } } catch { }
}
exit $exitCode
"#;

#[cfg(not(windows))]
fn servis_baslat(_: &str) -> Result<(), String> {
    Err("Yalnız Windows'ta".into())
}

/// Starts the installed Sunshine service; Windows asks for administrator approval (UAC).
pub fn baslat() -> Result<(), String> {
    if !cfg!(windows) {
        return Err("Yalnız Windows'ta".into());
    }
    let ad = servis_adi_sec(kurulum()?.servis_adi.as_deref()).ok_or("Sunshine başlatılamadı.")?;
    servis_baslat(ad)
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

fn yonetim_portu(metin: &str) -> Result<u16, &'static str> {
    ayar(metin, "port")
        .unwrap_or("47989")
        .parse::<u16>()
        .ok()
        .filter(|p| (1029..=65514).contains(p))
        .map(|p| p + 1)
        .ok_or("Sunshine bağlantı ayarını kontrol edip yeniden dene.")
}

fn yerel_istemci() -> Result<(reqwest::Client, u16), String> {
    let root = kurulum()?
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
    let port = yonetim_portu(&metin)?;
    reqwest::Client::builder()
        .tls_backend_preconfigured(tls)
        .no_proxy()
        .redirect(reqwest::redirect::Policy::none())
        .https_only(true)
        .connect_timeout(Duration::from_secs(5))
        .timeout(Duration::from_secs(65))
        .build()
        .map(|client| (client, port))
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
    let (client, port) = tokio::task::spawn_blocking(yerel_istemci)
        .await
        .map_err(|_| BAGLANTI_HATASI)??;
    let csrf = format!("https://127.0.0.1:{port}/api/csrf-token");
    let pin_url = format!("https://127.0.0.1:{port}/api/pin");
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
    let liste: Liste = api_oku(client.get(&pin_url).basic_auth(kullanici, Some(parola))).await?;
    let id = tek_istek(&liste.pairings)?;
    let token: Token = api_oku(client.get(csrf).basic_auth(kullanici, Some(parola))).await?;
    let yanit: Sonuc = api_oku(
        client
            .post(pin_url)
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
    fn sunshine_conf_utf8_bom_ilk_satiri_bozmaz() {
        assert_eq!(
            ayar("\u{feff}origin_web_ui_allowed = pc
", "origin_web_ui_allowed"),
            Some("pc")
        );
    }

    #[test]
    fn servis_adi_yalniz_bilinenlerden_secilir() {
        assert_eq!(servis_adi_sec(Some("SunshineService")), Some("SunshineService"));
        assert_eq!(servis_adi_sec(Some("SunshineSvc")), Some("SunshineSvc"));
        assert_eq!(servis_adi_sec(Some("x & calc")), None);
        assert_eq!(servis_adi_sec(None), None);
    }
    #[test]
    fn kurulum_sonucu_turkce_tek_cumle_doner() {
        assert_eq!(kurulum_sonucu(Ok(0)), Ok(()));
        for kod in [Ok(1223), Ok(20), Ok(21), Ok(22), Ok(23), Ok(24), Ok(25), Ok(1), Err(())] {
            let mesaj = kurulum_sonucu(kod).unwrap_err();
            assert!(!mesaj.is_empty() && !mesaj.contains('\n'), "mesaj: {mesaj}");
        }
        assert_eq!(
            kurulum_sonucu(Ok(1223)).unwrap_err(),
            "Kurulum iptal edildi, hazır olduğunda yeniden dene."
        );
    }

    #[test]
    fn kurulu_yayin_yeniden_kurulmaz() {
        assert!(!sunshine_kurulu(&Kurulum::default()));
        for servis in [true, false] {
            assert!(sunshine_kurulu(&Kurulum { servis: Some(servis), ..Kurulum::default() }));
        }
        assert!(sunshine_kurulu(&Kurulum { exe: Some("sunshine.exe".into()), ..Kurulum::default() }));
    }

    #[cfg(windows)]
    #[test]
    fn powershell_betikleri_gecerli_ve_conf_baytlari_korunur() {
        use base64::{engine::general_purpose::STANDARD, Engine};
        use std::os::windows::process::CommandExt;

        let ps = PathBuf::from(std::env::var_os("SystemRoot").expect("SystemRoot"))
            .join(r"System32\WindowsPowerShell\v1.0\powershell.exe");

        // 1) Üretilen tüm PowerShell betiklerinin söz dizimi hatasız olmalı.
        for (ad, betik) in [
            ("kurulum", kurulum_betigi()),
            ("yerel_guncelle", yerel_guncelle_betigi()),
        ] {
            let b64 = STANDARD.encode(betik.as_bytes());
            let denetim = format!(
                "$s = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('{b64}')); \
                 $t = $null; $e = $null; \
                 [void][System.Management.Automation.Language.Parser]::ParseInput($s, [ref]$t, [ref]$e); \
                 if ($e.Count -gt 0) {{ $e | Out-String | Write-Error; exit 1 }}"
            );
            let out = std::process::Command::new(&ps)
                .creation_flags(0x08000000)
                .args(["-NoLogo", "-NoProfile", "-NonInteractive", "-Command", &denetim])
                .output()
                .expect("powershell parser");
            assert!(
                out.status.success(),
                "PowerShell söz dizimi hatası ({ad}): {}",
                String::from_utf8_lossy(&out.stderr)
            );
        }

        let gecici = tempfile::tempdir().unwrap();
        let kok = gecici.path();
        let pc = "origin_web_ui_allowed = pc";
        let ornekler = [
            ("yok", None, format!("{pc}\r\n")),
            ("bos", Some(""), format!("{pc}\r\n")),
            ("bom", Some("\u{feff}origin_web_ui_allowed = lan\r\n"), format!("\u{feff}{pc}\r\n")),
            ("yorum", Some("# origin_web_ui_allowed = wan\n"), format!("# origin_web_ui_allowed = wan\n{pc}\n")),
            ("liste", Some("prepare = [\norigin_web_ui_allowed = lan\n]"), format!("prepare = [\norigin_web_ui_allowed = lan\n]\n{pc}\n")),
            ("guncelle", Some("port = 1\r\n origin_web_ui_allowed = wan"), format!("port = 1\r\n{pc}")),
        ];

        let mut komutlar = String::new();
        komutlar.push_str("$ErrorActionPreference = 'Stop'\n");
        komutlar.push_str(SERVIS_VE_CONF_ORTAK_PS);
        komutlar.push_str(CONF_GUNCELLE_PS);
        for (ad, icerik, _) in &ornekler {
            let yol = kok.join(ad);
            if let Some(metin) = icerik {
                std::fs::write(&yol, metin.as_bytes()).unwrap();
            }
            let yol_b64 = STANDARD.encode(yol.to_string_lossy().as_bytes());
            komutlar.push_str(&format!(
                "Update-SunshineLocalConf ([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('{yol_b64}')))\n"
            ));
        }

        let kod = STANDARD.encode(
            komutlar
                .encode_utf16()
                .flat_map(u16::to_le_bytes)
                .collect::<Vec<_>>(),
        );
        let out = std::process::Command::new(&ps)
            .creation_flags(0x08000000)
            .args(["-NoLogo", "-NoProfile", "-NonInteractive", "-EncodedCommand", &kod])
            .output()
            .expect("powershell conf test");
        assert!(
            out.status.success(),
            "PowerShell conf güncelleme başarısız: {}",
            String::from_utf8_lossy(&out.stderr)
        );

        for (ad, _, beklenen) in &ornekler {
            let gercek = std::fs::read_to_string(kok.join(ad)).unwrap();
            assert_eq!(&gercek, beklenen, "{ad}");
            assert!(yalniz_yerel(&gercek));
        }
    }

    #[cfg(not(windows))]
    #[test]
    fn windows_disinda_baslatma_hata_verir() {
        assert_eq!(baslat(), Err("Yalnız Windows'ta".into()));
    }

    #[test]
    fn yonetim_portu_temel_portu_izler() {
        assert_eq!(yonetim_portu(""), Ok(47990));
        assert_eq!(yonetim_portu("port = 51000  # özel"), Ok(51001));
        assert!(yonetim_portu("port = 65535").is_err());
        assert!(yonetim_portu("port = abc").is_err());
        assert!(yalniz_yerel("origin_web_ui_allowed = pc   # yerel"));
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

//! Mevcut terminal pencereleri için geçici, geri yüklenen dik görünüm.
use crate::goruntu::Goruntu;
use anyhow::{ensure, Result};
use serde::{Deserialize, Serialize};

/// Aynı kontrol yolu metin, fare, yapıştırma ve tuş bırakma için de kullanılır.
pub(crate) fn korumali_girdi(
    terminal_modu: bool,
    odakla: impl FnOnce() -> Result<()>,
    uygula: impl FnOnce() -> Result<()>,
) -> Result<()> {
    if terminal_modu {
        odakla()?;
    }
    uygula()
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Pencere {
    pub id: u64,
    pub baslik: String,
    pub uygulama: String,
    #[serde(default)]
    pub tur: String,
}

/// Uygulama yürütülebilir dosya adından kullanıcı dostu başlık üretir.
pub fn uygulama_adi(islem: &str) -> String {
    let dosya = islem
        .rsplit(['/', '\\'])
        .next()
        .unwrap_or(islem)
        .to_ascii_lowercase();
    match dosya.as_str() {
        "chrome.exe" => "Google Chrome".into(),
        "msedge.exe" => "Microsoft Edge".into(),
        "firefox.exe" => "Firefox".into(),
        "brave.exe" => "Brave".into(),
        "opera.exe" => "Opera".into(),
        "notepad.exe" => "Not Defteri".into(),
        "code.exe" => "VS Code".into(),
        "cursor.exe" => "Cursor".into(),
        "devenv.exe" => "Visual Studio".into(),
        "explorer.exe" => "Dosya Gezgini".into(),
        "spotify.exe" => "Spotify".into(),
        "discord.exe" => "Discord".into(),
        "slack.exe" => "Slack".into(),
        "telegram.exe" => "Telegram".into(),
        "steam.exe" | "steamwebhelper.exe" => "Steam".into(),
        _ => {
            let kok = dosya.strip_suffix(".exe").unwrap_or(&dosya);
            if kok.is_empty() {
                "Uygulama".into()
            } else {
                let mut chars = kok.chars();
                match chars.next() {
                    None => "Uygulama".into(),
                    Some(first) => {
                        let mut s = first.to_uppercase().collect::<String>();
                        s.push_str(chars.as_str());
                        s
                    }
                }
            }
        }
    }
}

/// Birincil ekran yakalamasına göre fiziksel piksel koordinatları.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Alan {
    pub x: i32,
    pub y: i32,
    pub en: u32,
    pub boy: u32,
}

fn siniflandir(sinif: &str, islem: &str) -> Option<&'static str> {
    let islem = islem
        .rsplit(['/', '\\'])
        .next()
        .unwrap_or(islem)
        .to_ascii_lowercase();
    match islem.as_str() {
        "windowsterminal.exe" => Some("Windows Terminal"),
        "pwsh.exe" | "powershell.exe" => Some("PowerShell"),
        "cmd.exe" => Some("Komut İstemi"),
        "wezterm-gui.exe" | "wezterm.exe" => Some("WezTerm"),
        "alacritty.exe" => Some("Alacritty"),
        _ if sinif.eq_ignore_ascii_case("CASCADIA_HOSTING_WINDOW_CLASS") => {
            Some("Windows Terminal")
        }
        // Modern Windows console windows belong to conhost/OpenConsole, not cmd/pwsh.
        _ if sinif.eq_ignore_ascii_case("ConsoleWindowClass") => Some("Terminal"),
        _ => None,
    }
}

fn dik_alan(calisma: Alan, en: u32, boy: u32) -> Result<Alan> {
    ensure!(
        en > 0 && boy > 0 && calisma.en > 0 && calisma.boy > 0,
        "Terminal boyutu alınamadı. Yeniden dene."
    );
    let oran = en as f64 / boy as f64;
    let h = ((calisma.boy as f64)
        .min(calisma.en as f64 / oran)
        .floor() as u32)
        .max(1);
    let w = ((h as f64 * oran).round() as u32).clamp(1, calisma.en);
    Ok(Alan {
        x: calisma.x + ((calisma.en - w) / 2) as i32,
        y: calisma.y + ((calisma.boy - h) / 2) as i32,
        en: w,
        boy: h,
    })
}

pub fn kesisim(alan: Alan, en: u32, boy: u32) -> Result<Alan> {
    let x = i64::from(alan.x).max(0);
    let y = i64::from(alan.y).max(0);
    let sag = (i64::from(alan.x) + i64::from(alan.en)).min(i64::from(en));
    let alt = (i64::from(alan.y) + i64::from(alan.boy)).min(i64::from(boy));
    ensure!(sag > x && alt > y, "Terminal görünmüyor. Yeniden aç.");
    Ok(Alan {
        x: x as i32,
        y: y as i32,
        en: (sag - x) as u32,
        boy: (alt - y) as u32,
    })
}

pub fn kirp(g: &Goruntu, alan: Alan) -> Result<Goruntu> {
    let beklenen = (g.genislik as usize)
        .checked_mul(g.yukseklik as usize)
        .and_then(|n| n.checked_mul(4));
    ensure!(
        beklenen == Some(g.rgba.len()),
        "Terminal görüntüsü alınamadı. Yeniden dene."
    );
    let a = kesisim(alan, g.genislik, g.yukseklik)?;
    let satir = a.en as usize * 4;
    let mut rgba = Vec::with_capacity(satir * a.boy as usize);
    for y in a.y as usize..a.y as usize + a.boy as usize {
        let bas = (y * g.genislik as usize + a.x as usize) * 4;
        rgba.extend_from_slice(&g.rgba[bas..bas + satir]);
    }
    Ok(Goruntu {
        genislik: a.en,
        yukseklik: a.boy,
        rgba,
    })
}

pub fn fare_cevir(x: f32, y: f32, alan: Alan, ekran_en: u32, ekran_boy: u32) -> (f32, f32) {
    let Ok(a) = kesisim(alan, ekran_en, ekran_boy) else {
        return (0.0, 0.0);
    };
    let x = if x.is_finite() {
        x.clamp(0.0, 1.0)
    } else {
        0.0
    };
    let y = if y.is_finite() {
        y.clamp(0.0, 1.0)
    } else {
        0.0
    };
    (
        (a.x as f32 + x * a.en.saturating_sub(1) as f32) / ekran_en.saturating_sub(1).max(1) as f32,
        (a.y as f32 + y * a.boy.saturating_sub(1) as f32)
            / ekran_boy.saturating_sub(1).max(1) as f32,
    )
}

struct GeriYukle(Option<Box<dyn FnOnce() + Send>>);
impl Drop for GeriYukle {
    fn drop(&mut self) {
        if let Some(geri) = self.0.take() {
            geri();
        }
    }
}

pub struct TerminalOturumu {
    #[cfg(windows)]
    id: u64,
    #[cfg(windows)]
    pid: u32,
    _geri: GeriYukle,
}

// HWND(-1) is a pseudo-handle and can never identify a listed window.
pub const YENI_TERMINAL: u64 = u64::MAX;

pub fn yeni_terminal() -> Result<u64> {
    #[cfg(windows)]
    { win::yeni_terminal() }
    #[cfg(not(windows))]
    { anyhow::bail!("Terminal için Windows bilgisayar seç.") }
}

pub fn listele() -> Result<Vec<Pencere>> {
    #[cfg(windows)]
    {
        win::listele()
    }
    #[cfg(not(windows))]
    {
        anyhow::bail!("Terminal modu bu cihazda desteklenmiyor. Windows bilgisayar seç.")
    }
}

pub fn ekran_alani() -> Result<Alan> {
    #[cfg(windows)]
    {
        let (ekran, _) = win::monitor()?;
        Ok(Alan {
            x: 0,
            y: 0,
            ..ekran
        })
    }
    #[cfg(not(windows))]
    {
        anyhow::bail!("Terminal modu bu cihazda desteklenmiyor. Windows bilgisayar seç.")
    }
}

impl TerminalOturumu {
    /// Klavye/pano girdisi yalnız seçilen terminal gerçekten öndeyken gönderilir.
    pub fn odakla(&self) -> Result<()> {
        #[cfg(windows)]
        {
            win::odakla(self.id, self.pid)
        }
        #[cfg(not(windows))]
        {
            anyhow::bail!("Terminal modu bu cihazda desteklenmiyor. Windows bilgisayar seç.")
        }
    }

    pub fn ac(id: u64, en: u32, boy: u32) -> Result<Self> {
        #[cfg(windows)]
        {
            win::ac(id, en, boy)
        }
        #[cfg(not(windows))]
        {
            let _ = (id, en, boy);
            anyhow::bail!("Terminal modu bu cihazda desteklenmiyor. Windows bilgisayar seç.")
        }
    }

    pub fn hedef(&self) -> (u64, u32) {
        #[cfg(windows)]
        {
            (self.id, self.pid)
        }
        #[cfg(not(windows))]
        {
            (0, 0)
        }
    }

    /// Yakalama iş parçacığı yüzeyi yalnız aynı seçim nesli boyunca kullanır.
    pub fn yuzey(&self, kaynak: &mut Option<Box<dyn crate::platform::Yakalayici>>) -> Result<(Goruntu, Alan)> {
        let (id, pid) = self.hedef();
        Self::yuzey_hedefi_zamanli(id, pid, kaynak).map(|(g, a, _)| (g, a))
    }

    /// Kilit tutmadan kullanılabilen zaman damgalı pencere yüzeyi yakalaması.
    pub(crate) fn yuzey_hedefi_zamanli(
        id: u64,
        pid: u32,
        kaynak: &mut Option<Box<dyn crate::platform::Yakalayici>>,
    ) -> Result<(Goruntu, Alan, u64)> {
        #[cfg(windows)]
        {
            let pencere = windows_capture::window::Window::from_raw_hwnd(id as usize as _);
            ensure!(pencere.process_id()? == pid, "Terminal kapanmış, yeniden seç.");
            let _ = win::alan(id)?;
            if kaynak.is_none() {
                *kaynak = Some(Box::new(crate::platform::masaustu::WgcYakalayici::pencere(id)?));
            }
            let (mut kare, mut yakalama_ms) = kaynak.as_mut().unwrap().yakala_zamanli()?;
            let mut alan = win::alan(id)?;
            let mut cerceve = win::cerceve(id)?;
            if cerceve.en != kare.genislik || cerceve.boy != kare.yukseklik {
                std::thread::sleep(std::time::Duration::from_millis(35));
                (kare, yakalama_ms) = kaynak.as_mut().unwrap().yakala_zamanli()?;
                alan = win::alan(id)?;
                cerceve = win::cerceve(id)?;
            }
            ensure!(pencere.process_id()? == pid, "Terminal kapanmış, yeniden seç.");
            let kirpilmis = yuzey_kirp(&kare, cerceve, alan)?;
            Ok((kirpilmis, alan, yakalama_ms))
        }
        #[cfg(not(windows))]
        {
            let _ = (id, pid, kaynak);
            anyhow::bail!("Terminal için Windows bilgisayar seç.")
        }
    }

    pub fn alan(&self) -> Result<Alan> {
        #[cfg(windows)]
        {
            win::alan(self.id)
        }
        #[cfg(not(windows))]
        {
            anyhow::bail!("Terminal modu bu cihazda desteklenmiyor. Windows bilgisayar seç.")
        }
    }
}
pub(crate) fn yuzey_kirp(kare: &Goruntu, cerceve: Alan, alan: Alan) -> Result<Goruntu> {
    ensure!(
        cerceve.en == kare.genislik && cerceve.boy == kare.yukseklik,
        "Terminal boyutu değişti, yeniden seç."
    );
    let yerel = Alan {
        x: alan.x - cerceve.x,
        y: alan.y - cerceve.y,
        ..alan
    };
    ensure!(
        kesisim(yerel, kare.genislik, kare.yukseklik).ok() == Some(yerel),
        "Terminal görünmüyor, yeniden seç."
    );
    kirp(kare, yerel)
}

#[cfg(windows)]
mod win {
    use super::*;
    use windows_sys::Win32::{
        Foundation::{CloseHandle, HWND, LPARAM, POINT, RECT},
        Graphics::Gdi::{ClientToScreen, GetMonitorInfoW, MonitorFromPoint, MONITORINFO, MONITOR_DEFAULTTOPRIMARY},
        System::Threading::{
            AttachThreadInput, GetCurrentThreadId, OpenProcess, QueryFullProcessImageNameW,
            PROCESS_QUERY_LIMITED_INFORMATION,
        },
        UI::{
            HiDpi::{SetThreadDpiAwarenessContext, DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2},
            WindowsAndMessaging::*,
        },
    };

    // A thread-local scope keeps all geometry in physical pixels without changing other threads.
    struct Dpi(isize);
    impl Dpi {
        fn new() -> Self {
            Self(
                unsafe { SetThreadDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2) }
                    as isize,
            )
        }
    }
    impl Drop for Dpi {
        fn drop(&mut self) {
            if self.0 != 0 {
                unsafe {
                    SetThreadDpiAwarenessContext(self.0 as _);
                }
            }
        }
    }

    pub(super) fn monitor() -> Result<(Alan, Alan)> {
        let _dpi = Dpi::new();
        unsafe {
            let m = MonitorFromPoint(POINT { x: 0, y: 0 }, MONITOR_DEFAULTTOPRIMARY);
            let mut info: MONITORINFO = std::mem::zeroed();
            info.cbSize = std::mem::size_of::<MONITORINFO>() as u32;
            ensure!(
                GetMonitorInfoW(m, &mut info) != 0,
                "Ekran alınamadı. Yeniden dene."
            );
            Ok((rect(info.rcMonitor), rect(info.rcWork)))
        }
    }

    fn rect(r: RECT) -> Alan {
        Alan {
            x: r.left,
            y: r.top,
            en: (r.right - r.left).max(0) as u32,
            boy: (r.bottom - r.top).max(0) as u32,
        }
    }

    unsafe fn islem_adi(hwnd: HWND) -> String {
        let mut pid = 0;
        GetWindowThreadProcessId(hwnd, &mut pid);
        let p = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, 0, pid);
        if p.is_null() {
            return String::new();
        }
        let mut buf = vec![0u16; 32768];
        let mut len = buf.len() as u32;
        let sonuc = QueryFullProcessImageNameW(p, 0, buf.as_mut_ptr(), &mut len);
        CloseHandle(p);
        if sonuc == 0 {
            String::new()
        } else {
            String::from_utf16_lossy(&buf[..len as usize])
        }
    }

    unsafe extern "system" fn pencere(hwnd: HWND, data: LPARAM) -> i32 {
        if IsWindowVisible(hwnd) == 0 || !GetWindow(hwnd, GW_OWNER).is_null() {
            return 1;
        }
        let mut pid = 0;
        GetWindowThreadProcessId(hwnd, &mut pid);
        if pid == std::process::id() {
            return 1; // AfuDesk'in kendi penceresi
        }
        let len = GetWindowTextLengthW(hwnd).clamp(0, 32767) as usize;
        if len == 0 {
            return 1;
        }
        let mut baslik = vec![0u16; len + 1];
        let n = GetWindowTextW(hwnd, baslik.as_mut_ptr(), baslik.len() as i32);
        let baslik = String::from_utf16_lossy(&baslik[..n.max(0) as usize]);
        let baslik_kirpik = baslik.trim();
        if baslik_kirpik.is_empty() {
            return 1;
        }

        let mut sinif = [0u16; 256];
        let n = GetClassNameW(hwnd, sinif.as_mut_ptr(), sinif.len() as i32);
        let sinif_str = String::from_utf16_lossy(&sinif[..n.max(0) as usize]);
        let islem = islem_adi(hwnd);

        // Sistem / Shell sınıflarını filtrele
        if sinif_str.eq_ignore_ascii_case("Progman")
            || sinif_str.eq_ignore_ascii_case("WorkerW")
            || sinif_str.eq_ignore_ascii_case("Shell_TrayWnd")
            || sinif_str.eq_ignore_ascii_case("Shell_SecondaryTrayWnd")
        {
            return 1;
        }
        if sinif_str.eq_ignore_ascii_case("Windows.UI.Core.CoreWindow")
            && (baslik_kirpik == "Search"
                || baslik_kirpik == "Başlat"
                || baslik_kirpik == "Start"
                || baslik_kirpik == "Program Manager"
                || baslik_kirpik == "Task View"
                || baslik_kirpik == "Windows Shell Experience Host")
        {
            return 1;
        }

        let ex = GetWindowLongW(hwnd, GWL_EXSTYLE) as u32;
        if (ex & WS_EX_TOOLWINDOW) != 0 {
            return 1;
        }

        let mut r: RECT = std::mem::zeroed();
        if GetWindowRect(hwnd, &mut r) != 0 {
            if (r.right - r.left) <= 10 || (r.bottom - r.top) <= 10 {
                return 1;
            }
        }

        let liste = &mut *(data as *mut Vec<Pencere>);
        if let Some(terminal_adi) = siniflandir(&sinif_str, &islem) {
            liste.push(Pencere {
                id: hwnd as usize as u64,
                baslik: if baslik_kirpik.is_empty() {
                    terminal_adi.into()
                } else {
                    baslik
                },
                uygulama: terminal_adi.into(),
                tur: "terminal".into(),
            });
        } else {
            let app_name = uygulama_adi(&islem);
            liste.push(Pencere {
                id: hwnd as usize as u64,
                baslik,
                uygulama: app_name,
                tur: "pencere".into(),
            });
        }
        1
    }

    fn powershell_baslat(baslik: &str) -> Result<()> {
        use std::{os::windows::ffi::OsStrExt, ptr};
        use windows_sys::Win32::System::Threading::{
            CreateProcessW, CREATE_NEW_CONSOLE, PROCESS_INFORMATION, STARTUPINFOW,
        };
        let sistem = std::env::var_os("SystemRoot")
            .ok_or_else(|| anyhow::anyhow!("PowerShell açılamadı. Yeniden dene."))?;
        let ps = std::path::PathBuf::from(sistem).join(r"System32\WindowsPowerShell\v1.0\powershell.exe");
        let exe: Vec<u16> = ps.as_os_str().encode_wide().chain(Some(0)).collect();
        let mut ad: Vec<u16> = baslik.encode_utf16().chain(Some(0)).collect();
        let mut komut: Vec<u16> = format!(
            r#"powershell.exe -NoLogo -NoExit -Command "$Host.UI.RawUI.WindowTitle = '{}'""#, baslik
        ).encode_utf16().chain(Some(0)).collect();
        unsafe {
            let mut ayar: STARTUPINFOW = std::mem::zeroed();
            ayar.cb = std::mem::size_of::<STARTUPINFOW>() as u32;
            ayar.lpTitle = ad.as_mut_ptr();
            let mut islem: PROCESS_INFORMATION = std::mem::zeroed();
            // Give the new console its own input/output, even if the host uses pipes.
            ensure!(CreateProcessW(exe.as_ptr(), komut.as_mut_ptr(), ptr::null(), ptr::null(),
                0, CREATE_NEW_CONSOLE, ptr::null(), ptr::null(), &ayar, &mut islem) != 0,
                "PowerShell açılamadı. Yeniden dene.");
            CloseHandle(islem.hThread);
            CloseHandle(islem.hProcess);
        }
        Ok(())
    }

    pub(super) fn yeni_terminal() -> Result<u64> {
        use std::{process::Command, time::{Duration, Instant}};

        let baslik = format!("AfuDesk-{:032x}", rand::random::<u128>());
        let wt = std::env::var_os("LOCALAPPDATA")
            .map(|p| std::path::PathBuf::from(p).join(r"Microsoft\WindowsApps\wt.exe"));
        let basladi = wt.is_some_and(|wt| Command::new(wt)
            .args(["-w", "new", "--focus", "new-tab", "--title", &baslik, "--suppressApplicationTitle"])
            .spawn().is_ok());
        if !basladi {
            powershell_baslat(&baslik)?;
        }
        let son = Instant::now() + Duration::from_secs(5);
        loop {
            if let Some(p) = listele()?.into_iter()
                .find(|p| p.tur == "terminal" && p.baslik.contains(&baslik)) {
                return Ok(p.id);
            }
            ensure!(Instant::now() < son, "Terminal görünmedi. Yeniden dene.");
            std::thread::sleep(Duration::from_millis(80));
        }
    }

    pub(super) fn listele() -> Result<Vec<Pencere>> {
        let mut liste: Vec<Pencere> = Vec::new();
        ensure!(
            unsafe { EnumWindows(Some(pencere), &mut liste as *mut _ as LPARAM) } != 0,
            "Pencereler alınamadı. Yeniden dene."
        );
        liste.sort_by(|a, b| {
            let a_term = a.tur == "terminal";
            let b_term = b.tur == "terminal";
            match (a_term, b_term) {
                (true, false) => std::cmp::Ordering::Less,
                (false, true) => std::cmp::Ordering::Greater,
                _ => a.uygulama.cmp(&b.uygulama).then_with(|| a.baslik.cmp(&b.baslik)),
            }
        });
        Ok(liste)
    }

    pub(super) fn ac(id: u64, en: u32, boy: u32) -> Result<TerminalOturumu> {
        ensure!(
            listele()?.iter().any(|p| p.id == id),
            "Pencere kapanmış. Başka bir pencere veya terminal seç."
        );
        let _dpi = Dpi::new();
        let (_, calisma) = monitor()?;
        let hedef = dik_alan(calisma, en, boy)?;
        let hwnd = id as usize as HWND;
        unsafe {
            let mut pid = 0;
            GetWindowThreadProcessId(hwnd, &mut pid);
            let mut onceki: WINDOWPLACEMENT = std::mem::zeroed();
            onceki.length = std::mem::size_of::<WINDOWPLACEMENT>() as u32;
            ensure!(
                GetWindowPlacement(hwnd, &mut onceki) != 0,
                "Terminal alınamadı. Yeniden seç."
            );
            // Install before the first mutation: even SetWindowPos failures restore placement.
            let geri = GeriYukle(Some(Box::new(move || {
                let _dpi = Dpi::new();
                let h = id as usize as HWND;
                let mut simdiki_pid = 0;
                GetWindowThreadProcessId(h, &mut simdiki_pid);
                if IsWindow(h) != 0 && simdiki_pid == pid {
                    SetWindowPlacement(h, &onceki);
                }
            })));
            ShowWindow(hwnd, SW_RESTORE);
            ensure!(
                SetWindowPos(
                    hwnd,
                    HWND_TOP,
                    hedef.x,
                    hedef.y,
                    hedef.en as i32,
                    hedef.boy as i32,
                    SWP_SHOWWINDOW
                ) != 0,
                "Terminal açılamadı. Yeniden seç."
            );
            let oturum = TerminalOturumu {
                id,
                pid,
                _geri: geri,
            };
            oturum.odakla()?;
            oturum.alan()?;
            Ok(oturum)
        }
    }

    pub(super) fn odakla(id: u64, pid: u32) -> Result<()> {
        let hwnd = id as usize as HWND;
        unsafe {
            let mut simdiki_pid = 0;
            GetWindowThreadProcessId(hwnd, &mut simdiki_pid);
            ensure!(
                IsWindow(hwnd) != 0
                    && IsWindowVisible(hwnd) != 0
                    && IsIconic(hwnd) == 0
                    && simdiki_pid == pid,
                "Terminal görünmüyor. Yeniden aç."
            );
            if GetForegroundWindow() != hwnd {
                SetForegroundWindow(hwnd);
            }
            if GetForegroundWindow() != hwnd {
                // Windows ön plan kilidi: yalnız bu deneme boyunca girdi kuyruklarını bağla.
                // Pencerenin konumunu, boyutunu veya küçültülmüş durumunu değiştirme.
                let simdiki = GetCurrentThreadId();
                let on = GetWindowThreadProcessId(GetForegroundWindow(), std::ptr::null_mut());
                let hedef = GetWindowThreadProcessId(hwnd, std::ptr::null_mut());
                let on_bagli = on != 0 && on != simdiki
                    && AttachThreadInput(simdiki, on, 1) != 0;
                let hedef_bagli = hedef != 0 && hedef != simdiki && hedef != on
                    && AttachThreadInput(simdiki, hedef, 1) != 0;
                SetForegroundWindow(hwnd);
                if hedef_bagli {
                    AttachThreadInput(simdiki, hedef, 0);
                }
                if on_bagli {
                    AttachThreadInput(simdiki, on, 0);
                }
            }
            ensure!(
                GetForegroundWindow() == hwnd,
                "Terminal öne getirilemedi. Bilgisayarda terminali seçip yeniden dene."
            );
        }
        Ok(())
    }

    pub(super) fn cerceve(id: u64) -> Result<Alan> {
        #[link(name = "dwmapi")]
        unsafe extern "system" {
            fn DwmGetWindowAttribute(hwnd: HWND, attribute: u32, value: *mut RECT, size: u32) -> i32;
        }
        let _dpi = Dpi::new();
        let (ekran, _) = monitor()?;
        let mut r: RECT = unsafe { std::mem::zeroed() };
        // DWMWA_EXTENDED_FRAME_BOUNDS: WGC'nin yakaladığı görünür çerçeve.
        ensure!(unsafe { DwmGetWindowAttribute(id as usize as HWND, 9, &mut r,
            std::mem::size_of::<RECT>() as u32) } >= 0, "Terminal görüntülenemedi, yeniden seç.");
        Ok(Alan { x: r.left - ekran.x, y: r.top - ekran.y, ..rect(r) })
    }

    pub(super) fn alan(id: u64) -> Result<Alan> {
        let _dpi = Dpi::new();
        let hwnd = id as usize as HWND;
        let (ekran, _) = monitor()?;
        unsafe {
            ensure!(
                IsWindow(hwnd) != 0 && IsWindowVisible(hwnd) != 0 && IsIconic(hwnd) == 0,
                "Terminal görünmüyor. Yeniden aç."
            );
            let mut r: RECT = std::mem::zeroed();
            let mut konum = POINT { x: 0, y: 0 };
            ensure!(
                GetClientRect(hwnd, &mut r) != 0 && ClientToScreen(hwnd, &mut konum) != 0,
                "Terminal alınamadı. Yeniden seç."
            );
            let mut a = Alan { x: konum.x, y: konum.y, ..rect(r) };
            // Windows Terminal draws its tab strip inside the non-client island.
            let sinif = windows_sys::w!("DRAG_BAR_WINDOW_CLASS");
            let cubuk = FindWindowExW(hwnd, std::ptr::null_mut(), sinif, std::ptr::null());
            if !cubuk.is_null() && IsWindowVisible(cubuk) != 0 && GetWindowRect(cubuk, &mut r) != 0 {
                let kes = (r.bottom - a.y).max(0) as u32;
                if kes < a.boy {
                    a.y += kes as i32;
                    a.boy -= kes;
                }
            }
            kesisim(
                Alan {
                    x: a.x - ekran.x,
                    y: a.y - ekran.y,
                    ..a
                },
                ekran.en,
                ekran.boy,
            )
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn terminal_girdisi_odak_onayindan_once_asla_uygulanmaz() {
        use std::cell::RefCell;
        let sira = RefCell::new(Vec::new());
        assert!(korumali_girdi(true, || {
            sira.borrow_mut().push("odak");
            anyhow::bail!("hedef onde degil")
        }, || { sira.borrow_mut().push("girdi"); Ok(()) }).is_err());
        assert_eq!(*sira.borrow(), ["odak"]);
        sira.borrow_mut().clear();
        korumali_girdi(true, || {
            sira.borrow_mut().push("odak"); Ok(())
        }, || { sira.borrow_mut().push("girdi"); Ok(()) }).unwrap();
        assert_eq!(*sira.borrow(), ["odak", "girdi"]);
        sira.borrow_mut().clear();
        korumali_girdi(false, || panic!("masaustu odagi degismemeli"),
            || { sira.borrow_mut().push("girdi"); Ok(()) }).unwrap();
        assert_eq!(*sira.borrow(), ["girdi"]);
    }

    #[test]
    fn terminal_siniflandirma() {
        assert_eq!(
            siniflandir("CASCADIA_HOSTING_WINDOW_CLASS", ""),
            Some("Windows Terminal")
        );
        assert_eq!(
            siniflandir("ConsoleWindowClass", "powershell.exe"),
            Some("PowerShell")
        );
        assert_eq!(
            siniflandir("ConsoleWindowClass", "conhost.exe"),
            Some("Terminal")
        );
        assert_eq!(
            siniflandir("", "C:\\Apps\\WEZTERM-GUI.EXE"),
            Some("WezTerm")
        );
        assert_eq!(siniflandir("", "alacritty.exe"), Some("Alacritty"));
        assert_eq!(siniflandir("Chrome_WidgetWin_1", "chrome.exe"), None);
    }

    #[test]
    fn uygulama_adi_eslestirme() {
        assert_eq!(uygulama_adi("C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe"), "Google Chrome");
        assert_eq!(uygulama_adi("C:\\Windows\\System32\\notepad.exe"), "Not Defteri");
        assert_eq!(uygulama_adi("code.exe"), "VS Code");
        assert_eq!(uygulama_adi("custom_tool.exe"), "Custom_tool");
    }

    #[test]
    fn dik_boyut_orani_ve_sinirlar() {
        let calisma = Alan {
            x: -120,
            y: 30,
            en: 1920,
            boy: 1040,
        };
        let a = dik_alan(calisma, 1080, 2340).unwrap();
        assert_eq!(a.boy, calisma.boy);
        assert!((a.en as f64 / a.boy as f64 - 1080.0 / 2340.0).abs() < 0.002);
        assert!(a.x >= calisma.x && a.y >= calisma.y);
        assert!(dik_alan(calisma, 0, 200).is_err());
        let a = dik_alan(
            Alan {
                en: 200,
                boy: 1000,
                ..calisma
            },
            900,
            100,
        )
        .unwrap();
        assert!(a.en <= 200 && a.boy <= 900);
    }

    #[test]
    fn kirpma_ve_fare_ayni_ofseti_kullanir() {
        let g = Goruntu {
            genislik: 4,
            yukseklik: 3,
            rgba: (0..48).collect(),
        };
        let alan = Alan {
            x: 1,
            y: 1,
            en: 2,
            boy: 2,
        };
        let k = kirp(&g, alan).unwrap();
        assert_eq!((k.genislik, k.yukseklik), (2, 2));
        assert_eq!(k.rgba, [&g.rgba[20..28], &g.rgba[36..44]].concat());
        assert_eq!(fare_cevir(0.0, 0.0, alan, 4, 3), (1.0 / 3.0, 0.5));
        assert_eq!(fare_cevir(1.0, 1.0, alan, 4, 3), (2.0 / 3.0, 1.0));
        assert_eq!(
            kesisim(
                Alan {
                    x: -1,
                    y: -1,
                    en: 3,
                    boy: 3
                },
                4,
                3
            )
            .unwrap(),
            Alan {
                x: 0,
                y: 0,
                en: 2,
                boy: 2
            }
        );
        assert!(kirp(&g, Alan { x: 9, ..alan }).is_err());
    }

    #[test]
    fn guard_hata_ve_panikte_bir_kez_geri_yukler() {
        use std::sync::{
            atomic::{AtomicUsize, Ordering},
            Arc,
        };
        let sayac = Arc::new(AtomicUsize::new(0));
        let s = sayac.clone();
        let _ = std::panic::catch_unwind(move || {
            let _guard = GeriYukle(Some(Box::new(move || {
                s.fetch_add(1, Ordering::SeqCst);
            })));
            panic!("sahte yakalama hatası");
        });
        assert_eq!(sayac.load(Ordering::SeqCst), 1);
        let s = sayac.clone();
        let sonuc: Result<()> = (|| {
            let _guard = GeriYukle(Some(Box::new(move || {
                s.fetch_add(1, Ordering::SeqCst);
            })));
            anyhow::bail!("sahte kurulum hatası")
        })();
        assert!(sonuc.is_err());
        assert_eq!(sayac.load(Ordering::SeqCst), 2);
    }

    #[test]
    fn sahte_pencere_konum_boyut_ve_kucultulmus_durumuna_doner() {
        use std::sync::{Arc, Mutex};
        #[derive(Clone, Debug, PartialEq)]
        struct SahteYerlesim {
            alan: Alan,
            kucultulmus: bool,
            buyutulmus: bool,
        }
        for (kucultulmus, buyutulmus) in [(false, false), (true, false), (false, true)] {
            let onceki = SahteYerlesim {
                alan: Alan {
                    x: -1800,
                    y: 80,
                    en: 900,
                    boy: 700,
                },
                kucultulmus,
                buyutulmus,
            };
            let pencere = Arc::new(Mutex::new(onceki.clone()));
            {
                let hedef = pencere.clone();
                let kayit = onceki.clone();
                let _guard = GeriYukle(Some(Box::new(move || *hedef.lock().unwrap() = kayit)));
                *pencere.lock().unwrap() = SahteYerlesim {
                    alan: Alan {
                        x: 500,
                        y: 50,
                        en: 450,
                        boy: 980,
                    },
                    kucultulmus: false,
                    buyutulmus: false,
                };
            }
            assert_eq!(*pencere.lock().unwrap(), onceki);
        }
    }
    #[test]
    fn yuzey_kirp_pencere_yuzeyini_istemci_alanina_kirpar_ve_uyusmazlikta_reddeder() {
        let mut rgba = vec![0u8; 6 * 5 * 4];
        for y in 0..5usize {
            for x in 0..6usize {
                let i = (y * 6 + x) * 4;
                rgba[i..i + 4].copy_from_slice(&[x as u8, y as u8, 200, 255]);
            }
        }
        let pencere_yuzeyi = Goruntu { genislik: 6, yukseklik: 5, rgba };
        let cerceve = Alan { x: 100, y: 200, en: 6, boy: 5 };
        let alan = Alan { x: 102, y: 201, en: 3, boy: 2 };
        let kirpilmis = yuzey_kirp(&pencere_yuzeyi, cerceve, alan).unwrap();
        assert_eq!((kirpilmis.genislik, kirpilmis.yukseklik), (3, 2));
        assert_eq!(&kirpilmis.rgba[0..4], &[2, 1, 200, 255]);
        assert_eq!(&kirpilmis.rgba[12..16], &[2, 2, 200, 255]);

        // Çerçeve boyutu yakalanan yüzeyle uyuşmazsa masaüstü ya da bozuk kare dönmez.
        assert_eq!(
            yuzey_kirp(&pencere_yuzeyi, Alan { en: 5, ..cerceve }, alan)
                .err()
                .unwrap()
                .to_string(),
            "Terminal boyutu değişti, yeniden seç."
        );
        // İstemci alanı pencere çerçevesi dışına taşarsa geçici uyumsuzluk döner.
        for tasan in [
            Alan { x: 99, ..alan },
            Alan { x: 200, ..alan },
            Alan { en: 10, ..alan },
        ] {
            assert_eq!(
                yuzey_kirp(&pencere_yuzeyi, cerceve, tasan)
                    .err()
                    .unwrap()
                    .to_string(),
                "Terminal görünmüyor, yeniden seç."
            );
        }
    }

    #[cfg(windows)]
    #[test]
    fn gecersiz_pencere_yuzeyi_hata_doner() {
        let mut kaynak = None;
        assert!(TerminalOturumu::yuzey_hedefi_zamanli(0, 1, &mut kaynak).is_err());
        assert!(kaynak.is_none());
    }
}

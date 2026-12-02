//! Platforma bağlı parçalar: ekran yakalama, girdi enjeksiyonu ve pano.
//! Testler sahte uygulamaları kullanır; gerçek uygulamalar masaüstünde xcap + enigo + arboard.
use crate::{goruntu::Goruntu, pano::Pano, protokol::Girdi};
use anyhow::Result;

/// Send değil: bazı platform tutamaçları iş parçacığına bağlıdır; yakalayıcı
/// kullanılacağı iş parçacığında oluşturulur.
pub trait Yakalayici {
    fn yakala(&mut self) -> Result<Goruntu>;

    /// Kareyle aynı ana ait host Unix zamanı (ms); yakalayıcılar bunu yakalama anında örtebilir.
    fn yakala_zamanli(&mut self) -> Result<(Goruntu, u64)> {
        let goruntu = self.yakala()?;
        let yakalama_ms = unix_ms();
        Ok((goruntu, yakalama_ms))
    }
}

fn unix_ms() -> u64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .unwrap_or_default()
        .as_millis()
        .min(u64::MAX as u128) as u64
}

pub trait Enjektor: Send {
    fn uygula(&mut self, g: &Girdi) -> Result<()>;
}

/// Her oturum için yeni yakalayıcı/enjektör üretir (ikisi de iş parçacığına bağlı olabilir).
pub trait Fabrika: Send + Sync {
    /// Sahte/headless fabrikalar hiçbir gerçek pencereye erişmez.
    fn terminal_destegi(&self) -> bool {
        false
    }
    fn yakalayici(&self) -> Result<Box<dyn Yakalayici>>;
    fn enjektor(&self) -> Result<Box<dyn Enjektor>>;
    fn pano(&self) -> Result<Box<dyn Pano>>;
    fn kol_surucusu(&self) -> Result<Box<dyn crate::sanal_kol::KolSurucusu>>;
}

#[cfg(not(target_os = "android"))]
pub mod masaustu {
    use super::*;
    use enigo::{Axis, Button, Coordinate, Direction, Enigo, Key, Keyboard, Mouse, Settings};

    pub struct Gercek;

    impl Fabrika for Gercek {
        fn terminal_destegi(&self) -> bool {
            cfg!(windows)
        }
        fn yakalayici(&self) -> Result<Box<dyn Yakalayici>> {
            #[cfg(windows)]
            if let Ok(mut yakalayici) = WgcYakalayici::new() {
                if yakalayici.yakala().is_ok() {
                    return Ok(Box::new(yakalayici));
                }
            }
            Ok(Box::new(XcapYakalayici::new()?))
        }
        fn enjektor(&self) -> Result<Box<dyn Enjektor>> {
            Ok(Box::new(EnigoEnjektor::new()?))
        }
        fn pano(&self) -> Result<Box<dyn Pano>> {
            Ok(Box::new(crate::pano::ArboardPano::new()?))
        }
        fn kol_surucusu(&self) -> Result<Box<dyn crate::sanal_kol::KolSurucusu>> {
            Ok(Box::new(crate::sanal_kol::ViGEmSurucusu::yeni()?))
        }
    }

    #[cfg(windows)]
    pub struct WgcYakalayici {
        ortak: std::sync::Arc<WgcOrtak>,
        kontrol: Option<windows_capture::capture::CaptureControl<WgcIsleyici, WgcHata>>,
        /// Son tüketilen kare: ekran değişmediğinde WGC yeni kare vermez, bu yeniden kullanılır.
        son: Option<Goruntu>,
        pencere: bool,
        /// WGC oturumu kapanınca (kilit ekranı, ekran değişimi) yakalama xcap'e düşer.
        yedek: Option<XcapYakalayici>,
    }

    /// WGC iş parçacığıyla paylaşılan durum: en yeni kare ve kapanış bayrağı.
    #[cfg(windows)]
    pub struct WgcOrtak {
        kare: std::sync::Mutex<Option<(Goruntu, u64)>>,
        kosul: std::sync::Condvar,
        kapandi: std::sync::atomic::AtomicBool,
    }

    #[cfg(windows)]
    type WgcHata = Box<dyn std::error::Error + Send + Sync>;

    #[cfg(windows)]
    impl Drop for WgcYakalayici {
        fn drop(&mut self) {
            // CaptureControl kendi Drop'unda yakalama iş parçacığını durdurmaz.
            // stop() WM_QUIT gönderip iş parçacığını bekleyerek WGC oturumunu kapatır.
            if let Some(kontrol) = self.kontrol.take() {
                if let Err(hata) = kontrol.stop() {
                    log::warn!("Ekran yakalama durdurulamadı: {hata}");
                }
            }
        }
    }

    #[cfg(windows)]
    struct WgcIsleyici {
        ortak: std::sync::Arc<WgcOrtak>,
    }

    #[cfg(windows)]
    impl windows_capture::capture::GraphicsCaptureApiHandler for WgcIsleyici {
        type Flags = std::sync::Arc<WgcOrtak>;
        type Error = WgcHata;

        fn new(
            ctx: windows_capture::capture::Context<Self::Flags>,
        ) -> std::result::Result<Self, Self::Error> {
            Ok(Self { ortak: ctx.flags })
        }

        fn on_frame_arrived(
            &mut self,
            frame: &mut windows_capture::frame::Frame,
            _kontrol: windows_capture::graphics_capture_api::InternalCaptureControl,
        ) -> std::result::Result<(), Self::Error> {
            let genislik = frame.width();
            let yukseklik = frame.height();
            let yakalama_ms = unix_ms();
            let tampon = frame.buffer()?;
            let mut duz = Vec::new();
            let piksel = tampon.as_nopadding_buffer(&mut duz).to_vec();
            *self.ortak.kare.lock().unwrap_or_else(|e| e.into_inner()) = Some((
                Goruntu {
                    genislik,
                    yukseklik,
                    rgba: piksel,
                },
                yakalama_ms,
            ));
            self.ortak.kosul.notify_all();
            Ok(())
        }

        fn on_closed(&mut self) -> std::result::Result<(), Self::Error> {
            {
                let _kare = self.ortak.kare.lock().unwrap_or_else(|e| e.into_inner());
                self.ortak
                    .kapandi
                    .store(true, std::sync::atomic::Ordering::SeqCst);
            }
            self.ortak.kosul.notify_all();
            Ok(())
        }
    }

    #[cfg(windows)]
    impl WgcYakalayici {
        pub fn new() -> Result<Self> {
            Self::baslat(windows_capture::monitor::Monitor::primary()?, false)
        }

        pub fn pencere(id: u64) -> Result<Self> {
            Self::baslat(windows_capture::window::Window::from_raw_hwnd(id as usize as _), true)
        }

        fn baslat<T>(hedef: T, pencere: bool) -> Result<Self>
        where T: TryInto<windows_capture::settings::GraphicsCaptureItemType> + Send + 'static {
            use windows_capture::{
                capture::GraphicsCaptureApiHandler,
                settings::{
                    ColorFormat, CursorCaptureSettings, DirtyRegionSettings, DrawBorderSettings,
                    MinimumUpdateIntervalSettings, SecondaryWindowSettings, Settings,
                },
            };
            let ortak = std::sync::Arc::new(WgcOrtak {
                kare: std::sync::Mutex::new(None),
                kosul: std::sync::Condvar::new(),
                kapandi: std::sync::atomic::AtomicBool::new(false),
            });
            let ayarlar = Settings::new(
                hedef,
                CursorCaptureSettings::Default,
                DrawBorderSettings::Default,
                SecondaryWindowSettings::Default,
                MinimumUpdateIntervalSettings::Default,
                DirtyRegionSettings::Default,
                ColorFormat::Rgba8,
                ortak.clone(),
            );
            let kontrol = WgcIsleyici::start_free_threaded(ayarlar)?;
            Ok(Self {
                ortak,
                pencere,
                kontrol: Some(kontrol),
                son: None,
                yedek: None,
            })
        }
    }

    #[cfg(windows)]
    impl Yakalayici for WgcYakalayici {
        fn yakala(&mut self) -> Result<Goruntu> {
            self.yakala_zamanli().map(|(goruntu, _)| goruntu)
        }

        fn yakala_zamanli(&mut self) -> Result<(Goruntu, u64)> {
            if let Some(yedek) = self.yedek.as_mut() {
                if let Ok(sonuc) = yedek.yakala_zamanli() {
                    return Ok(sonuc);
                }
                self.yedek = None;
            }
            // İlk kare için WGC'ye süre tanı; sonrasında kısa bekle (değişmeyen ekran yeni kare vermez).
            let bekleme = std::time::Duration::from_millis(if self.son.is_none() { 500 } else { 50 });
            let ortak = &*self.ortak;
            let (yeni, kapandi) = {
                let kare = ortak.kare.lock().unwrap_or_else(|e| e.into_inner());
                let (mut kare, _) = ortak
                    .kosul
                    .wait_timeout_while(kare, bekleme, |v| {
                        v.is_none() && !ortak.kapandi.load(std::sync::atomic::Ordering::SeqCst)
                    })
                    .unwrap_or_else(|e| e.into_inner());
                (
                    kare.take(),
                    ortak.kapandi.load(std::sync::atomic::Ordering::SeqCst),
                )
            };
            let bitti = kapandi || self.kontrol.as_ref().is_none_or(|k| k.is_finished());
            if bitti && self.pencere { anyhow::bail!("Terminal görüntülenemedi, yeniden seç."); }
            if bitti {
                log::warn!("WGC yakalama kapandı; xcap yakalamaya geçiliyor.");
                self.son = None;
                if let Some(kontrol) = self.kontrol.take() {
                    if let Err(hata) = kontrol.stop() {
                        log::warn!("WGC durdurma sırasında hata: {hata}");
                    }
                }
                let mut yedek = XcapYakalayici::new()?;
                let sonuc = yedek.yakala_zamanli()?;
                self.yedek = Some(yedek);
                return Ok(sonuc);
            }
            if let Some((goruntu, yakalama_ms)) = yeni {
                self.son = Some(goruntu.clone());
                return Ok((goruntu, yakalama_ms));
            }
            match &self.son {
                // Ekran değişmedi: son kare hâlâ güncel görüntüdür.
                Some(goruntu) => Ok((goruntu.clone(), unix_ms())),
                None => anyhow::bail!("WGC ilk kareyi 500 ms içinde vermedi"),
            }
        }
    }

    pub struct XcapYakalayici {
        ekran: xcap::Monitor,
    }

    impl XcapYakalayici {
        pub fn new() -> Result<Self> {
            let ekranlar = xcap::Monitor::all()?;
            let birincil = ekranlar
                .iter()
                .find(|m| m.is_primary().unwrap_or(false))
                .cloned()
                .or_else(|| ekranlar.first().cloned())
                .ok_or_else(|| anyhow::anyhow!("Ekran bulunamadı."))?;
            Ok(Self { ekran: birincil })
        }
    }

    impl Yakalayici for XcapYakalayici {
        fn yakala(&mut self) -> Result<Goruntu> {
            let r = self.ekran.capture_image()?;
            Ok(Goruntu {
                genislik: r.width(),
                yukseklik: r.height(),
                rgba: r.into_raw(),
            })
        }
    }

    pub struct EnigoEnjektor {
        e: Enigo,
        boyut: (i32, i32),
        mikrofon: crate::sanal_mikrofon::Mikrofon,
        #[cfg(windows)]
        numpad_enter_basili: bool,
    }

    impl EnigoEnjektor {
        pub fn new() -> Result<Self> {
            let e = Enigo::new(&Settings::default())?;
            let boyut = e.main_display()?;
            Ok(Self {
                e,
                boyut,
                mikrofon: Default::default(),
                #[cfg(windows)]
                numpad_enter_basili: false,
            })
        }
    }

    /// USB HID usage -> Windows VK; ad yalnız yedektir.
    pub fn hid_vk(hid: u32) -> Option<u16> {
        let usage = hid & 0xffff;
        if hid >> 16 == 0x0c {
            return Some(match usage {
                0xb5 => 0xb0,
                0xb6 => 0xb1,
                0xb7 => 0xb2,
                0xcd => 0xb3,
                0xe2 => 0xad,
                0xe9 => 0xaf,
                0xea => 0xae,
                _ => return None,
            });
        }
        if hid >> 16 != 0x07 {
            return None;
        }
        Some(match usage {
            0x04..=0x1d => (0x41 + usage - 0x04) as u16,
            0x1e..=0x26 => (0x31 + usage - 0x1e) as u16,
            0x3a..=0x45 => (0x70 + usage - 0x3a) as u16,
            0x59..=0x61 => (0x61 + usage - 0x59) as u16,
            0x68..=0x73 => (0x7c + usage - 0x68) as u16,
            0x27 => 0x30,
            0x28 => 0x0d,
            0x29 => 0x1b,
            0x2a => 0x08,
            0x2b => 0x09,
            0x2c => 0x20,
            0x2d => 0xbd,
            0x2e => 0xbb,
            0x2f => 0xdb,
            0x30 => 0xdd,
            0x31 => 0xdc,
            0x32 => 0xdc,
            0x33 => 0xba,
            0x34 => 0xde,
            0x35 => 0xc0,
            0x36 => 0xbc,
            0x37 => 0xbe,
            0x38 => 0xbf,
            0x39 => 0x14,
            0x46 => 0x2c,
            0x47 => 0x91,
            0x48 => 0x13,
            0x49 => 0x2d,
            0x4a => 0x24,
            0x4b => 0x21,
            0x4c => 0x2e,
            0x4d => 0x23,
            0x4e => 0x22,
            0x4f => 0x27,
            0x50 => 0x25,
            0x51 => 0x28,
            0x52 => 0x26,
            0x53 => 0x90,
            0x54 => 0x6f,
            0x55 => 0x6a,
            0x56 => 0x6d,
            0x57 => 0x6b,
            0x58 => 0x0d,
            0x62 => 0x60,
            0x63 => 0x6e,
            0x64 => 0xe2,
            0x65 => 0x5d,
            0x7f => 0xad,
            0x80 => 0xaf,
            0x81 => 0xae,
            0x85 => 0x6c,
            0xe0 => 0xa2,
            0xe1 => 0xa0,
            0xe2 => 0xa4,
            0xe3 => 0x5b,
            0xe4 => 0xa3,
            0xe5 => 0xa1,
            0xe6 => 0xa5,
            0xe7 => 0x5c,
            _ => return None,
        })
    }

    // Enigo 0.6.1 numpad Enter için EXTENDEDKEY koymuyor; VK_RETURN
    // ana Enter ile aynı olduğundan bu kullanım ayrı SendInput yolundan geçer.
    #[cfg(windows)]
    mod numpad_enter {
        #[repr(C)]
        #[derive(Clone, Copy)]
        struct KeyboardInput {
            vk: u16,
            scan: u16,
            flags: u32,
            time: u32,
            extra: usize,
        }
        #[repr(C)]
        #[derive(Clone, Copy)]
        struct MouseInput {
            x: i32,
            y: i32,
            data: u32,
            flags: u32,
            time: u32,
            extra: usize,
        }
        #[repr(C)]
        union InputData {
            keyboard: KeyboardInput,
            mouse: MouseInput,
        }
        #[repr(C)]
        struct Input {
            kind: u32,
            data: InputData,
        }
        #[link(name = "user32")]
        extern "system" {
            fn SendInput(count: u32, inputs: *const Input, size: i32) -> u32;
        }

        pub fn send(pressed: bool) -> anyhow::Result<()> {
            // Sıfırla: INPUT union padding baytları da başlatılır.
            let mut input: Input = unsafe { std::mem::zeroed() };
            input.kind = 1;
            input.data.keyboard = KeyboardInput {
                vk: 0x0d,
                scan: 0x1c,
                flags: 0x0001 | if pressed { 0 } else { 0x0002 },
                time: 0,
                extra: 0,
            };
            // repr(C) Win32 INPUT ABI ile aynı; input çağrı boyunca yaşar.
            let sent = unsafe { SendInput(1, &input, std::mem::size_of::<Input>() as i32) };
            anyhow::ensure!(
                sent == 1,
                "Numpad Enter gönderilemedi: {}",
                std::io::Error::last_os_error()
            );
            Ok(())
        }
        #[cfg(test)]
        #[test]
        fn input_abi_boyutu() {
            assert_eq!(
                std::mem::size_of::<Input>(),
                if cfg!(target_pointer_width = "64") {
                    40
                } else {
                    28
                }
            );
        }
    }

    #[cfg(windows)]
    impl Drop for EnigoEnjektor {
        fn drop(&mut self) {
            if self.numpad_enter_basili {
                let _ = numpad_enter::send(false);
            }
        }
    }

    pub fn tus_coz(ad: &str) -> Option<Key> {
        Some(match ad {
            "Enter" | "NumpadEnter" => Key::Return,
            "Backspace" => Key::Backspace,
            "Tab" => Key::Tab,
            "Escape" => Key::Escape,
            "Space" | " " => Key::Space,
            "Delete" => Key::Delete,
            "Home" => Key::Home,
            "End" => Key::End,
            "PageUp" => Key::PageUp,
            "PageDown" => Key::PageDown,
            "ArrowUp" => Key::UpArrow,
            "ArrowDown" => Key::DownArrow,
            "ArrowLeft" => Key::LeftArrow,
            "ArrowRight" => Key::RightArrow,
            "Shift" => Key::Shift,
            "Ctrl" | "Control" => Key::Control,
            "Alt" => Key::Alt,
            "Meta" | "Win" => Key::Meta,
            "CapsLock" => Key::CapsLock,
            "F1" => Key::F1,
            "F2" => Key::F2,
            "F3" => Key::F3,
            "F4" => Key::F4,
            "F5" => Key::F5,
            "F6" => Key::F6,
            "F7" => Key::F7,
            "F8" => Key::F8,
            "F9" => Key::F9,
            "F10" => Key::F10,
            "F11" => Key::F11,
            "F12" => Key::F12,
            "Insert" => Key::Insert,
            #[cfg(not(target_os = "macos"))]
            "PrintScreen" => Key::PrintScr,
            #[cfg(windows)]
            "ScrollLock" => Key::Scroll,
            #[cfg(all(unix, not(target_os = "macos")))]
            "ScrollLock" => Key::ScrollLock,
            #[cfg(not(target_os = "macos"))]
            "Pause" => Key::Pause,
            "VolumeMute" => Key::VolumeMute,
            "VolumeDown" => Key::VolumeDown,
            "VolumeUp" => Key::VolumeUp,
            "MediaPlayPause" => Key::MediaPlayPause,
            "MediaNextTrack" => Key::MediaNextTrack,
            "MediaPrevTrack" => Key::MediaPrevTrack,
            #[cfg(not(target_os = "macos"))]
            "MediaStop" => Key::MediaStop,
            "F13" => Key::F13,
            "F14" => Key::F14,
            "F15" => Key::F15,
            "F16" => Key::F16,
            "F17" => Key::F17,
            "F18" => Key::F18,
            "F19" => Key::F19,
            "F20" => Key::F20,
            "F21" => Key::F21,
            "F22" => Key::F22,
            "F23" => Key::F23,
            "F24" => Key::F24,

            _ => {
                let mut c = ad.chars();
                let ilk = c.next()?;
                if c.next().is_some() {
                    return None;
                }
                Key::Unicode(ilk.to_lowercase().next()?)
            }
        })
    }

    impl Enjektor for EnigoEnjektor {
        fn uygula(&mut self, g: &Girdi) -> Result<()> {
            match g {
                Girdi::FareKonum { x, y } => {
                    let x = (x.clamp(0.0, 1.0) * (self.boyut.0 - 1) as f32).round() as i32;
                    let y = (y.clamp(0.0, 1.0) * (self.boyut.1 - 1) as f32).round() as i32;
                    self.e.move_mouse(x, y, Coordinate::Abs)?;
                }
                Girdi::FareTus { tus, basili } => {
                    let b = match tus {
                        crate::protokol::FareTusu::Sol => Button::Left,
                        crate::protokol::FareTusu::Sag => Button::Right,
                        crate::protokol::FareTusu::Orta => Button::Middle,
                    };
                    self.e.button(
                        b,
                        if *basili {
                            Direction::Press
                        } else {
                            Direction::Release
                        },
                    )?;
                }
                Girdi::Kaydir { dx, dy } => {
                    if *dy != 0 {
                        self.e.scroll(*dy, Axis::Vertical)?;
                    }
                    if *dx != 0 {
                        self.e.scroll(*dx, Axis::Horizontal)?;
                    }
                }
                Girdi::Tus { hid, ad, basili } => {
                    #[cfg(windows)]
                    if *hid == 0x00070058 || (*hid == 0 && ad == "NumpadEnter") {
                        numpad_enter::send(*basili)?;
                        self.numpad_enter_basili = *basili;
                        return Ok(());
                    }
                    #[cfg(windows)]
                    let key = hid_vk(*hid)
                        .map(|vk| Key::Other(vk as u32))
                        .or_else(|| tus_coz(ad));
                    #[cfg(not(windows))]
                    let key = {
                        let _ = hid;
                        tus_coz(ad)
                    };
                    if let Some(k) = key {
                        self.e.key(
                            k,
                            if *basili {
                                Direction::Press
                            } else {
                                Direction::Release
                            },
                        )?;
                    }
                }
                Girdi::Metin(m) => {
                    if !m.is_empty() {
                        self.e.text(m)?;
                    }
                }
                Girdi::Kol(_) => {}
                Girdi::SesAc | Girdi::Ses(_) | Girdi::SesKapat => self.mikrofon.uygula(g)?,
            }
            Ok(())
        }
    }

    #[cfg(test)]
    mod testler {
        use super::*;

        #[test]
        fn tus_adlari() {
            assert_eq!(tus_coz("Enter"), Some(Key::Return));
            assert_eq!(tus_coz("ş"), Some(Key::Unicode('ş')));
            assert_eq!(tus_coz("A"), Some(Key::Unicode('a')));
            assert_eq!(tus_coz("Ş"), Some(Key::Unicode('ş')));
            assert_eq!(tus_coz("F24"), Some(Key::F24));
            #[cfg(not(target_os = "macos"))]
            assert_eq!(tus_coz("PrintScreen"), Some(Key::PrintScr));
            assert_eq!(tus_coz("ArrowLeft"), Some(Key::LeftArrow));
            assert_eq!(tus_coz("BilinmeyenTus"), None);
            assert_eq!(tus_coz(""), None);
        }

        #[test]
        fn fiziksel_hid_vk() {
            for (hid, vk) in [
                (0x70004, 0x41),
                (0x7001e, 0x31),
                (0x70027, 0x30),
                (0x70062, 0x60),
                (0x70057, 0x6b),
                (0x70068, 0x7c),
                (0x70073, 0x87),
                (0x70046, 0x2c),
                (0x700e4, 0xa3),
                (0x700e6, 0xa5),
                (0x70058, 0x0d),
                (0x70054, 0x6f),
                // Türkçe Q: ş, ğ, ü, ö, ç OEM; ı fiziksel I konumunda.
                (0x70033, 0xba),
                (0x7002f, 0xdb),
                (0x70030, 0xdd),
                (0x70036, 0xbc),
                (0x70037, 0xbe),
                (0x7000c, 0x49),
                (0xc00cd, 0xb3),
                (0xc00e9, 0xaf),
            ] {
                assert_eq!(hid_vk(hid), Some(vk), "HID {hid:x}");
            }
            assert_eq!(hid_vk(0), None);
            assert_eq!(hid_vk(0x80004), None);
            assert_eq!(hid_vk(0x7ffff), None);
        }

        /// Gerçek donanım: bu makinenin birincil ekranı yakalanabilmeli ve
        /// ardışık iki yakalama aynı boyutta olmalı.
        #[test]
        fn gercek_ekran_yakalanir() {
            let mut y = XcapYakalayici::new().expect("ekran bulunamadı");
            let a = y.yakala().expect("yakalama başarısız");
            assert!(
                a.genislik >= 640 && a.yukseklik >= 480,
                "{}x{}",
                a.genislik,
                a.yukseklik
            );
            assert_eq!(a.rgba.len(), (a.genislik * a.yukseklik * 4) as usize);
            let b = y.yakala().unwrap();
            assert_eq!((a.genislik, a.yukseklik), (b.genislik, b.yukseklik));
            // Tamamen siyah değil (yakalama gerçekten piksel döndürüyor).
            assert!(a
                .rgba
                .chunks_exact(4)
                .any(|p| p[0] > 10 || p[1] > 10 || p[2] > 10));
            // Gerçek ekran + kodlayıcı: 1 tam kare üretilebilmeli, süresi ölçülür.
            let t0 = std::time::Instant::now();
            let yayin = crate::goruntu::yayin_boyutu(a.clone());
            let k = crate::goruntu::Kodlayici::new(70)
                .kodla(&yayin)
                .unwrap()
                .unwrap();
            let sure = t0.elapsed();
            let bayt: usize = k.dosemeler.iter().map(|d| d.jpeg.len()).sum();
            eprintln!(
                "ekran {}x{} -> yayın {}x{}, tam kare {} döşeme, {} KB, {:?}",
                a.genislik,
                a.yukseklik,
                yayin.genislik,
                yayin.yukseklik,
                k.dosemeler.len(),
                bayt / 1024,
                sure
            );
        }

        #[cfg(windows)]
        #[test]
        fn gercek_wgc_yakalanir() {
            let mut wgc = WgcYakalayici::new().expect("WGC başlatılamadı");
            let mut xcap = XcapYakalayici::new().expect("xcap ekranı bulamadı");
            // Diğer donanım testleriyle eşzamanlı çalışırken WGC ilk sunumu gecikebilir.
            let son_sure = std::time::Instant::now() + std::time::Duration::from_secs(15);
            loop {
                match wgc.yakala() {
                    Ok(g) => {
                        assert!(g.genislik > 0 && g.yukseklik > 0);
                        break;
                    }
                    Err(e) if std::time::Instant::now() < son_sure => {
                        let _ = e;
                    }
                    Err(e) => panic!("WGC ilk kareyi 15 saniyede vermedi: {e}"),
                }
            }
            let basla = std::time::Instant::now();
            for _ in 0..30 {
                let g = wgc.yakala().expect("WGC kare yakalayamadı");
                assert!(g.genislik > 0 && g.yukseklik > 0);
            }
            let wgc_ms = basla.elapsed().as_secs_f64() * 1000.0 / 30.0;
            let basla = std::time::Instant::now();
            for _ in 0..30 {
                let g = xcap.yakala().expect("xcap kare yakalayamadı");
                assert!(g.genislik > 0 && g.yukseklik > 0);
            }
            let xcap_ms = basla.elapsed().as_secs_f64() * 1000.0 / 30.0;
            eprintln!("WGC ortalama: {wgc_ms:.2} ms/kare; xcap ortalama: {xcap_ms:.2} ms/kare");
        }

        #[cfg(windows)]
        #[test]
        fn wgc_kare_tuketilir_ve_kapanista_xcape_duser() {
            use windows_capture::capture::GraphicsCaptureApiHandler;

            let mut wgc = WgcYakalayici::new().expect("WGC başlatılamadı");
            // Üreticiyi kilitleyip tek kare ver: ikinci bir callback testi geçersiz kılamaz.
            let callback = wgc.kontrol.as_ref().unwrap().callback();
            {
                let _uretici = callback.lock();
                *wgc.ortak.kare.lock().unwrap_or_else(|e| e.into_inner()) = Some((Goruntu {
                    genislik: 1, yukseklik: 1, rgba: vec![7; 4],
                }, 123));
                let (kare, zaman) = wgc.yakala_zamanli().unwrap();
                assert_eq!((kare.rgba, zaman), (vec![7; 4], 123));
                assert!(wgc.ortak.kare.lock().unwrap_or_else(|e| e.into_inner()).is_none());
                assert!(wgc.son.is_some());
            }

            wgc.kontrol
                .as_ref()
                .expect("WGC kontrolü açık olmalı")
                .callback()
                .lock()
                .on_closed()
                .expect("on_closed hatası");

            let (yedek_kare, _) = wgc.yakala_zamanli().expect("kapanışta xcap yedeğine düşmeli");
            assert!(yedek_kare.genislik > 0 && yedek_kare.yukseklik > 0);
            assert!(wgc.yedek.is_some());
            assert!(wgc.kontrol.is_none());
            assert!(wgc.son.is_none());
        }
        #[cfg(windows)]
        #[test]
        fn wgc_pencere_kapanista_xcape_dusmez() {
            use windows_capture::capture::GraphicsCaptureApiHandler;

            let mut wgc = WgcYakalayici::new().expect("WGC başlatılamadı");
            wgc.pencere = true;
            wgc.kontrol
                .as_ref()
                .expect("WGC kontrolü açık olmalı")
                .callback()
                .lock()
                .on_closed()
                .expect("on_closed hatası");
            assert!(wgc.yakala_zamanli().is_err());
            assert!(wgc.yedek.is_none(), "Pencere yakalama kapanınca masaüstüne düşmemeli");
        }

        #[test]
        fn gercek_enjektor_acilir() {
            let e = EnigoEnjektor::new().expect("enigo açılamadı");
            assert!(e.boyut.0 > 0 && e.boyut.1 > 0);
        }
    }
}

/// Testler için: renk değiştiren sahte ekran, girdileri kaydeden enjektör ve bellekte pano.
pub mod sahte {
    use super::*;
    use crate::pano::SahtePano;
    use std::sync::{Arc, Mutex};

    pub struct SahteFabrika {
        pub girdiler: Arc<Mutex<Vec<Girdi>>>,
        pub boyut: (u32, u32),
        /// Host panosu; test içeriği değiştirip yazılanları okuyabilir (klonlar paylaşır).
        pub pano: SahtePano,
        pub kol_durumlari: Arc<Mutex<Vec<crate::protokol::KolDurumu>>>,
        pub kol_titresim: crate::sanal_kol::TitresimKuyrugu,
        pub kol_kaldirilan: Arc<Mutex<Vec<u8>>>,
    }

    impl SahteFabrika {
        pub fn new(g: u32, y: u32) -> Self {
            Self {
                girdiler: Default::default(),
                boyut: (g, y),
                pano: SahtePano::default(),
                kol_durumlari: Default::default(),
                kol_titresim: Default::default(),
                kol_kaldirilan: Default::default(),
            }
        }
    }

    struct SahteEkran {
        boyut: (u32, u32),
        sayac: u32,
    }

    impl Yakalayici for SahteEkran {
        fn yakala(&mut self) -> Result<Goruntu> {
            self.sayac += 1;
            let (g, y) = self.boyut;
            let mut rgba = vec![0u8; (g * y * 4) as usize];
            // Sol üst döşemeye sayaçla değişen bir kare çiz; gerisi sabit gri.
            for (i, p) in rgba.chunks_exact_mut(4).enumerate() {
                let (xx, yy) = (i as u32 % g, i as u32 / g);
                let v = if xx < 32 && yy < 32 {
                    (self.sayac * 40 % 256) as u8
                } else {
                    128
                };
                p.copy_from_slice(&[v, v, v, 255]);
            }
            std::thread::sleep(std::time::Duration::from_millis(20));
            Ok(Goruntu {
                genislik: g,
                yukseklik: y,
                rgba,
            })
        }
    }

    struct KayitEnjektor(Arc<Mutex<Vec<Girdi>>>);

    impl Enjektor for KayitEnjektor {
        fn uygula(&mut self, g: &Girdi) -> Result<()> {
            self.0.lock().unwrap().push(g.clone());
            Ok(())
        }
    }

    impl Fabrika for SahteFabrika {
        fn kol_surucusu(&self) -> Result<Box<dyn crate::sanal_kol::KolSurucusu>> {
            Ok(Box::new(crate::sanal_kol::SahteKolSurucusu::yeni(
                self.kol_durumlari.clone(),
                self.kol_titresim.clone(),
                self.kol_kaldirilan.clone(),
            )))
        }
        fn yakalayici(&self) -> Result<Box<dyn Yakalayici>> {
            Ok(Box::new(SahteEkran {
                boyut: self.boyut,
                sayac: 0,
            }))
        }
        fn enjektor(&self) -> Result<Box<dyn Enjektor>> {
            Ok(Box::new(KayitEnjektor(self.girdiler.clone())))
        }
        fn pano(&self) -> Result<Box<dyn Pano>> {
            Ok(Box::new(self.pano.clone()))
        }
    }
}

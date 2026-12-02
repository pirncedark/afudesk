//! Bağlanan taraf: kodu çözer, bağlanır (doğrudan, NAT delme ya da relay), onayı bekler,
//! kareleri birleştirir. Bağlantı istemeden koparsa aynı cihaz kimliği ve host'un verdiği
//! devam jetonuyla kendiliğinden yeniden bağlanır; kullanıcıdan yeni kod istenmez.
use crate::{
    ag::{self, AlAkisi, Baglanti, GonderAkisi, Kurulum},
    dosya::{self, GonderAyari, Gonderim},
    goruntu::Birlestirici,
    guvenilen,
    host::{istemsiz_kopus, KOPUS_KODU},
    kimlik, kod,
    pano::{self, Esitleyici, Pano, PANO_ARALIGI},
    protokol::{self, Girdi, Izinler, Kare, Kontrol},
    zaman,
};
use anyhow::Result;
use iroh::{Endpoint, EndpointAddr};
use std::{
    collections::VecDeque,
    path::{Path, PathBuf},
    sync::{
        atomic::{AtomicBool, AtomicI64, AtomicU64, Ordering},
        Arc, Mutex,
    },
    time::Duration,
};
use tokio::sync::mpsc;

/// İlk bağlantı için süre: NAT delme + relay üzerinden el sıkışma dahil.
pub const BAGLANMA_SURESI: Duration = Duration::from_secs(20);
/// Kopan bağlantıyı geri kurmak için toplam süre. Host kopuşu boşta kalma süresiyle
/// (20 sn) fark edip `host::DEVAM_SURESI` (60 sn) bekler; bu ikisini kapsar.
pub const YENIDEN_SURESI: Duration = Duration::from_secs(90);
const KANIT_ILK_BEKLEME: Duration = Duration::from_secs(5);
const KANIT_AZAMI_BEKLEME: Duration = Duration::from_secs(300);
const KANIT_AZAMI_DENEME: u32 = 8;

fn kanit_bekleme(deneme: u32) -> Duration {
    let sn = KANIT_ILK_BEKLEME
        .as_secs()
        .saturating_mul(1u64 << deneme.saturating_sub(1).min(6));
    Duration::from_secs(sn.min(KANIT_AZAMI_BEKLEME.as_secs()))
}

fn kanit_iz(kanit: &str) -> u64 {
    use sha2::{Digest, Sha256};
    let ozet = Sha256::digest(kanit.as_bytes());
    u64::from_le_bytes(ozet[..8].try_into().expect("8 bayt"))
}

/// Ses yoklaması saat eşitlemesini değiştirmez; geç yanıt ses izni vermez.
pub(crate) fn saat_cevabini_isle(
    izleyici_ms: u64,
    host_ms: u64,
    alim_ms: u64,
    ses_izinli: bool,
    ses_yetenegi: &AtomicBool,
    ses_surucu_yok: &AtomicBool,
    ses_host_eski: &AtomicBool,
    saat_farki: &AtomicI64,
    saat_esitlendi: &AtomicBool,
) {
    if izleyici_ms == protokol::KANIT_SOR {
        return;
    }
    if izleyici_ms == protokol::SES_SOR {
        ses_yetenegi.store(ses_izinli && host_ms == protokol::SES_VAR, Ordering::SeqCst);
        ses_surucu_yok.store(host_ms == protokol::SES_SURUCU_YOK, Ordering::SeqCst);
        ses_host_eski.store(!matches!(host_ms, protokol::SES_VAR | protokol::SES_SURUCU_YOK), Ordering::SeqCst);
        return;
    }
    saat_farki.store(zaman::saat_farki(izleyici_ms, host_ms, alim_ms), Ordering::Relaxed);
    saat_esitlendi.store(true, Ordering::Relaxed);
}

fn ses_yoklama_zaman_asimi(gecen: Duration, yanitlandi: bool, ses_host_eski: &AtomicBool) {
    if !yanitlandi && gecen >= Duration::from_secs(2) {
        ses_host_eski.store(true, Ordering::SeqCst);
    }
}

#[derive(Debug, Clone, PartialEq)]
pub enum IzleyiciOlay {
    /// Bağlandı, karşı tarafın onayı bekleniyor.
    OnayBekleniyor {
        karsi_ad: String,
    },
    Kabul {
        izinler: Izinler,
        genislik: u32,
        yukseklik: u32,
    },
    /// Birleştirilmiş tam ekran (RGBA).
    Kare {
        genislik: u32,
        yukseklik: u32,
        rgba: Vec<u8>,
    },
    /// Saniyede bir: bağlantı gidiş-dönüş süresi, ekrana gelen kare hızı ve kullanılan yol
    /// ("doğrudan" | "relay").
    Istatistik {
        rtt_ms: u32,
        fps: u32,
        gecikme_ms: u32,
        yol: String,
    },
    /// Bağlantı koptu, yeniden deneniyor (`deneme` 1'den başlar).
    YenidenBaglaniyor {
        deneme: u32,
    },
    /// Host bu cihazı kaydetti: bundan sonra kod/parola olmadan bağlanılabilir.
    Kaydedildi {
        ad: String,
    },
    Koptu {
        sebep: String,
    },
    Pano(String),
    TerminalListesi(Vec<crate::terminal::Pencere>),
    TerminalDurum {
        acik: bool,
        hata: Option<String>,
    },
    Dosya {
        ad: String,
        gonderilen: u64,
        toplam: u64,
        bitti: bool,
        hata: String,
    },
    KolAlgilandi,
    Titresim {
        slot: u8,
        buyuk: u8,
        kucuk: u8,
    },
    KanitYenile,
}
pub struct Izleyici {
    pub olaylar: mpsc::Receiver<IzleyiciOlay>,
    girdi: mpsc::Sender<Girdi>,
    terminal: mpsc::Sender<(u64, Kontrol)>,
    terminal_nesli: Arc<AtomicU64>,
    terminal_hazir: Arc<AtomicBool>,
    ses_yetenegi: Arc<AtomicBool>,
    ses_surucu_yok: Arc<AtomicBool>,
    ses_host_eski: Arc<AtomicBool>,
    /// Yeniden bağlanınca değişir.
    baglanti: Arc<Mutex<Baglanti>>,
    kapatildi: Arc<AtomicBool>,
    yeniden_iste: Arc<AtomicBool>,
    /// Zayıf: oturum bitince olay kanalı kapanabilsin.
    olay: mpsc::WeakSender<IzleyiciOlay>,
    ep: Endpoint,
    /// Bağlantının kurulduğu Tokio çalışma ortamı. Uygulama kapat()'ı Flutter
    /// köprüsünün kendi iş parçacığından (Tokio bağlamı olmadan) çağırır.
    rt: tokio::runtime::Handle,
}

impl Izleyici {
    /// FFI bu değeri okur; her bağlantıda ses yoklaması yanıtlanana kadar false.
    pub fn ses_destegi(&self) -> bool {
        self.ses_yetenegi.load(Ordering::SeqCst)
    }
    pub fn ses_surucu_yok(&self) -> bool {
        self.ses_surucu_yok.load(Ordering::SeqCst)
    }
    pub fn ses_host_eski(&self) -> bool {
        self.ses_host_eski.load(Ordering::SeqCst)
    }
    fn simdiki(&self) -> Baglanti {
        self.baglanti
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .clone()
    }

    /// Girdi kuyruğu doluysa (yavaş ağ) fare hareketleri düşürülür, diğerleri beklenir.
    pub async fn gonder(&self, g: Girdi) {
        if !protokol::ses_gonderilebilir(self.ses_destegi(), &g) { return; }
        if matches!(g, Girdi::FareKonum { .. }) {
            let _ = self.girdi.try_send(g);
        } else {
            let _ = self.girdi.send(g).await;
        }
    }

    /// Terminal komutları klavye/fare girdisi değildir; kontrol akışında taşınır.
    pub async fn terminal_komut(&self, komut: Kontrol) -> Result<()> {
        anyhow::ensure!(
            matches!(
                komut,
                Kontrol::TerminalListesi | Kontrol::TerminalModu { .. }
            ),
            "Geçersiz terminal işlemi."
        );
        let nesil = self.terminal_nesli.load(Ordering::SeqCst);
        anyhow::ensure!(
            self.terminal_hazir.load(Ordering::SeqCst)
                && !self.kapatildi.load(Ordering::SeqCst)
                && self.simdiki().close_reason().is_none(),
            "Bağlantı hazır değil; yeniden bağlanmayı bekleyin."
        );
        self.terminal.send((nesil, komut)).await?;
        Ok(())
    }

    pub fn kapat(&self) {
        self.ses_yetenegi.store(false, Ordering::SeqCst);
        self.ses_surucu_yok.store(false, Ordering::SeqCst);
        self.ses_host_eski.store(false, Ordering::SeqCst);
        self.kapatildi.store(true, Ordering::SeqCst);
        self.simdiki().close(0u32.into(), b"izleyici");
        let ep = self.ep.clone();
        self.rt.spawn(async move { ep.close().await });
    }

    /// Bağlantıyı bırakıp aynı oturuma yeniden bağlanır (ör. ağ değişti). Host bunu
    /// kopuş sayar ve onay sormadan geri alır.
    pub fn yeniden_baglan(&self) {
        self.ses_yetenegi.store(false, Ordering::SeqCst);
        self.ses_surucu_yok.store(false, Ordering::SeqCst);
        self.ses_host_eski.store(false, Ordering::SeqCst);
        self.yeniden_iste.store(true, Ordering::SeqCst);
        self.simdiki().close(KOPUS_KODU.into(), b"ag-degisti");
    }

    /// Bağlantı koptu mu veya kapandı mı?
    pub fn kapali_mi(&self) -> bool {
        self.simdiki().close_reason().is_some()
    }

    /// Şu an veri taşıyan yol ve RTT.
    pub fn yol(&self) -> (ag::Yol, Duration) {
        ag::secili_yol(&self.simdiki())
    }

    /// Seçili yolun karşı ucu (IP:port ya da relay adresi).
    pub fn yol_adresi(&self) -> String {
        ag::secili_yol_adresi(&self.simdiki())
    }

    /// Dosyayı karşı tarafa gönderir (arka planda). İlerleme ve sonuç
    /// `IzleyiciOlay::Dosya` olarak gelir; sonuç ayrıca dönen görevden okunabilir.
    /// Aynı dosya yeniden gönderilirse host kaldığı yerden devam ettirir.
    pub fn dosya_gonder(
        &self,
        yol: impl Into<PathBuf>,
    ) -> tokio::task::JoinHandle<Result<Gonderim>> {
        self.dosya_gonder_ayarli(yol.into(), GonderAyari::default())
    }

    pub(crate) fn dosya_gonder_ayarli(
        &self,
        yol: PathBuf,
        ayar: GonderAyari,
    ) -> tokio::task::JoinHandle<Result<Gonderim>> {
        let c = self.simdiki();
        let olay = self.olay.upgrade();
        self.rt.spawn(async move {
            let ad = yol
                .file_name()
                .map(|a| a.to_string_lossy().into_owned())
                .unwrap_or_default();
            let mut son = (0, 0);
            let sonuc = dosya::gonder(&c, &yol, ayar, |gonderilen, toplam| {
                son = (gonderilen, toplam);
                // Ara ilerleme düşebilir (arayüz yavaşsa); sonuç asla düşmez.
                if let Some(o) = &olay {
                    let _ = o.try_send(IzleyiciOlay::Dosya {
                        ad: ad.clone(),
                        gonderilen,
                        toplam,
                        bitti: false,
                        hata: String::new(),
                    });
                }
            })
            .await;
            if let Some(o) = &olay {
                let bitis = match &sonuc {
                    Ok(g) => IzleyiciOlay::Dosya {
                        ad: ad.clone(),
                        gonderilen: g.toplam,
                        toplam: g.toplam,
                        bitti: true,
                        hata: String::new(),
                    },
                    Err(e) => IzleyiciOlay::Dosya {
                        ad: ad.clone(),
                        gonderilen: son.0,
                        toplam: son.1,
                        bitti: true,
                        hata: e.to_string(),
                    },
                };
                let _ = o.send(bitis).await;
            }
            sonuc
        })
    }
}

pub async fn baglan(kod_metni: &str, parola: &str, ad: &str) -> Result<Izleyici> {
    baglan_panolu(kod_metni, parola, ad, None).await
}

/// Yalnız yerel döngü adresi varsa (testler) dışarı hiçbir istek çıkarılmaz.
fn kurulum_sec(adresler: &[String], relaylar: &[String]) -> Kurulum {
    let yalniz_yerel = relaylar.is_empty()
        && !adresler.is_empty()
        && adresler.iter().all(|a| {
            a.parse::<std::net::SocketAddr>()
                .is_ok_and(|s| s.ip().is_loopback())
        });
    if yalniz_yerel {
        Kurulum::YalnizYerel
    } else {
        Kurulum::ortamdan()
    }
}

/// `pano`: izleyicinin kendi panosu. `None` (ör. Android) ise yalnız host → izleyici yönü
/// çalışır; gelen metin `IzleyiciOlay::Pano` ile arayüze bildirilir.
pub async fn baglan_panolu(
    kod_metni: &str,
    parola: &str,
    ad: &str,
    pano: Option<Box<dyn Pano>>,
) -> Result<Izleyici> {
    baglan_ayarli(kod_metni, parola, ad, pano, None).await
}

/// `veri_klasoru`: kalıcı izleyici kimliği ve kayıtlı cihazlar. Verilirse host bu cihazı
/// kaydeder; sonra `kayitli_baglan` ile kod olmadan bağlanılır.
pub async fn baglan_ayarli(
    kod_metni: &str,
    parola: &str,
    ad: &str,
    pano: Option<Box<dyn Pano>>,
    veri_klasoru: Option<&Path>,
) -> Result<Izleyici> {
    let d = kod::coz(kod_metni, parola, kod::simdi())?;
    let hedef = ag::hedef_adres(&d.parmak_izi, &d.adresler, &d.relaylar)?;
    let ilk = Kontrol::Merhaba {
        bilet: d.bilet.clone(),
        ad: ad.to_owned(),
    };
    oturum_ac(
        kurulum_sec(&d.adresler, &d.relaylar),
        hedef,
        ilk,
        &d.ad,
        ad,
        pano,
        veri_klasoru,
        None,
        None,
    )
    .await
}
/// Kayıtlı host'a kod/parola olmadan bağlanır; host yine onay verir. Host bu cihazı
/// kaldırdıysa ya da kayıt geçersizse kayıt kendiliğinden silinir.
pub async fn kayitli_baglan(
    host_kimlik: &str,
    veri_klasoru: &Path,
    ad: &str,
    pano: Option<Box<dyn Pano>>,
) -> Result<Izleyici> {
    let yol = guvenilen::kayit_yolu(veri_klasoru);
    let kayit = guvenilen::oku(&yol)
        .izleyiciler
        .into_iter()
        .find(|k| k.host_kimlik == host_kimlik)
        .ok_or_else(|| anyhow::anyhow!("Bu cihaz kayıtlı değil. Bağlanmak için kod gerekir."))?;
    let hedef = ag::hedef_adres(&kayit.host_kimlik, &kayit.son_adresler, &kayit.relaylar)?;
    let ilk = Kontrol::MerhabaKayitli {
        jeton: kayit.jeton.clone(),
        ad: ad.to_owned(),
    };
    oturum_ac(
        kurulum_sec(&kayit.son_adresler, &kayit.relaylar),
        hedef,
        ilk,
        &kayit.ad,
        ad,
        pano,
        Some(veri_klasoru),
        Some(kayit.host_kimlik),
        None,
    )
    .await
}

/// Same-account connection. The target and all routing hints come from Drive;
/// QUIC authenticates the selected host key before sending the ID token.
pub async fn google_baglan(g: &crate::google_baglanti::Erisim, host: &str,
    veri: &Path, ad: &str, pano: Option<Box<dyn Pano>>) -> Result<Izleyici> {
    let simdi = g.simdi();
    anyhow::ensure!(g.hesap.gecerlilik_sonu() > simdi, "Google girişi sona erdi, yeniden giriş yap.");
    let liste = g.dizin.liste().await?;
    let mut bulunan = liste.iter().filter(|k| k.host == host && k.erisim && k.guncel(g.hesap.sub(), simdi));
    let k = bulunan.next().ok_or_else(|| anyhow::anyhow!("Bilgisayara ulaşılamadı, açık olduğunu kontrol et."))?;
    anyhow::ensure!(bulunan.next().is_none(), "Cihaz kaydı doğrulanamadı, yeniden giriş yap.");
    let kimlik = kimlik::yukle_veya_uret(&veri.join(kimlik::IZLEYICI_DOSYASI))?;
    anyhow::ensure!(ag::kimlik_metni(kimlik.kimlik()) == g.cihaz.izleyici, "Cihaz kimliği değişti, yeniden giriş yap.");
    let hedef = ag::hedef_adres(&k.host,&k.adresler,&k.relaylar)?;
    let google_kimlik = Some(GoogleKimlik {
        yerel_host: g.cihaz.host.clone(),
        sub: g.hesap.sub().to_owned(),
        son_kanit: g.kanit(),
        bekleyen_kanit: None,
        son_istek: None,
        onay_destegi: None,
    });
    oturum_ac(kurulum_sec(&k.adresler,&k.relaylar),hedef,
        Kontrol::MerhabaGoogle {kanit:g.kanit(),ad:ad.into()},&k.ad,ad,pano,Some(veri),None,google_kimlik).await
}
#[allow(clippy::too_many_arguments)]
async fn oturum_ac(
    kurulum: Kurulum,
    hedef: EndpointAddr,
    ilk_mesaj: Kontrol,
    karsi_ad: &str,
    ad: &str,
    pano: Option<Box<dyn Pano>>,
    veri_klasoru: Option<&Path>,
    kayitli_host: Option<String>,
    google_kimlik: Option<GoogleKimlik>,
) -> Result<Izleyici> {
    let gizli = match veri_klasoru {
        Some(v) => Some(kimlik::yukle_veya_uret(&v.join(kimlik::IZLEYICI_DOSYASI))?.gizli),
        None => None,
    };
    let ep = ag::uc_nokta_kimlikli(kurulum, false, gizli, ag::relaylar_ortamdan()?).await?;
    let c = ag::baglan(&ep, hedef.clone(), BAGLANMA_SURESI).await?;
    let (mut w, r) = c.open_bi().await?;
    protokol::yaz(&mut w, &ilk_mesaj).await?;
    let (olay_tx, olaylar) = mpsc::channel(4);
    let (girdi, girdi_rx) = mpsc::channel::<Girdi>(256);
    let (terminal, terminal_rx) = mpsc::channel(16);
    let terminal_nesli = Arc::new(AtomicU64::new(0));
    let terminal_hazir = Arc::new(AtomicBool::new(false));
    let ses_yetenegi = Arc::new(AtomicBool::new(false));
    let ses_surucu_yok = Arc::new(AtomicBool::new(false));
    let ses_host_eski = Arc::new(AtomicBool::new(false));
    let _ = olay_tx
        .send(IzleyiciOlay::OnayBekleniyor {
            karsi_ad: karsi_ad.to_owned(),
        })
        .await;
    let olay = olay_tx.downgrade();

    let (kol_olay_tx, kol_olay_rx) = mpsc::unbounded_channel();
    let (titresim_tx, titresim_rx) = std::sync::mpsc::channel::<(u8, u8)>();
    #[cfg(all(not(target_os = "android"), not(test)))]
    {
        let tx = girdi.clone();
        std::thread::spawn(move || crate::kol::oku(tx, kol_olay_tx, titresim_rx));
    }
    #[cfg(any(target_os = "android", test))]
    drop(kol_olay_tx);
    #[cfg(any(target_os = "android", test))]
    drop(titresim_rx);

    let baglanti = Arc::new(Mutex::new(c.clone()));
    let kapatildi = Arc::new(AtomicBool::new(false));
    let yeniden_iste = Arc::new(AtomicBool::new(false));
    let gozetmen = Gozetmen {
        ep: ep.clone(),
        hedef,
        ad: ad.to_owned(),
        baglanti: baglanti.clone(),
        kapatildi: kapatildi.clone(),
        yeniden_iste: yeniden_iste.clone(),
        olay: olay_tx,
        girdi: girdi_rx,
        terminal: terminal_rx,
        terminal_nesli: terminal_nesli.clone(),
        terminal_hazir: terminal_hazir.clone(),
        ses_yetenegi: ses_yetenegi.clone(),
        ses_surucu_yok: ses_surucu_yok.clone(),
        ses_host_eski: ses_host_eski.clone(),
        pano: PanoDurumu {
            kaynak: pano,
            es: None,
        },
        saat_farki: Arc::new(AtomicI64::new(0)),
        saat_esitlendi: Arc::new(AtomicBool::new(false)),
        kol_olay: kol_olay_rx,
        titresim: titresim_tx,
        veri: veri_klasoru.map(Path::to_path_buf),
        kayitli_host,
        google_kimlik,
    };
    tokio::spawn(gozetmen.calis(c, w, r));
    Ok(Izleyici {
        olaylar,
        girdi,
        terminal,
        terminal_nesli,
        terminal_hazir,
        ses_yetenegi,
        ses_surucu_yok,
        ses_host_eski,
        baglanti,
        kapatildi,
        yeniden_iste,
        olay,
        ep,
        rt: tokio::runtime::Handle::current(),
    })
}

struct PanoDurumu {
    kaynak: Option<Box<dyn Pano>>,
    es: Option<Esitleyici>,
}

fn terminal_oturumunu_sifirla(
    nesil: &AtomicU64,
    hazir: &AtomicBool,
    kuyruk: &mut mpsc::Receiver<(u64, Kontrol)>,
) {
    hazir.store(false, Ordering::SeqCst);
    nesil.fetch_add(1, Ordering::SeqCst);
    while kuyruk.try_recv().is_ok() {}
}
struct BekleyenKanit {
    kanit: crate::google_baglanti::Kanit,
    son_gonderim: std::time::Instant,
    deneme: u32,
}

struct GoogleKimlik {
    yerel_host: String,
    sub: String,
    son_kanit: crate::google_baglanti::Kanit,
    bekleyen_kanit: Option<BekleyenKanit>,
    son_istek: Option<std::time::Instant>,
    onay_destegi: Option<bool>,
}

impl GoogleKimlik {
    fn kanit_gonderilmeli_mi(
        &self,
        yeni: &crate::google_baglanti::Kanit,
        simdi: std::time::Instant,
    ) -> bool {
        if yeni == &self.son_kanit {
            return false;
        }
        match &self.bekleyen_kanit {
            None => true,
            Some(b) if &b.kanit != yeni => true,
            Some(b) => {
                b.deneme < KANIT_AZAMI_DENEME
                    && simdi.duration_since(b.son_gonderim) >= kanit_bekleme(b.deneme)
            }
        }
    }

    fn kanit_gonderildi(
        &mut self,
        yeni: crate::google_baglanti::Kanit,
        simdi: std::time::Instant,
    ) {
        if self.onay_destegi == Some(false) {
            self.son_kanit = yeni;
            self.bekleyen_kanit = None;
            self.son_istek = None;
            return;
        }
        let deneme = match &self.bekleyen_kanit {
            Some(b) if b.kanit == yeni => b.deneme.saturating_add(1),
            _ => 1,
        };
        self.bekleyen_kanit = Some(BekleyenKanit {
            kanit: yeni,
            son_gonderim: simdi,
            deneme,
        });
    }

    fn kanit_cevabini_isle(
        &mut self,
        host_ms: u64,
        yoklama_yanitlandi: &mut bool,
        guncel_kanit: Option<crate::google_baglanti::Kanit>,
    ) {
        if !*yoklama_yanitlandi && host_ms == protokol::KANIT_SOR {
            *yoklama_yanitlandi = true;
            self.onay_destegi = Some(true);
            return;
        }
        let mut eslesti = false;
        if let Some(b) = &self.bekleyen_kanit {
            if kanit_iz(&b.kanit.0) == host_ms {
                self.son_kanit = b.kanit.clone();
                self.bekleyen_kanit = None;
                self.son_istek = None;
                eslesti = true;
            }
        }
        if let Some(yeni) = guncel_kanit {
            if kanit_iz(&yeni.0) == host_ms {
                self.son_kanit = yeni;
                if self
                    .bekleyen_kanit
                    .as_ref()
                    .is_some_and(|b| kanit_iz(&b.kanit.0) == host_ms)
                {
                    self.bekleyen_kanit = None;
                }
                self.son_istek = None;
                eslesti = true;
            }
        }
        if eslesti {
            *yoklama_yanitlandi = true;
            self.onay_destegi = Some(true);
        } else if !*yoklama_yanitlandi {
            // Eski host `SaatSor(KANIT_SOR)` yoklamasına normal saat damgasıyla döndü:
            // `KANIT_SOR` kanıt onayı desteklenmiyor, bekleyen kanıtı tekrarlama.
            *yoklama_yanitlandi = true;
            self.onay_destegi = Some(false);
            if let Some(b) = self.bekleyen_kanit.take() {
                self.son_kanit = b.kanit;
                self.son_istek = None;
            }
        }
    }
}

/// Oturumu yürütür; bağlantı koparsa yeniden kurar.
struct Gozetmen {
    ep: Endpoint,
    hedef: EndpointAddr,
    ad: String,
    baglanti: Arc<Mutex<Baglanti>>,
    kapatildi: Arc<AtomicBool>,
    yeniden_iste: Arc<AtomicBool>,
    olay: mpsc::Sender<IzleyiciOlay>,
    girdi: mpsc::Receiver<Girdi>,
    terminal: mpsc::Receiver<(u64, Kontrol)>,
    terminal_nesli: Arc<AtomicU64>,
    terminal_hazir: Arc<AtomicBool>,
    ses_yetenegi: Arc<AtomicBool>,
    ses_surucu_yok: Arc<AtomicBool>,
    ses_host_eski: Arc<AtomicBool>,
    pano: PanoDurumu,
    saat_farki: Arc<AtomicI64>,
    saat_esitlendi: Arc<AtomicBool>,
    kol_olay: mpsc::UnboundedReceiver<()>,
    titresim: std::sync::mpsc::Sender<(u8, u8)>,
    /// Kalıcı kimlik + kayıtlar (varsa host'un verdiği eşleşme jetonu saklanır).
    veri: Option<PathBuf>,
    /// Kayıtlı bağlantıysa host'un kimliği.
    kayitli_host: Option<String>,
    google_kimlik: Option<GoogleKimlik>,
}
/// Yeniden bağlanma denemeleri arasındaki bekleme: 0.5, 1, 2, 4, 5, 5… sn.
pub fn bekleme(deneme: u32) -> Duration {
    let ms = 500u64.saturating_mul(1 << deneme.saturating_sub(1).min(4));
    Duration::from_millis(ms.min(5_000))
}

impl Gozetmen {
    async fn calis(mut self, mut c: Baglanti, mut w: GonderAkisi, mut r: AlAkisi) {
        let mut jeton: Option<String> = None;
        let sebep = loop {
            let sebep = self.oturum(&c, &mut w, r, &mut jeton).await;
            self.ses_yetenegi.store(false, Ordering::SeqCst);
            self.ses_surucu_yok.store(false, Ordering::SeqCst);
            self.ses_host_eski.store(false, Ordering::SeqCst);
            terminal_oturumunu_sifirla(
                &self.terminal_nesli,
                &self.terminal_hazir,
                &mut self.terminal,
            );
            let _ = self
                .olay
                .send(IzleyiciOlay::TerminalDurum {
                    acik: false,
                    hata: None,
                })
                .await;
            let istendi = self.yeniden_iste.swap(false, Ordering::SeqCst);
            #[cfg(test)]
            eprintln!(
                "[izleyici] oturum bitti: sebep={sebep:?} kapanis={:?} istendi={istendi} jeton={}",
                c.close_reason(),
                jeton.is_some()
            );
            let geri_don = !self.kapatildi.load(Ordering::SeqCst)
                && jeton.is_some()
                && (istendi || istemsiz_kopus(&c));
            if !geri_don {
                c.close(0u32.into(), b"bitti");
                break sebep;
            }
            match self.yeniden_kur(jeton.as_deref().unwrap_or_default()).await {
                Some((c2, w2, r2)) => {
                    *self.baglanti.lock().unwrap_or_else(|e| e.into_inner()) = c2.clone();
                    (c, w, r) = (c2, w2, r2);
                }
                None => break "Bağlantı koptu; yeniden bağlanılamadı.".into(),
            }
        };
        // Host bu cihazı kaldırdıysa ya da kayıt geçersizse kayıt artık işe yaramaz.
        if let (Some(v), Some(h)) = (&self.veri, &self.kayitli_host) {
            if sebep == guvenilen::KALDIRILDI || sebep == guvenilen::GECERSIZ {
                let _ =
                    guvenilen::guncelle(&guvenilen::kayit_yolu(v), |k| guvenilen::hostu_unut(k, h));
            }
        }
        let _ = self.olay.send(IzleyiciOlay::Koptu { sebep }).await;
        self.ep.close().await;
    }

    async fn yeniden_kur(&mut self, jeton: &str) -> Option<(Baglanti, GonderAkisi, AlAkisi)> {
        let bitis = tokio::time::Instant::now() + YENIDEN_SURESI;
        let mut deneme = 0u32;
        while tokio::time::Instant::now() < bitis && !self.kapatildi.load(Ordering::SeqCst) {
            deneme += 1;
            let _ = self
                .olay
                .send(IzleyiciOlay::YenidenBaglaniyor { deneme })
                .await;
            let kalan = bitis.saturating_duration_since(tokio::time::Instant::now());
            let sure = BAGLANMA_SURESI.min(kalan);
            if sure < Duration::from_secs(1) {
                break;
            }
            if let Ok(c) = ag::baglan(&self.ep, self.hedef.clone(), sure).await {
                if let Ok((mut w, r)) = c.open_bi().await {
                    let devam = Kontrol::Devam {
                        jeton: jeton.to_owned(),
                        ad: self.ad.clone(),
                    };
                    if protokol::yaz(&mut w, &devam).await.is_ok() {
                        return Some((c, w, r));
                    }
                }
            }
            tokio::time::sleep(bekleme(deneme)).await;
        }
        None
    }

    /// Tek bağlantı üzerindeki oturum; bitiş sebebini döndürür.
    async fn oturum(
        &mut self,
        c: &Baglanti,
        w: &mut GonderAkisi,
        mut r: AlAkisi,
        jeton: &mut Option<String>,
    ) -> String {
        let olay = self.olay.clone();
        // Host önce devam jetonunu, sonra Kabul/Red'i yollar.
        let ilk = tokio::time::timeout(Duration::from_secs(75), async {
            loop {
                match protokol::oku::<_, Kontrol>(&mut r).await {
                    Ok(Some(Kontrol::DevamJetonu(j))) => *jeton = Some(j),
                    diger => return diger,
                }
            }
        })
        .await;
        let izinler = match ilk {
            Ok(Ok(Some(Kontrol::Kabul {
                izinler,
                genislik,
                yukseklik,
            }))) => {
                self.terminal_hazir.store(true, Ordering::SeqCst);
                if let (Some(v), Some(h)) = (&self.veri, &self.kayitli_host) {
                    let _ = guvenilen::guncelle(&guvenilen::kayit_yolu(v), |k| {
                        if let Some(x) = k.izleyiciler.iter_mut().find(|x| &x.host_kimlik == h) {
                            x.son_gorulme = guvenilen::simdi();
                        }
                    });
                }
                let _ = olay
                    .send(IzleyiciOlay::Kabul {
                        izinler: izinler.clone(),
                        genislik,
                        yukseklik,
                    })
                    .await;
                izinler
            }
            Ok(Ok(Some(Kontrol::Red(s)))) => {
                // Red'den sonra geri dönülmez.
                *jeton = None;
                return s;
            }
            Err(_) => return "Karşı taraf yanıt vermedi.".into(),
            _ => return "Bağlantı koptu.".into(),
        };
        self.ses_yetenegi.store(false, Ordering::SeqCst);
        self.ses_surucu_yok.store(false, Ordering::SeqCst);
        self.ses_host_eski.store(false, Ordering::SeqCst);
        // Yoklama ve yanıtı mevcut saat mesajlarını kullanır.
        let ses_yoklama = std::time::Instant::now();
        let mut ses_yanitlandi = false;
        if protokol::yaz(w, &Kontrol::SaatSor { izleyici_ms: protokol::SES_SOR }).await.is_err() {
            return "Bağlantı koptu.".into();
        }
        let mut kanit_yoklama_yanitlandi = false;
        if let Some(gk) = &mut self.google_kimlik {
            gk.onay_destegi = None;
            gk.bekleyen_kanit = None;
            if protokol::yaz(
                w,
                &Kontrol::SaatSor {
                    izleyici_ms: protokol::KANIT_SOR,
                },
            )
            .await
            .is_err()
            {
                return "Bağlantı koptu.".into();
            }
        }
        let (gelen_tx, mut gelen_rx) = mpsc::channel::<Kontrol>(16);
        let okuyucu = tokio::spawn(async move {
            while let Ok(Some(m)) = protokol::oku::<_, Kontrol>(&mut r).await {
                if gelen_tx.send(m).await.is_err() {
                    break;
                }
            }
        });
        let c2 = c.clone();
        let olay2 = olay.clone();
        let fark2 = self.saat_farki.clone();
        let esit2 = self.saat_esitlendi.clone();
        let mut goruntu = tokio::spawn(async move {
            let (kare_tx, mut kare_rx) = mpsc::channel::<Kare>(8);
            let c3 = c2.clone();
            let kabul = tokio::spawn(async move {
                let akis_sayaci =
                    Arc::new(tokio::sync::Semaphore::new(protokol::AZAMI_ESZAMANLI_AKIS));
                while let Ok(mut akis) = c3.accept_uni().await {
                    let Ok(izin) = akis_sayaci.clone().try_acquire_owned() else {
                        let _ = akis.stop(0u32.into());
                        continue;
                    };
                    let tx = kare_tx.clone();
                    tokio::spawn(async move {
                        let _izin = izin;
                        if let Ok(Some(k)) = protokol::oku::<_, Kare>(&mut akis).await {
                            let _ = tx.send(k).await;
                        }
                    });
                }
            });
            let _kabul = AbortOnDrop(kabul);
            let mut b = Birlestirici::default();
            let mut sayac = 0u32;
            let mut son = std::time::Instant::now();
            let mut gecikmeler = VecDeque::<(std::time::Instant, u32)>::new();
            while let Some(k) = kare_rx.recv().await {
                if b.uygula(&k).is_err() {
                    // Çözünürlük değişimi veya aktarım bozulmasında geçersiz döşeme/kare
                    // tüm oturumu koparmamalı; atlanıp sonraki geçerli kare beklenir.
                    continue;
                }
                let simdi = std::time::Instant::now();
                if esit2.load(Ordering::Relaxed) {
                    gecikmeler.push_back((
                        simdi,
                        zaman::gecikme_ms(unix_ms(), fark2.load(Ordering::Relaxed), k.yakalama_ms),
                    ));
                }
                while gecikmeler
                    .front()
                    .is_some_and(|(t, _)| simdi.duration_since(*t) > Duration::from_secs(1))
                {
                    gecikmeler.pop_front();
                }
                sayac += 1;
                let _ = olay2.try_send(IzleyiciOlay::Kare {
                    genislik: b.goruntu.genislik,
                    yukseklik: b.goruntu.yukseklik,
                    rgba: b.goruntu.rgba.clone(),
                });
                if son.elapsed() >= Duration::from_secs(1) {
                    let fps = (sayac as f64 / son.elapsed().as_secs_f64()).round() as u32;
                    let (yol, rtt) = ag::secili_yol(&c2);
                    let rtt_ms = rtt.as_millis().min(u32::MAX as u128) as u32;
                    let mut ms: Vec<u32> = gecikmeler.iter().map(|(_, v)| *v).collect();
                    ms.sort_unstable();
                    let gecikme_ms = if ms.is_empty() { 0 } else { ms[ms.len() / 2] };
                    let _ = olay2
                        .send(IzleyiciOlay::Istatistik {
                            rtt_ms,
                            fps,
                            gecikme_ms,
                            yol: yol.ad().into(),
                        })
                        .await;
                    sayac = 0;
                    son = std::time::Instant::now();
                }
            }
            Ok::<_, anyhow::Error>(())
        });
        if izinler.pano && self.pano.es.is_none() {
            if let Some(p) = self.pano.kaynak.take() {
                self.pano.es = Some(tokio::task::block_in_place(|| Esitleyici::new(p)));
            }
        }
        let mut pano_saat = tokio::time::interval(PANO_ARALIGI);
        pano_saat.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Skip);
        let mut saat_olcum = tokio::time::interval(Duration::from_secs(2));
        saat_olcum.tick().await;
        let mut son_kol: Option<Girdi> = None;
        let mut kol_yenile = tokio::time::interval(Duration::from_millis(100));
        kol_yenile.tick().await;
        const KOPTU: &str = "Bağlantı koptu.";
        const KAPANDI: &str = "Bağlantı kapandı.";
        let mut telmik = crate::telmik_sayac::Sayac::yeni("telefon", "gonderilen");
        let sonuc: String = loop {
            let pano = if izinler.pano {
                self.pano.es.as_mut()
            } else {
                None
            };
            let pano_var = pano.is_some();
            tokio::select! {
                _ = tokio::time::sleep_until((ses_yoklama + Duration::from_secs(2)).into()), if !ses_yanitlandi => {
                    ses_yoklama_zaman_asimi(ses_yoklama.elapsed(), ses_yanitlandi, &self.ses_host_eski);
                    ses_yanitlandi = true;
                }
                Some((nesil, komut)) = self.terminal.recv() => {
                    if nesil != self.terminal_nesli.load(Ordering::SeqCst) { continue; }
                    if protokol::yaz(w, &komut).await.is_err() { break KOPTU.into(); }
                }
                s = &mut goruntu => break match s { Ok(Err(e)) => format!("Görüntü akışı kesildi: {e}"), _ => KAPANDI.into() },
                g = self.girdi.recv() => match g {
                    Some(g) => {
                        if !protokol::ses_gonderilebilir(self.ses_yetenegi.load(Ordering::SeqCst), &g) { continue; }
                        if let Girdi::Kol(k) = &g {
                            if !izinler.oyun_kolu { continue; }
                            son_kol = Some(g.clone());
                            if let Ok(payload) = bincode::serialize(k) {
                                if c.send_datagram(payload.into()).is_ok() { continue; }
                            }
                            if protokol::yaz(w, &Kontrol::Girdi(g)).await.is_err() { break KOPTU.into(); }
                            continue;
                        }
                        if !izinler.kontrol { continue; }
                        // Count only after the framed message was written successfully.
                        if telmik.gonder(w, g).await.is_err() { break KOPTU.into(); }
                    }
                    None => break KAPANDI.into(),
                },
                Some(()) = self.kol_olay.recv() => { let _ = olay.send(IzleyiciOlay::KolAlgilandi).await; }
                _ = kol_yenile.tick(), if izinler.oyun_kolu => {
                    if let Some(g) = son_kol.clone() {
                        if protokol::yaz(w, &Kontrol::Girdi(g)).await.is_err() { break KOPTU.into(); }
                    }
                }
                _ = saat_olcum.tick() => {
                    let izleyici_ms = unix_ms();
                    if protokol::yaz(w, &Kontrol::SaatSor { izleyici_ms }).await.is_err() { break KOPTU.into(); }
                    if let Some(gk) = &mut self.google_kimlik {
                        if let Some(g) = crate::google_baglanti::bul(&gk.yerel_host) {
                            let yeni = g.kanit();
                            let simdi = std::time::Instant::now();
                            if g.hesap.sub() == gk.sub
                                && g.hesap.gecerlilik_sonu() > g.simdi()
                                && gk.kanit_gonderilmeli_mi(&yeni, simdi)
                            {
                                if protokol::yaz(w, &Kontrol::MerhabaGoogle { kanit: yeni.clone(), ad: self.ad.clone() }).await.is_err() {
                                    break KOPTU.into();
                                }
                                gk.kanit_gonderildi(yeni, simdi);
                            }
                        }
                    }
                }
                m = gelen_rx.recv() => match m {
                    Some(Kontrol::Kapat(s)) => { *jeton = None; break s }
                    Some(Kontrol::DevamJetonu(j)) => { *jeton = Some(j); }
                    Some(Kontrol::KayitJetonu { host_ad, adresler, relaylar, jeton: eslesme }) => {
                        if let Some(v) = &self.veri {
                            let kayit = guvenilen::IzleyiciKaydi {
                                etiket: None,
                                host_kimlik: ag::kimlik_metni(c.remote_id()),
                                ad: host_ad.chars().filter(|c| !c.is_control()).take(40).collect(),
                                son_adresler: adresler,
                                relaylar,
                                jeton: eslesme,
                                son_gorulme: guvenilen::simdi(),
                            };
                            let ad = kayit.ad.clone();
                            if guvenilen::guncelle(&guvenilen::kayit_yolu(v), |k| guvenilen::izleyiciye_ekle(k, kayit)).is_ok() {
                                let _ = olay.send(IzleyiciOlay::Kaydedildi { ad }).await;
                            }
                        }
                    }
                    Some(Kontrol::SaatCevap { izleyici_ms, host_ms }) => {
                        if izleyici_ms == protokol::KANIT_SOR {
                            if let Some(gk) = &mut self.google_kimlik {
                                let guncel = crate::google_baglanti::bul(&gk.yerel_host)
                                    .filter(|g| g.hesap.sub() == gk.sub)
                                    .map(|g| g.kanit());
                                gk.kanit_cevabini_isle(
                                    host_ms,
                                    &mut kanit_yoklama_yanitlandi,
                                    guncel,
                                );
                            }
                            continue;
                        }
                        if izleyici_ms == protokol::SES_SOR {
                            if ses_yanitlandi { continue; }
                            // 2 sn'yi geçen yanıt atılmaz: zaman aşımı geçicidir, geç gelen
                            // geçerli yanıt "eski host" işaretini düzeltir.
                            ses_yanitlandi = true;
                        }
                        saat_cevabini_isle(
                            izleyici_ms, host_ms, unix_ms(),
                            izinler.kontrol,
                            &self.ses_yetenegi, &self.ses_surucu_yok, &self.ses_host_eski, &self.saat_farki, &self.saat_esitlendi,
                        );
                    }
                    Some(Kontrol::Pano(metin)) => {
                        if !izinler.pano || metin.is_empty() || !pano::sinir_icinde(&metin) { continue; }
                        if let Some(p) = pano { let _ = tokio::task::block_in_place(|| p.gelen(&metin)); }
                        let _ = olay.send(IzleyiciOlay::Pano(metin)).await;
                    }
                    Some(Kontrol::TerminalPencereleri(pencereler)) => {
                        let _ = olay.send(IzleyiciOlay::TerminalListesi(pencereler)).await;
                    }
                    Some(Kontrol::TerminalDurum { acik, hata }) => {
                        let _ = olay.send(IzleyiciOlay::TerminalDurum { acik, hata }).await;
                    }
                    Some(Kontrol::Titresim { slot, buyuk, kucuk }) => {
                        let _ = self.titresim.send((buyuk, kucuk));
                        let _ = olay.send(IzleyiciOlay::Titresim { slot, buyuk, kucuk }).await;
                    }
                    Some(Kontrol::SaatSor { izleyici_ms }) if izleyici_ms == protokol::KANIT_SOR => {
                        if let Some(gk) = &mut self.google_kimlik {
                            if let Some(g) = crate::google_baglanti::bul(&gk.yerel_host) {
                                if g.hesap.sub() == gk.sub {
                                    let yeni = g.kanit();
                                    let simdi = std::time::Instant::now();
                                    if g.hesap.gecerlilik_sonu() > g.simdi()
                                        && gk.kanit_gonderilmeli_mi(&yeni, simdi)
                                    {
                                        if protokol::yaz(w, &Kontrol::MerhabaGoogle { kanit: yeni.clone(), ad: self.ad.clone() }).await.is_err() {
                                            break KOPTU.into();
                                        }
                                        gk.kanit_gonderildi(yeni, simdi);
                                    }
                                    if g.hesap.gecerlilik_sonu() <= g.simdi().saturating_add(900)
                                        && gk.son_istek.is_none_or(|t| t.elapsed() >= Duration::from_secs(15))
                                    {
                                        gk.son_istek = Some(std::time::Instant::now());
                                        let _ = olay.try_send(IzleyiciOlay::KanitYenile);
                                    }
                                }
                            }
                        }
                    }
                    Some(_) => {}
                    None => break KOPTU.into(),
                },
                _ = pano_saat.tick(), if pano_var => {
                    let yeni = pano.and_then(|p| tokio::task::block_in_place(|| p.yokla()));
                    if let Some(metin) = yeni {
                        if protokol::yaz(w, &Kontrol::Pano(metin)).await.is_err() { break KOPTU.into(); }
                    }
                }
                _ = c.closed() => break KAPANDI.into(),
            }
        };
        okuyucu.abort();
        goruntu.abort();
        sonuc
    }
}

/// Görev tutamağı düşünce görevi durdurur.
struct AbortOnDrop(tokio::task::JoinHandle<()>);

impl Drop for AbortOnDrop {
    fn drop(&mut self) {
        self.0.abort();
    }
}

fn unix_ms() -> u64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .unwrap_or_default()
        .as_millis()
        .min(u64::MAX as u128) as u64
}

#[cfg(test)]
mod testler {
    use super::*;

    #[test]
    fn kopusta_terminal_komutlari_yeni_oturuma_tasinmaz() {
        let nesil = AtomicU64::new(5);
        let hazir = AtomicBool::new(true);
        let (tx, mut rx) = mpsc::channel(4);
        tx.try_send((
            5,
            Kontrol::TerminalModu {
                ac: Some(42),
                en: 390,
                boy: 844,
            },
        ))
        .unwrap();
        terminal_oturumunu_sifirla(&nesil, &hazir, &mut rx);
        assert!(!hazir.load(Ordering::SeqCst));
        assert_eq!(nesil.load(Ordering::SeqCst), 6);
        assert!(rx.try_recv().is_err());
        // Eski gönderici sıfırlamadan sonra uyansa da alıcı yeni nesille kıyaslar.
        tx.try_send((5, Kontrol::TerminalListesi)).unwrap();
        let (eski_nesil, _) = rx.try_recv().unwrap();
        assert_ne!(eski_nesil, nesil.load(Ordering::SeqCst));
    }

    #[test]
    fn bekleme_artar_ve_sinirda_durur() {
        assert_eq!(bekleme(1), Duration::from_millis(500));
        assert_eq!(bekleme(2), Duration::from_millis(1_000));
        assert_eq!(bekleme(3), Duration::from_millis(2_000));
        assert_eq!(bekleme(4), Duration::from_millis(4_000));
        assert_eq!(bekleme(5), Duration::from_millis(5_000));
        assert_eq!(bekleme(50), Duration::from_millis(5_000));
    }

    fn sec(adresler: &[&str], relaylar: &[&str]) -> Kurulum {
        let a: Vec<String> = adresler.iter().map(|s| s.to_string()).collect();
        let r: Vec<String> = relaylar.iter().map(|s| s.to_string()).collect();
        kurulum_sec(&a, &r)
    }

    #[test]
    fn yalniz_dongu_adresli_kod_disari_cikmaz() {
        assert_eq!(sec(&["127.0.0.1:5"], &[]), Kurulum::YalnizYerel);
        assert_ne!(
            sec(&["127.0.0.1:5", "192.168.1.2:5"], &[]),
            Kurulum::YalnizYerel
        );
        assert_ne!(
            sec(&["127.0.0.1:5"], &["https://r.example/"]),
            Kurulum::YalnizYerel
        );
        assert_ne!(sec(&[], &[]), Kurulum::YalnizYerel);
    }
}

#[cfg(test)]
mod ses_host_testleri {
    use super::*;

    #[test]
    fn eski_host_saat_yaniti_uyariyi_etkinlestirir() {
        let ses = AtomicBool::new(false);
        let surucu = AtomicBool::new(false);
        let eski = AtomicBool::new(false);
        saat_cevabini_isle(protokol::SES_SOR, 1720000000000, 150, true,
            &ses, &surucu, &eski, &AtomicI64::new(0), &AtomicBool::new(false));
        assert!(eski.load(Ordering::SeqCst));
        assert!(!ses.load(Ordering::SeqCst));
        assert!(!surucu.load(Ordering::SeqCst));
    }

    #[test]
    fn yeni_host_ve_eksik_surucu_eski_host_degildir() {
        for (yanit, destek, eksik) in [(protokol::SES_VAR, true, false), (protokol::SES_SURUCU_YOK, false, true)] {
            let ses = AtomicBool::new(false);
            let surucu = AtomicBool::new(false);
            let eski = AtomicBool::new(true);
            saat_cevabini_isle(protokol::SES_SOR, yanit, 150, true,
                &ses, &surucu, &eski, &AtomicI64::new(0), &AtomicBool::new(false));
            assert!(!eski.load(Ordering::SeqCst));
            assert_eq!(ses.load(Ordering::SeqCst), destek);
            assert_eq!(surucu.load(Ordering::SeqCst), eksik);
        }
    }

    #[test]
    fn yanitsiz_yoklama_iki_saniyede_eski_host_olur() {
        let eski = AtomicBool::new(false);
        ses_yoklama_zaman_asimi(Duration::from_millis(1999), false, &eski);
        assert!(!eski.load(Ordering::SeqCst));
        ses_yoklama_zaman_asimi(Duration::from_secs(2), false, &eski);
        assert!(eski.load(Ordering::SeqCst));
        eski.store(false, Ordering::SeqCst);
        ses_yoklama_zaman_asimi(Duration::from_secs(2), true, &eski);
        assert!(!eski.load(Ordering::SeqCst));
    }

    #[test]
    fn kanit_onay_cevabi_saat_olcumunu_bozmaz() {
        let fark = AtomicI64::new(-42);
        let esitlendi = AtomicBool::new(false);
        saat_cevabini_isle(
            protokol::KANIT_SOR,
            kanit_iz("taze-kanit"),
            1_720_000_000_050,
            true,
            &AtomicBool::new(false),
            &AtomicBool::new(false),
            &AtomicBool::new(false),
            &fark,
            &esitlendi,
        );
        assert_eq!(fark.load(Ordering::Relaxed), -42);
        assert!(!esitlendi.load(Ordering::Relaxed));
    }
}

#[cfg(test)]
mod google_kanit_geri_cekilme_testleri {
    use super::*;
    use crate::google_baglanti::Kanit;

    fn ornek_kimlik(ilk: &str) -> GoogleKimlik {
        GoogleKimlik {
            yerel_host: "host".into(),
            sub: "sub".into(),
            son_kanit: Kanit(ilk.into()),
            bekleyen_kanit: None,
            son_istek: None,
            onay_destegi: None,
        }
    }

    #[test]
    fn kanit_bekleme_ustel_artar_ve_300_saniyede_tavan_yapar() {
        assert_eq!(kanit_bekleme(1), Duration::from_secs(5));
        assert_eq!(kanit_bekleme(2), Duration::from_secs(10));
        assert_eq!(kanit_bekleme(3), Duration::from_secs(20));
        assert_eq!(kanit_bekleme(4), Duration::from_secs(40));
        assert_eq!(kanit_bekleme(5), Duration::from_secs(80));
        assert_eq!(kanit_bekleme(6), Duration::from_secs(160));
        assert_eq!(kanit_bekleme(7), Duration::from_secs(300));
        assert_eq!(kanit_bekleme(8), Duration::from_secs(300));
        assert_eq!(kanit_bekleme(50), Duration::from_secs(300));
    }

    #[test]
    fn ayni_kanit_ustel_geri_cekilir_ve_ust_deneme_sinirinda_durur() {
        let mut gk = ornek_kimlik("t1");
        let t2 = Kanit("t2".into());
        let mut saat = std::time::Instant::now();

        assert!(gk.kanit_gonderilmeli_mi(&t2, saat));
        gk.kanit_gonderildi(t2.clone(), saat);
        assert_eq!(gk.bekleyen_kanit.as_ref().unwrap().deneme, 1);

        for (deneme, bekleme_sn) in [(2, 5u64), (3, 10), (4, 20), (5, 40), (6, 80), (7, 160), (8, 300)] {
            assert!(
                !gk.kanit_gonderilmeli_mi(&t2, saat + Duration::from_secs(bekleme_sn - 1)),
                "deneme {deneme}: {bekleme_sn} sn dolmadan gonderilmemeli"
            );
            saat += Duration::from_secs(bekleme_sn);
            assert!(
                gk.kanit_gonderilmeli_mi(&t2, saat),
                "deneme {deneme}: {bekleme_sn} sn dolunca gonderilmeli"
            );
            gk.kanit_gonderildi(t2.clone(), saat);
            assert_eq!(gk.bekleyen_kanit.as_ref().unwrap().deneme, deneme);
        }

        // Azami deneme sayısına ulaşınca aynı kanıt uzun süre geçse bile tekrar gönderilmez.
        assert!(!gk.kanit_gonderilmeli_mi(&t2, saat + Duration::from_secs(10_000)));
        // Yeni kanıt gelirse deneme sayacı sıfırlanır ve hemen gönderilebilir.
        let t3 = Kanit("t3".into());
        assert!(gk.kanit_gonderilmeli_mi(&t3, saat));
        gk.kanit_gonderildi(t3, saat);
        assert_eq!(gk.bekleyen_kanit.as_ref().unwrap().deneme, 1);
    }

    #[test]
    fn eski_host_kanit_yoklamasindan_sonra_ayni_kanit_tek_sefer_gonderilir() {
        let mut gk = ornek_kimlik("t1");
        let mut yanitlandi = false;
        // Eski host `SaatSor(KANIT_SOR)` yoklamasına normal saat damgası ile yanıt verir.
        gk.kanit_cevabini_isle(1_720_000_000_000, &mut yanitlandi, Some(Kanit("t1".into())));
        assert!(yanitlandi);
        assert_eq!(gk.onay_destegi, Some(false));

        let t2 = Kanit("t2".into());
        let simdi = std::time::Instant::now();
        assert!(gk.kanit_gonderilmeli_mi(&t2, simdi));
        gk.kanit_gonderildi(t2.clone(), simdi);
        assert_eq!(gk.son_kanit, t2);
        assert!(gk.bekleyen_kanit.is_none());
        assert!(!gk.kanit_gonderilmeli_mi(&t2, simdi + Duration::from_secs(600)));

        // Bekleyen kanıt varken eski host yanıtı gelirse de tekrarlama durur.
        let mut gk2 = ornek_kimlik("t1");
        let mut yanitlandi2 = false;
        gk2.kanit_gonderildi(t2.clone(), simdi);
        gk2.kanit_cevabini_isle(1_720_000_000_000, &mut yanitlandi2, Some(t2.clone()));
        assert_eq!(gk2.onay_destegi, Some(false));
        assert_eq!(gk2.son_kanit, t2);
        assert!(gk2.bekleyen_kanit.is_none());
    }

    #[test]
    fn yeni_host_kanit_yoklamasi_ve_onayi_duzgun_islenir() {
        let mut gk = ornek_kimlik("t1");
        let mut yanitlandi = false;
        gk.kanit_cevabini_isle(protokol::KANIT_SOR, &mut yanitlandi, Some(Kanit("t1".into())));
        assert!(yanitlandi);
        assert_eq!(gk.onay_destegi, Some(true));

        let t2 = Kanit("t2".into());
        let simdi = std::time::Instant::now();
        gk.kanit_gonderildi(t2.clone(), simdi);
        assert!(gk.bekleyen_kanit.is_some());
        gk.kanit_cevabini_isle(kanit_iz(&t2.0), &mut yanitlandi, Some(t2.clone()));
        assert_eq!(gk.son_kanit, t2);
        assert!(gk.bekleyen_kanit.is_none());
    }
}

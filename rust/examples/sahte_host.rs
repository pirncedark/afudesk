//! CI için sahte ekranlı host: her yeni kodu `<klasör>/kod.txt` dosyasına
//! "kod parola" olarak yazar, gelen her isteği kendisi onaylar ve olayları yazdırır.
//! Ekran yakalama yok (renk değiştiren sahte ekran), girdi uygulanmaz.
//!
//!   cargo run --release --example sahte_host -- <klasör>
use afudesk_core::{
    host::{self, HostAyar, HostKomut, HostOlay},
    platform::sahte::SahteFabrika,
    protokol::Izinler,
};
use std::{path::PathBuf, sync::Arc};

#[tokio::main]
async fn main() -> anyhow::Result<()> {
    let klasor = PathBuf::from(std::env::args().nth(1).unwrap_or_else(|| ".".into()));
    std::fs::create_dir_all(&klasor)?;
    let mut h = host::baslat(
        HostAyar {
            ad: "CI Sahte Host".into(),
            upnp: false,
            parola: String::new(),
            yalniz_yerel: false,
            dosya_klasoru: None,
            veri_klasoru: None,
            kod_acik: true,
        },
        Arc::new(SahteFabrika::new(640, 360)),
    )
    .await?;
    while let Some(o) = h.olaylar.recv().await {
        match &o {
            HostOlay::Hazir { kod, parola, .. } => {
                let gecici = klasor.join("kod.tmp");
                std::fs::write(&gecici, format!("{kod} {parola}"))?;
                std::fs::rename(&gecici, klasor.join("kod.txt"))?;
                println!("HAZIR");
            }
            HostOlay::Istek { ad, .. } => {
                println!("ISTEK {ad}");
                h.komut(HostKomut::Kabul(Izinler {
                    kontrol: true,
                    pano: false,
                    dosya: false,
                    oyun_kolu: false,
                }))
                .await;
            }
            HostOlay::Baglandi { .. } => println!("BAGLANDI"),
            HostOlay::Koptu { sebep } => println!("KOPTU {sebep}"),
            HostOlay::Hata(e) => println!("HATA {e}"),
            _ => {}
        }
    }
    Ok(())
}

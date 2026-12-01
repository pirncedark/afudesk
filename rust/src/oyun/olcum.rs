//! Oyun akisi sirasinda gercek ag gecikmesi olcumu.
//!
//! Moonlight Qt FPS/kod cozme istatistigini yalniz ekrandaki katmana verir; log ya da
//! stdout'a periyodik yazmaz, Sunshine'in da canli istatistik uc noktasi yoktur. Bu yuzden
//! yalniz dogrudan olculebilen deger uretilir: host portuna TCP baglanti kurma suresi.

use std::net::SocketAddr;
use std::time::{Duration, Instant};

use tokio::net::TcpStream;

/// Sunshine HTTP temel portu.
pub const SUNSHINE_PORT: u16 = 47989;

/// Hedefe TCP baglantisi kurma suresi (ms). Baglanamazsa ya da sure asilirsa `None`.
pub async fn tcp_rtt_ms(adres: SocketAddr, zaman_asimi: Duration) -> Option<u32> {
    let basla = Instant::now();
    let bag = tokio::time::timeout(zaman_asimi, TcpStream::connect(adres)).await;
    match bag {
        Ok(Ok(_)) => Some(basla.elapsed().as_millis().min(u128::from(u32::MAX)) as u32),
        _ => None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test]
    async fn yerel_dinleyiciye_rtt_olculur() {
        let dinleyici = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let adres = dinleyici.local_addr().unwrap();
        let rtt = tcp_rtt_ms(adres, Duration::from_secs(2)).await;
        assert!(rtt.is_some_and(|ms| ms < 1000), "rtt: {rtt:?}");
    }

    #[tokio::test]
    async fn kapali_porta_olcum_yok_doner() {
        let adres = {
            let d = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
            d.local_addr().unwrap()
        };
        assert_eq!(tcp_rtt_ms(adres, Duration::from_millis(500)).await, None);
    }
}

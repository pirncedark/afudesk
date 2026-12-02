//! Live Google authorization shared by host and viewer. No PIN or approval for
//! same-account members. Installing/removing an identity never changes old grants.
use crate::{
    google::{anahtar_nonce, DogrulamaHatasi, Dogrulanmis, Dogrulayici, Karar},
    google_drive::{drive_karari, CihazKaydi, DriveDizin},
};
use std::{
    collections::HashMap,
    fmt,
    sync::{Arc, OnceLock, RwLock},
};

#[derive(Clone, serde::Serialize, serde::Deserialize, PartialEq)]
pub struct Kanit(pub String);
impl fmt::Debug for Kanit {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("GoogleKaniti([gizli])")
    }
}
#[derive(Debug, PartialEq, Eq)]
pub struct YetkiSonucu {
    pub karar: Karar,
    pub ad: String,
    pub sub: String,
    pub exp: i64,
}

pub struct Erisim {
    pub hesap: Dogrulanmis,
    pub dizin: DriveDizin,
    pub cihaz: CihazKaydi,
    pub istemciler: Vec<String>,
    kanit: Kanit,
    #[cfg(test)]
    test_jwks: Option<String>,
    #[cfg(test)]
    test_saat: Option<Arc<std::sync::atomic::AtomicI64>>,
}
impl Erisim {
    /// The OAuth transaction must also check its exact random nonce before this
    /// call. Here the signed nonce additionally binds the two persistent keys.
    pub async fn yeni(
        id_token: String,
        access_token: String,
        istemciler: Vec<String>,
        cihaz: CihazKaydi,
    ) -> Result<Arc<Self>, DogrulamaHatasi> {
        let d = Dogrulayici::google_dan(istemciler.clone()).await?;
        let hesap = d.dogrula(&id_token, crate::kod::simdi())?;
        Self::kur(id_token, access_token, istemciler, cihaz, hesap)
    }

    /// The stored subject/nonce comes only from the encrypted local grant.
    /// This path is never used to verify an incoming peer's token.
    pub async fn yenilenmis(
        id_token: String,
        access_token: String,
        istemciler: Vec<String>,
        cihaz: CihazKaydi,
        sub: &str,
        nonce: &str,
    ) -> Result<Arc<Self>, DogrulamaHatasi> {
        let d = Dogrulayici::google_dan(istemciler.clone()).await?;
        let hesap = d.dogrula_yenileme(&id_token, crate::kod::simdi(), sub, nonce)?;
        Self::kur(id_token, access_token, istemciler, cihaz, hesap)
    }

    fn kur(
        id_token: String,
        access_token: String,
        istemciler: Vec<String>,
        mut cihaz: CihazKaydi,
        hesap: Dogrulanmis,
    ) -> Result<Arc<Self>, DogrulamaHatasi> {
        let bag = anahtar_nonce(&cihaz.host, &cihaz.izleyici);
        if !hesap.nonce().starts_with(&format!("{bag}.")) {
            return Err(DogrulamaHatasi);
        }
        cihaz.sub = hesap.sub().into();
        let dizin = DriveDizin::yeni(access_token, &hesap)?;
        Ok(Arc::new(Self {
            hesap,
            dizin,
            cihaz,
            istemciler,
            kanit: Kanit(id_token),
            #[cfg(test)]
            test_jwks: None,
            #[cfg(test)]
            test_saat: None,
        }))
    }

    #[cfg(test)]
    pub(crate) fn test_icin(
        id_token: String,
        dizin: DriveDizin,
        cihaz: CihazKaydi,
        istemciler: Vec<String>,
        jwks: String,
        saat: Arc<std::sync::atomic::AtomicI64>,
    ) -> Result<Arc<Self>, DogrulamaHatasi> {
        let d = Dogrulayici::yeni(istemciler.clone(), &jwks)?;
        let simdi = saat.load(std::sync::atomic::Ordering::Relaxed);
        let hesap = d.dogrula(&id_token, simdi)?;
        Ok(Arc::new(Self {
            hesap,
            dizin,
            cihaz,
            istemciler,
            kanit: Kanit(id_token),
            test_jwks: Some(jwks),
            test_saat: Some(saat),
        }))
    }

    pub fn simdi(&self) -> i64 {
        #[cfg(test)]
        if let Some(saat) = &self.test_saat {
            return saat.load(std::sync::atomic::Ordering::Relaxed);
        }
        crate::kod::simdi()
    }

    pub async fn yayinla(&self) -> Result<(), DogrulamaHatasi> {
        let simdi = self.simdi();
        if self.hesap.gecerlilik_sonu() <= simdi {
            return Err(DogrulamaHatasi);
        }
        let mut kayit = self.cihaz.clone();
        kayit.son_gorulme = simdi;
        self.dizin.yenile(&kayit).await
    }

    /// Fresh JWKS and fresh Drive membership. The peer-supplied name and sub do
    /// not participate in granting access. A directory outage rejects the call.
    pub async fn yetki(
        &self,
        kanit: &Kanit,
        uzak: &str,
    ) -> Result<(Karar, String), DogrulamaHatasi> {
        self.yetki_bilgisi(kanit, uzak)
            .await
            .map(|s| (s.karar, s.ad))
    }

    /// Like `yetki`, also returning the verified peer's subject and expiry so an
    /// active session can request and validate proof rotation before expiration.
    pub async fn yetki_bilgisi(
        &self,
        kanit: &Kanit,
        uzak: &str,
    ) -> Result<YetkiSonucu, DogrulamaHatasi> {
        #[cfg(test)]
        let d = match &self.test_jwks {
            Some(jwks) => Dogrulayici::yeni(self.istemciler.clone(), jwks)?,
            None => Dogrulayici::google_dan(self.istemciler.clone()).await?,
        };
        #[cfg(not(test))]
        let d = Dogrulayici::google_dan(self.istemciler.clone()).await?;
        let simdi = self.simdi();
        let liste = self.dizin.liste().await?;
        let karsi = d.dogrula_kanit(
            &kanit.0,
            simdi,
            self.hesap.sub(),
            uzak,
            &liste,
        )?;
        if self.hesap.sub() != karsi.sub() {
            return Ok(YetkiSonucu {
                karar: Karar::OnaySor,
                ad: String::new(),
                sub: karsi.sub().to_owned(),
                exp: karsi.gecerlilik_sonu(),
            });
        }
        // A removed/disabled local device cannot keep hosting from memory.
        let simdi = self.simdi();
        if !liste.iter().any(|k| {
            k.host == self.cihaz.host
                && k.izleyici == self.cihaz.izleyici
                && k.erisim
                && k.guncel(self.hesap.sub(), simdi)
        }) {
            return Err(DogrulamaHatasi);
        }
        let karar = drive_karari(&self.hesap, Ok(&karsi), uzak, &liste, simdi);
        let ad = liste
            .iter()
            .find(|k| k.izleyici == uzak)
            .map(|k| k.ad.clone())
            .unwrap_or_default();
        Ok(YetkiSonucu {
            karar,
            ad,
            sub: karsi.sub().to_owned(),
            exp: karsi.gecerlilik_sonu(),
        })
    }

    pub fn kanit(&self) -> Kanit {
        self.kanit.clone()
    }
}
fn kayitlar() -> &'static RwLock<HashMap<String, Arc<Erisim>>> {
    static K: OnceLock<RwLock<HashMap<String, Arc<Erisim>>>> = OnceLock::new();
    K.get_or_init(Default::default)
}
pub fn etkinlestir(erisim: Arc<Erisim>) {
    kayitlar()
        .write()
        .expect("google lock")
        .insert(erisim.cihaz.host.clone(), erisim);
}
pub fn kapat(host: &str) {
    kayitlar().write().expect("google lock").remove(host);
}
pub fn bul(host: &str) -> Option<Arc<Erisim>> {
    kayitlar().read().expect("google lock").get(host).cloned()
}

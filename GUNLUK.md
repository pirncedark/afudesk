2026-11-30 · beyaz ekran kök neden (debugDisposed release'te hata) + sarı-siyah cam tema · v1.10.20
2026-11-30 · release-güvenli görüntü kontrolü (clone) + profile oturum testi 9/9 · v1.10.21
2026-11-30 · ipucu alt çubuğu kapatmıyor (UX) · v1.10.22
2026-11-30 · geri çıkınca tekrar bağlanamama: kapat() Tokio dışı panik + kilit zehirlenmesi düzeltildi · v1.10.23
2026-11-30 · Oyun Modu A2.0: LICENSE-MIT + THIRD_PARTY_NOTICES + Android Google girişi tarayıcı OAuth PKCE (Custom Tabs, GMS kaldırıldı) · feature/game-mode
2026-11-30 · geri çıkınca tekrar bağlanamama düzeltildi + kabul testleri geçti · v1.10.23 yayında
2026-12-01 · masaüstü AfuDeskLauncher kök neden düzeltmesi (gerçek JSON ayrıştırıcı, açılış + 30 dk periyodik güncelleme, yedekli/rollback kurulum, otomatik yeniden açılış, release.yml Windows paketine launcher dahil) · fix/masaustu-guncelleme (launcher 16/16, guncelleme_test 19/19)
2026-12-01 · WGC on_closed/xcap yedeği, zehirli kilit kurtarma, MTA spawn_blocking cable_var, ölü mikrofon işçisi temizliği · 216/216 Rust testi geçti
2026-12-01 · host KOD_ACIK, FIFO girdi kuyruğu, RustMotor dispose/teardown, Android mikrofon/pano/cache düzeltmeleri · cargo 17/17, flutter 236/236, kotlin ok (tek commit, push yok)
2026-12-01 · Glory Glass ekranları, uygulama ikonları ve bağlantı denetimleri tamamlandı · Flutter 3.44.9 analizi temiz, 243 test geçti.
2026-12-01 · 1.10.24: Glory Glass sarı-siyah tema + masaüstü launcher oto güncelleme + Codex 4'lü taramanın 41 düzeltmesi (Sonnet) · rust 216, köprü 18, flutter 23/24 dosya
2026-12-01 · 1.10.25: release/1.10.24 birleşti, Oyun Modu kartı + Glory Glass oyun/Sunshine ekranları, sahte ölçüm kaldırıldı · feature/game-mode (push yok)
2026-12-01 · Windows başlık çubuğu Glory Glass sarı-siyah (DWM) · derleme geçti, görsel test yok (feature/game-mode, push yok)
2026-12-01 · AfuDesk Oyun Modu: gercek RTT olcumu (TCP 47989) + Ctrl+F gosterge + Moonlight performans katmani · commit feature/game-mode
2026-12-01 · AfuDesk Sunshine sayfasına servis durmuşken 'Sunshine'ı başlat' düğmesi (UAC runas sc start) · commit feature/game-mode (push yok)
2026-12-01 · AfuDesk 1.10.25 tarama bulguları (1-10) düzeltildi · feature/game-mode commit, push yok
2026-12-01 · AfuDesk oyun/sunshine tarama-2 bulguları düzeltildi (rust 1-8, ui 5/6/8/10) · feature/game-mode commit, push yok
2026-12-01 · AfuDesk Android Google girisi bulgulari 1,2,3,4,7,9 duzeltildi · fix/google-android commit, push yok
2026-12-01 · AfuDesk 1.10.25 3. tur tarama bulgulari duzeltildi (nonce, istemci, singleTop, oyun IP) · commit 3tur
2026-12-01 · AfuDesk: kopuk sonrası Yeniden bağlan (host devam penceresi) + Bağlantıyı kes cam stil · commit yerel, push yok
2026-12-01 · AfuDesk 4. tur: 6 bulgu (kanıt nonce, android_sessiz, yenileme birleştirme, istemci sınırı, release env, yerel IP) · commit
2026-12-02 · AfuDesk Windows başlık+üst bant birleştirildi (native NCCALCSIZE + afudesk/pencere) · feature/game-mode commit
2026-12-02 · AfuDesk 5. tur tarama: oturum nesli/duraklat BEKLEYEN, init_app temizlik, android_sessiz Türkçe mesaj · commit sonrası bkz git log
2026-12-02 · AfuDesk 6. tur A: Flutter paket önbelleği onarıldı, iki Windows eklentisinin kaydı doğrulandı. B için kurulum çağrısını köprüye ekleme izni bekleniyor.
2026-12-02 · AfuDesk 6. tur A+B+C: Windows eklenti kaydı + Sunshine sabit sürüm oto kurulum (v2026.914.233613) + Codex 11 & Gemini 9 bulgu · feature/game-mode (rust 242, köprü 33, launcher 23, flutter 285, windows release ok)
2026-12-02 · Oyun yayınını hazırla düğmesi yeni ve kurulu Sunshine için eşleştirme ayarını tek Windows onayıyla yapar.
2026-12-02 · AfuDesk 7. tur Codex tarama bulguları (1-8) düzeltildi ve testlendi · feature/game-mode (rust 253, köprü 33, launcher 27, flutter 286, windows release ok)
2026-12-02 · AfuDesk 7. tur Gemini tarama bulguları (1-9) düzeltildi ve testlendi · feature/game-mode (flutter analyze 0, flutter 296/296, android kotlin+dex ok)
2026-12-02 · AfuDesk 8. tur Gemini tarama bulgularını (1-9) düzeltildi ve testlendi (host erişim/nabız, motor nesli, G7/rotation, atomik başlatıcı) · feature/game-mode (kopru 38/38, flutter analyze 0, ilgili flutter testleri + compileDebugKotlin ok)
2026-12-02 · Sunshine eşleştirmesinde kullanıcı adı/parola kaldırıldı; tek UAC ile --creds + DPAPI saklama ve 401/yeniden hazırla akışı eklendi · feature/game-mode (rust 257, kopru 38, flutter analyze 0, flutter 310/310, windows release ok)
2026-12-02 · AfuDesk 8. tur Codex bulguları (5,6,7) düzeltildi ve testlendi; bulgu 2 için izleyici.rs/protokol.rs izni bekleniyor · feature/game-mode (rust 257, kopru 38, launcher 29, flutter analyze 0, flutter 301/301, windows release ok)
2026-12-02 · AfuDesk 8. tur Codex bulguları (1-4 ve 7 sertleştirmesi) tamamlandı: elle giriş kilit/nabız, QUIC Google kanıt yenileme, Sunshine eksik servis MSI onarımı/özel dizin yolu, terminal boyut sınırı · feature/game-mode (rust 254+2 ignored, kopru 38, launcher 29, flutter analyze 0, ilgili flutter + windows release + android kotlin ok)
2026-12-02 · AfuDesk 9. tur Gemini A bulguları (1-3) düzeltildi: duraklat/tekrar giriş host senkronu, ağsız açılışta ölü HOST temizliği + boş adres erisim=false + geri çekilmeli yeniden deneme, HOST_NESLI ile hostDurdur/hostBaslat yarışı · feature/game-mode (kopru 42/42, rust 254+2 ignored, flutter analyze 0, ilgili flutter 59/59 + android rust check + windows release ok)
2026-12-02 · AfuDesk 9. tur Rust bulguları (sunshine temp, kanıt yeniden gönderme, saat toleransı) kodlandı; lib 244/244+5 ignored, kopru cargo check ok · yarım: rust/tests/google_drive.rs:156 (+=1 -> +=121) izni bekleniyor
2026-12-02 · AfuDesk 10. tur Dart bulguları (1-4) düzeltildi (KOD_ACIK sırası, duraklat sonrası _hostTekrarPlanla engeli, Ayarlar arkaPlanTercihi, cikisYap/yenile oturum nesli koruması) · feature/game-mode (flutter analyze 0, 8 test dosyası 87/87 geçti)
2026-12-02 · AfuDesk 10. tur Rust bulguları (KANIT_SOR tel uyumu, üstel geri çekilme/deneme sınırı, Devam penceresi MerhabaGoogle kilidi, std::net::TcpListener loopback) düzeltildi · feature/game-mode (lib 220+32 uctan_uca, entegrasyon 22/22, kopru cargo check ok)
2026-12-02 · AfuDesk 11. tur Dart bulguları (1-2) düzeltildi (cikisYap/girisYap yerel temizlik+cikis siralamasi, BaglantiVerSayfasi durdu olayi, motor durdu korumasi) · feature/game-mode (flutter analyze 0, 9 test dosyası geçti)
2026-12-02 · AfuDesk 11. tur Rust/köprü bulguları (ISLEM kilidi dışı OAuth kod_bekle+iptal, IZLEYICI_NESLI ve akış çıkışı temizliği) düzeltildi · feature/game-mode (kopru 48/48, rust entegrasyon 22/22, android cargo check ok)
2026-12-02 · AfuDesk 12. tur Dart/Android bulguları (1-4) düzeltildi. Çıkışta kasa sırası, host durunca cihaz listesinin güncellenmesi, Android çıkışını yeniden deneme ve klavye yön tuşları. Flutter 89/89, analyze temiz, Kotlin derlendi.
2026-12-02 · AfuDesk 12. tur Rust/köprü bulguları (1-3) düzeltildi (izleyici nesli+take aynı kilitte, oyun kolu izni oturuma ait/nesil kontrollü, Google tamamla kayıt öncesi MOTOR_NESLI kontrolü) · feature/game-mode (kopru 51/51, cargo check ok)
2026-12-02 · Çevrimdışı kök neden: yerel derleme Google env'siz (G2); env kaydedildi, Google'lı derleme açıldı, giriş geri geldi
2026-12-02 · 12. tur 7/7 düzeltildi (cf824b9, 9795344); tasarım+motion görevi hazır, 13. tur 3 Ara 00:14 Codex'e zamanlandı
2026-12-03 · Bağlanma ve oturum kartlarına altın halka ve hareketi azaltma desteği eklendi; Flutter 3.44.9 analiz temiz, 336 test geçti (3c45473 / 2750654).
2026-12-03 | AfuDesk 1.10.25 release notes ready; versionCode 39, v1.10.25 release pipeline.
2026-12-03 | Android Google sign-in restored to the native registered-account picker; root cause bd2dcad moved Android to browser PKCE.

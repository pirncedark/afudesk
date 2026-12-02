# AfuDesk · 3 Aralık 2026

Windows üzerinde Flutter 3.44.9 ile analiz temiz geçti ve 336 test tamamlandı. Doğrulama, CI ile aynı sürümde, dalın kayıtlı bağımlılık kilidiyle (`flutter pub get --enforce-lockfile`) ayrı bir çalışma kopyasında yapıldı. Commit öncesi değişen Dart dosyalarının özetleri bu kopyayla karşılaştırıldı.

| Dal | Test edilen kod |
| --- | --- |
| feature/game-mode | `3c4547317fabf29b3e1f0818f13424c321457c3d` |
| feature/tasarim-sade | `27506542cca3829d86c1dd4096999d0856653b9d` |

## Arayüz

Bağlanma formu, onay ve oturum sonuç kartları 240 ms boyunca easeOutCubic ile belirir, büyür ve 8 piksel kayar. Bağlan ve yeniden bağlan düğmelerinin içeriği basıldığında küçülür. Bağlantıyı kes düğmesinin altın metni, cam zemini ve kenarı tema üzerinden doğrulanır.

İlk görüntü ve onay beklenirken altın halka nabız gibi hareket eder. Sistem hareketi azaltınca kart doğrudan görünür, halka sabit kalır. Canlı uzak görüntü ve girdi alanı geçişin dışında tutulur. Fiziksel cihazda kare hızı ölçülmedi.

[Onay bekleme · önce](docs/ekranlar/onay_halka_once.png) · [Onay bekleme · sonra](docs/ekranlar/onay_halka.png)

## İlk toplu koşu

Yerel Flutter 3.47.5 ile eski kırmızı beklentisi başarısız oldu. Windows uygulama günlüğü birden fazla flutter_tester.exe çökmesi kaydetti (0xc0000005). Yaşam döngüsü dosyası ayrı çalıştırıldığında 12 test geçti. Seri toplu koşuda da kesintiler görüldü. Aşağıdaki satırlar ilk koşudaki hataları ve tamamlanamayan testleri gösterir.

```text
00:06 +155 -1: D:/Masaustu/afuproject/AfuDesk_wt_oyun/app/test/glory_glass_test.dart: Yeni eklenen UI ozellikleri oturum: Baglantiyi kes dugmesi cam zeminli kirmizi metin, dolgusuz [E]
00:08 +196 -2: loading D:/Masaustu/afuproject/AfuDesk_wt_oyun/app/test/oturum_yasam_dongusu_test.dart [E]
  Failed to load "D:/Masaustu/afuproject/AfuDesk_wt_oyun/app/test/oturum_yasam_dongusu_test.dart": Connection closed before test suite loaded.
00:14 +277 -2: D:/Masaustu/afuproject/AfuDesk_wt_oyun/app/test/gorsel_paylas_test.dart: paylasim kanali gorseli mevcut aktarimla gonderir - did not complete [E]
00:14 +277 -2: D:/Masaustu/afuproject/AfuDesk_wt_oyun/app/test/gorsel_paylas_test.dart: soguk baslangic gorseli baglanti ve izin bekler - did not complete [E]
00:14 +277 -2: D:/Masaustu/afuproject/AfuDesk_wt_oyun/app/test/gorsel_paylas_test.dart: aktif aktarim varken gorseller sirayla gonderilir - did not complete [E]
00:14 +277 -2: D:/Masaustu/afuproject/AfuDesk_wt_oyun/app/test/gorsel_paylas_test.dart: dugme yalniz gorsel secimini ister - did not complete [E]
00:14 +277 -2: D:/Masaustu/afuproject/AfuDesk_wt_oyun/app/test/gorsel_paylas_test.dart: oturum ekrani yokken gelen paylasim kaybolmaz - did not complete [E]
00:14 +277 -2: D:/Masaustu/afuproject/AfuDesk_wt_oyun/app/test/gorsel_paylas_test.dart: yeniden baglanirken gorsel bekler - did not complete [E]
00:14 +277 -2: D:/Masaustu/afuproject/AfuDesk_wt_oyun/app/test/gorsel_paylas_test.dart: basarisiz aktarim basari mesaji gostermez - did not complete [E]
00:14 +277 -2: D:/Masaustu/afuproject/AfuDesk_wt_oyun/app/test/guncelleme_test.dart: Yeni sürüm şeridi Ayarlar açar - did not complete [E]
00:14 +277 -2: D:/Masaustu/afuproject/AfuDesk_wt_oyun/app/test/guncelleme_test.dart: Yeni surum yoksa kart yer kaplamaz - did not complete [E]
00:14 +277 -2: D:/Masaustu/afuproject/AfuDesk_wt_oyun/app/test/guncelleme_test.dart: Ayarlar denetimi ana ekrandaki şeridi de yeniler - did not complete [E]
00:14 +277 -2: D:/Masaustu/afuproject/AfuDesk_wt_oyun/app/test/guncelleme_test.dart: Giriş ekranındaki dişli güncelleme olmasa da görünür ve denetler - did not complete [E]
00:14 +277 -2: D:/Masaustu/afuproject/AfuDesk_wt_oyun/app/test/guncelleme_test.dart: Izin yonlendirmesi ve genel hata mesaji - did not complete [E]
00:14 +277 -2: D:/Masaustu/afuproject/AfuDesk_wt_oyun/app/test/guncelleme_test.dart: sayısal sürüm karşılaştırması ve ön sürüm reddi - did not complete [E]
00:14 +277 -2: D:/Masaustu/afuproject/AfuDesk_wt_oyun/app/test/guncelleme_test.dart: yalnız platform paketi ve özeti birlikteyse sunulur - did not complete [E]
00:14 +277 -2: D:/Masaustu/afuproject/AfuDesk_wt_oyun/app/test/guncelleme_test.dart: taslak, ön sürüm, eski sürüm ve yabancı adres reddedilir - did not complete [E]
00:14 +277 -2: D:/Masaustu/afuproject/AfuDesk_wt_oyun/app/test/arayuz_test.dart: Kayıtlı cihazlar arka planda kayıtlı cihaz isteği onay penceresi açar (Bağlantı ver kapalıyken) - did not complete [E]
00:14 +277 -2: D:/Masaustu/afuproject/AfuDesk_wt_oyun/app/test/arayuz_test.dart: Kayıtlı cihazlar arka plan isteği reddedilebilir; kodla gelen istekte rozet yok - did not complete [E]
00:14 +277 -2: D:/Masaustu/afuproject/AfuDesk_wt_oyun/app/test/arayuz_test.dart: Kayıtlı cihazlar kayıt olunca oturumda bildirilir - did not complete [E]
00:14 +277 -2: D:/Masaustu/afuproject/AfuDesk_wt_oyun/app/test/arayuz_test.dart: Kayıtlı cihazlar göreli zaman - did not complete [E]
00:14 +277 -2: D:/Masaustu/afuproject/AfuDesk_wt_oyun/app/test/arayuz_test.dart: Yardımcılar tuş adları - did not complete [E]
00:14 +277 -2: D:/Masaustu/afuproject/AfuDesk_wt_oyun/app/test/arayuz_test.dart: Yardımcılar dosya adı ve boyut metni - did not complete [E]
00:14 +277 -2: D:/Masaustu/afuproject/AfuDesk_wt_oyun/app/test/arayuz_test.dart: Yardımcılar hata metni temizlenir - did not complete [E]
00:14 +277 -2: D:/Masaustu/afuproject/AfuDesk_wt_oyun/app/test/terminal_modu_test.dart: terminal listesi secim ve baglanti kopusunu yonetir - did not complete [E]
00:14 +277 -2: D:/Masaustu/afuproject/AfuDesk_wt_oyun/app/test/terminal_modu_test.dart: bos listeden yeni terminal acilir - did not complete [E]
00:14 +277 -2: D:/Masaustu/afuproject/AfuDesk_wt_oyun/app/test/terminal_modu_test.dart: geciken host onayi kapatilir - did not complete [E]
00:14 +277 -2: D:/Masaustu/afuproject/AfuDesk_wt_oyun/app/test/terminal_modu_test.dart: terminal yoksa dogrudan acik pencereler listelenir ve secilen pencere acilir - did not complete [E]
00:14 +277 -2: D:/Masaustu/afuproject/AfuDesk_wt_oyun/app/test/terminal_modu_test.dart: pencere boyutu telefon yonunu korur Size(390.0, 844.0) - did not complete [E]
00:14 +277 -2: D:/Masaustu/afuproject/AfuDesk_wt_oyun/app/test/terminal_modu_test.dart: pencere boyutu telefon yonunu korur Size(844.0, 390.0) - did not complete [E]
00:14 +277 -2: D:/Masaustu/afuproject/AfuDesk_wt_oyun/app/test/terminal_modu_test.dart: on gecis ayni baglantiyi korur - did not complete [E]
00:14 +277 -2: D:/Masaustu/afuproject/AfuDesk_wt_oyun/app/test/terminal_modu_test.dart: oturum kapanirken bas konus Space birakilir - did not complete [E]
00:14 +277 -2: D:/Masaustu/afuproject/AfuDesk_wt_oyun/app/test/terminal_modu_test.dart: hem terminal hem pencere varsa gecis dugmesi ile diger pencereler gorulebilir - did not complete [E]
00:14 +277 -2: D:/Masaustu/afuproject/AfuDesk_wt_oyun/app/test/terminal_modu_test.dart: dokunmatik cubuk uzerindeki konusma modu dugmesi modu degistirir - did not complete [E]
00:14 +277 -2: D:/Masaustu/afuproject/AfuDesk_wt_oyun/app/test/terminal_modu_test.dart: mikrofon aninda Space gonderir ve ayri dugme yoktur - did not complete [E]
00:14 +277 -2: D:/Masaustu/afuproject/AfuDesk_wt_oyun/app/test/terminal_modu_test.dart: mikrofon ikinci parmakla erken birakilmaz - did not complete [E]
00:14 +277 -2: D:/Masaustu/afuproject/AfuDesk_wt_oyun/app/test/terminal_modu_test.dart: terminal kapanirken mikrofon Space birakilir - did not complete [E]
00:14 +277 -2: D:/Masaustu/afuproject/AfuDesk_wt_oyun/app/test/terminal_modu_test.dart: Ctrl+c sirasi dogru (Ctrl acik: false) - did not complete [E]
00:14 +277 -2: D:/Masaustu/afuproject/AfuDesk_wt_oyun/app/test/terminal_modu_test.dart: Ctrl+c sirasi dogru (Ctrl acik: true) - did not complete [E]
00:14 +277 -2: D:/Masaustu/afuproject/AfuDesk_wt_oyun/app/test/terminal_modu_test.dart: Ctrl+p sirasi dogru (Ctrl acik: false) - did not complete [E]
00:14 +277 -2: D:/Masaustu/afuproject/AfuDesk_wt_oyun/app/test/terminal_modu_test.dart: Ctrl+p sirasi dogru (Ctrl acik: true) - did not complete [E]
00:14 +277 -2: D:/Masaustu/afuproject/AfuDesk_wt_oyun/app/test/terminal_modu_test.dart: active microphone repeats stop on back - did not complete [E]
00:14 +277 -2: D:/Masaustu/afuproject/AfuDesk_wt_oyun/app/test/terminal_modu_test.dart: active microphone repeats stop on disconnect - did not complete [E]
00:14 +277 -2: D:/Masaustu/afuproject/AfuDesk_wt_oyun/app/test/terminal_modu_test.dart: active microphone repeats stop on background - did not complete [E]
00:14 +277 -2: D:/Masaustu/afuproject/AfuDesk_wt_oyun/app/test/terminal_modu_test.dart: active microphone repeats stop on dispose - did not complete [E]
00:14 +277 -2: D:/Masaustu/afuproject/AfuDesk_wt_oyun/app/test/terminal_modu_test.dart: gorsel yapistir dugmesi dosya izniyle metin yapistirir - did not complete [E]
00:14 +277 -2: D:/Masaustu/afuproject/AfuDesk_wt_oyun/app/test/terminal_modu_test.dart: gorsel yapistir dugmesi panodaki gorseli dosya olarak gonderir - did not complete [E]
00:14 +277 -2: Some tests failed.
```

## flutter analyze --no-pub

```text
Analyzing app...
No issues found! (ran in 19.5s)
```

## flutter test --no-pub --reporter expanded

```text
00:00 +0: loading C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/arayuz_test.dart
00:00 +0: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/arayuz_test.dart: Ana ekran iki seçenek ve Afu uygulamaları görünür
00:00 +1: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/arayuz_test.dart: Ana ekran iki seçenek ve Afu uygulamaları görünür
00:00 +2: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/arayuz_test.dart: Ana ekran iki seçenek ve Afu uygulamaları görünür
00:00 +3: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/arayuz_test.dart: Ana ekran iki seçenek ve Afu uygulamaları görünür
00:00 +4: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/arayuz_test.dart: Ana ekran iki seçenek ve Afu uygulamaları görünür
00:00 +5: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/arayuz_test.dart: Ana ekran iki seçenek ve Afu uygulamaları görünür
00:00 +6: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/arayuz_test.dart: Ana ekran iki seçenek ve Afu uygulamaları görünür
00:00 +7: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/arayuz_test.dart: Ana ekran iki seçenek ve Afu uygulamaları görünür
00:00 +8: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/arayuz_test.dart: Ana ekran iki seçenek ve Afu uygulamaları görünür
00:00 +9: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/arayuz_test.dart: Ana ekran iki seçenek ve Afu uygulamaları görünür
00:00 +10: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/arayuz_test.dart: Ana ekran iki seçenek ve Afu uygulamaları görünür
00:00 +11: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/arayuz_test.dart: Ana ekran iki seçenek ve Afu uygulamaları görünür
00:00 +12: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/arayuz_test.dart: Ana ekran iki seçenek ve Afu uygulamaları görünür
00:00 +13: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/ayarlar_test.dart: üç standart kart görünür, Windows paylaşımında APK seçeneği yok
00:00 +14: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/ayarlar_test.dart: üç standart kart görünür, Windows paylaşımında APK seçeneği yok
00:00 +15: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/ayarlar_test.dart: üç standart kart görünür, Windows paylaşımında APK seçeneği yok
00:00 +16: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/ayarlar_test.dart: üç standart kart görünür, Windows paylaşımında APK seçeneği yok
00:00 +17: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/ayarlar_test.dart: üç standart kart görünür, Windows paylaşımında APK seçeneği yok
00:00 +18: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/ayarlar_test.dart: üç standart kart görünür, Windows paylaşımında APK seçeneği yok
00:00 +19: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/ayarlar_test.dart: üç standart kart görünür, Windows paylaşımında APK seçeneği yok
00:00 +20: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/ayarlar_test.dart: üç standart kart görünür, Windows paylaşımında APK seçeneği yok
00:00 +21: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/ayarlar_test.dart: üç standart kart görünür, Windows paylaşımında APK seçeneği yok
00:00 +22: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/ayarlar_test.dart: üç standart kart görünür, Windows paylaşımında APK seçeneği yok
00:00 +23: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/ayarlar_test.dart: üç standart kart görünür, Windows paylaşımında APK seçeneği yok
00:00 +24: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/ayarlar_test.dart: üç standart kart görünür, Windows paylaşımında APK seçeneği yok
00:01 +25: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/ayarlar_test.dart: üç standart kart görünür, Windows paylaşımında APK seçeneği yok
00:01 +26: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/ayarlar_test.dart: üç standart kart görünür, Windows paylaşımında APK seçeneği yok
00:01 +27: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/ayarlar_test.dart: üç standart kart görünür, Windows paylaşımında APK seçeneği yok
00:01 +28: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/baglanti_ver_test.dart: durdu olayı kod ve parola ekranını temizleyip durdu durumunu gösterir
00:01 +29: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/baglanti_ver_test.dart: durdu olayı kod ve parola ekranını temizleyip durdu durumunu gösterir
00:01 +30: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/baglanti_ver_test.dart: durdu olayı kod ve parola ekranını temizleyip durdu durumunu gösterir
00:01 +31: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/cihaz_listesi_test.dart: kayitli ad değiştirme, silme ve Açık göstergesi
00:01 +32: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/cihaz_listesi_test.dart: kayitli ad değiştirme, silme ve Açık göstergesi
00:01 +33: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/cihaz_listesi_test.dart: kayitli ad değiştirme, silme ve Açık göstergesi
00:01 +34: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/cihaz_listesi_test.dart: kayitli ad değiştirme, silme ve Açık göstergesi
00:01 +35: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/cihaz_listesi_test.dart: kayitli ad değiştirme, silme ve Açık göstergesi
00:01 +36: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/cihaz_listesi_test.dart: kayitli ad değiştirme, silme ve Açık göstergesi
00:01 +37: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/cihaz_listesi_test.dart: kayitli ad değiştirme, silme ve Açık göstergesi
00:01 +38: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/cihaz_listesi_test.dart: kayitli ad değiştirme, silme ve Açık göstergesi
00:01 +39: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/cihaz_listesi_test.dart: kayitli ad değiştirme, silme ve Açık göstergesi
00:01 +40: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/cihaz_listesi_test.dart: kayitli ad değiştirme, silme ve Açık göstergesi
00:01 +41: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/cihaz_listesi_test.dart: kayitli ad değiştirme, silme ve Açık göstergesi
00:01 +42: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/cihaz_listesi_test.dart: kayitli ad değiştirme, silme ve Açık göstergesi
00:01 +43: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/cihaz_listesi_test.dart: kayitli ad değiştirme, silme ve Açık göstergesi
00:01 +44: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/cihaz_listesi_test.dart: kayitli ad değiştirme, silme ve Açık göstergesi
00:01 +45: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/cihaz_listesi_test.dart: kayitli ad değiştirme, silme ve Açık göstergesi
00:01 +46: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/cihaz_listesi_test.dart: kayitli ad değiştirme, silme ve Açık göstergesi
00:02 +47: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/cihaz_listesi_test.dart: kayitli ad değiştirme, silme ve Açık göstergesi
00:02 +48: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/cihaz_listesi_test.dart: kayitli ad değiştirme, silme ve Açık göstergesi
00:02 +49: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/cihaz_listesi_test.dart: kayitli ad değiştirme, silme ve Açık göstergesi
00:02 +50: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/cihaz_listesi_test.dart: kayitli ad değiştirme, silme ve Açık göstergesi
00:02 +51: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/cihaz_listesi_test.dart: kayitli ad değiştirme, silme ve Açık göstergesi
00:02 +52: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/dokunmatik_arayuz_test.dart: zoom ipucu ilk oturumda bir kez gösterilir
00:02 +53: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/dokunmatik_arayuz_test.dart: zoom ipucu ilk oturumda bir kez gösterilir
00:02 +54: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/dokunmatik_arayuz_test.dart: zoom ipucu ilk oturumda bir kez gösterilir
00:02 +55: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/dokunmatik_arayuz_test.dart: zoom ipucu ilk oturumda bir kez gösterilir
00:02 +56: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/dokunmatik_arayuz_test.dart: zoom ipucu ilk oturumda bir kez gösterilir
00:02 +57: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/dokunmatik_arayuz_test.dart: zoom ipucu ilk oturumda bir kez gösterilir
00:02 +58: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/dokunmatik_arayuz_test.dart: zoom ipucu ilk oturumda bir kez gösterilir
00:02 +59: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/dokunmatik_arayuz_test.dart: zoom ipucu ilk oturumda bir kez gösterilir
00:02 +60: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/dokunmatik_arayuz_test.dart: zoom ipucu ilk oturumda bir kez gösterilir
00:02 +61: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/dokunmatik_arayuz_test.dart: zoom ipucu ilk oturumda bir kez gösterilir
00:02 +62: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/dokunmatik_arayuz_test.dart: zoom ipucu ilk oturumda bir kez gösterilir
00:02 +63: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/dokunmatik_arayuz_test.dart: zoom ipucu ilk oturumda bir kez gösterilir
00:02 +64: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/dokunmatik_arayuz_test.dart: zoom ipucu ilk oturumda bir kez gösterilir
00:02 +65: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/dokunmatik_arayuz_test.dart: zoom ipucu ilk oturumda bir kez gösterilir
00:02 +66: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/dokunmatik_arayuz_test.dart: zoom ipucu ilk oturumda bir kez gösterilir
00:03 +67: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/dokunmatik_arayuz_test.dart: zoom ipucu ilk oturumda bir kez gösterilir
00:03 +68: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/dokunmatik_arayuz_test.dart: zoom ipucu ilk oturumda bir kez gösterilir
00:03 +69: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/dokunmatik_arayuz_test.dart: zoom ipucu ilk oturumda bir kez gösterilir
00:03 +70: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/dokunmatik_arayuz_test.dart: zoom ipucu ilk oturumda bir kez gösterilir
00:03 +71: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/dokunmatik_arayuz_test.dart: zoom ipucu ilk oturumda bir kez gösterilir
00:03 +72: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/geri_tekrar_baglan_test.dart: geri çıkıp aynı bilgisayara tekrar bağlanılır
00:03 +73: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/geri_tekrar_baglan_test.dart: geri çıkıp aynı bilgisayara tekrar bağlanılır
00:03 +74: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/geri_tekrar_baglan_test.dart: geri çıkıp aynı bilgisayara tekrar bağlanılır
00:03 +75: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/geri_tekrar_baglan_test.dart: geri çıkıp aynı bilgisayara tekrar bağlanılır
00:03 +76: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/geri_tekrar_baglan_test.dart: geri çıkıp aynı bilgisayara tekrar bağlanılır
00:03 +77: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/geri_tekrar_baglan_test.dart: geri çıkıp aynı bilgisayara tekrar bağlanılır
00:03 +78: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/geri_tekrar_baglan_test.dart: geri çıkıp aynı bilgisayara tekrar bağlanılır
00:03 +79: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/geri_tekrar_baglan_test.dart: geri çıkıp aynı bilgisayara tekrar bağlanılır
00:03 +80: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/geri_tekrar_baglan_test.dart: geri çıkıp aynı bilgisayara tekrar bağlanılır
00:03 +81: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/geri_tekrar_baglan_test.dart: geri çıkıp aynı bilgisayara tekrar bağlanılır
00:03 +82: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/geri_tekrar_baglan_test.dart: geri çıkıp aynı bilgisayara tekrar bağlanılır
00:03 +83: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/geri_tekrar_baglan_test.dart: geri çıkıp aynı bilgisayara tekrar bağlanılır
00:03 +84: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/geri_tekrar_baglan_test.dart: geri çıkıp aynı bilgisayara tekrar bağlanılır
00:03 +85: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/geri_tekrar_baglan_test.dart: geri çıkıp aynı bilgisayara tekrar bağlanılır
00:04 +86: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/geri_tekrar_baglan_test.dart: geri çıkıp aynı bilgisayara tekrar bağlanılır
00:04 +87: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/geri_tekrar_baglan_test.dart: geri çıkıp aynı bilgisayara tekrar bağlanılır
00:04 +88: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/geri_tekrar_baglan_test.dart: geri çıkıp aynı bilgisayara tekrar bağlanılır
00:04 +89: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/geri_tekrar_baglan_test.dart: geri çıkıp aynı bilgisayara tekrar bağlanılır
00:04 +90: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/geri_tekrar_baglan_test.dart: geri çıkıp aynı bilgisayara tekrar bağlanılır
00:04 +91: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/geri_tekrar_baglan_test.dart: geri çıkıp aynı bilgisayara tekrar bağlanılır
00:04 +92: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/geri_tekrar_baglan_test.dart: geri çıkıp aynı bilgisayara tekrar bağlanılır
00:04 +93: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/geri_tekrar_baglan_test.dart: geri çıkıp aynı bilgisayara tekrar bağlanılır
00:04 +94: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/geri_tekrar_baglan_test.dart: geri çıkıp aynı bilgisayara tekrar bağlanılır
00:04 +95: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/geri_tekrar_baglan_test.dart: geri çıkıp aynı bilgisayara tekrar bağlanılır
00:04 +96: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/geri_tekrar_baglan_test.dart: geri çıkıp aynı bilgisayara tekrar bağlanılır
00:04 +97: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/geri_tekrar_baglan_test.dart: geri çıkıp aynı bilgisayara tekrar bağlanılır
00:04 +98: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/geri_tekrar_baglan_test.dart: geri çıkıp aynı bilgisayara tekrar bağlanılır
00:04 +99: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/geri_tekrar_baglan_test.dart: geri çıkıp aynı bilgisayara tekrar bağlanılır
00:04 +100: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/geri_tekrar_baglan_test.dart: geri çıkıp aynı bilgisayara tekrar bağlanılır
00:05 +101: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/geri_tekrar_baglan_test.dart: geri çıkıp aynı bilgisayara tekrar bağlanılır
00:05 +102: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/geri_tekrar_baglan_test.dart: geri çıkıp aynı bilgisayara tekrar bağlanılır
00:05 +103: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/geri_tekrar_baglan_test.dart: geri çıkıp aynı bilgisayara tekrar bağlanılır
00:05 +104: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/geri_tekrar_baglan_test.dart: geri çıkıp aynı bilgisayara tekrar bağlanılır
00:05 +105: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/geri_tekrar_baglan_test.dart: geri çıkıp aynı bilgisayara tekrar bağlanılır
00:05 +106: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/geri_tekrar_baglan_test.dart: geri çıkıp aynı bilgisayara tekrar bağlanılır
00:05 +107: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/geri_tekrar_baglan_test.dart: geri çıkıp aynı bilgisayara tekrar bağlanılır
00:05 +108: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/geri_tekrar_baglan_test.dart: geri çıkıp aynı bilgisayara tekrar bağlanılır
00:05 +109: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/glory_glass_test.dart: Yeni eklenen UI ozellikleri kayitli cihazda Terminal acma ve liste yenileme dugmesi
00:05 +110: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/glory_glass_test.dart: Yeni eklenen UI ozellikleri kayitli cihazda Terminal acma ve liste yenileme dugmesi
00:05 +111: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/glory_glass_test.dart: Yeni eklenen UI ozellikleri kayitli cihazda Terminal acma ve liste yenileme dugmesi
00:05 +112: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/arayuz_test.dart: Bağlan yapıştır düğmesi panodan alır; boşluklar temizlenir
00:05 +113: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/dokunmatik_arayuz_test.dart: uzun bas = sağ tık
00:05 +114: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/dokunmatik_arayuz_test.dart: uzun bas = sağ tık
00:05 +115: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/dokunmatik_arayuz_test.dart: uzun bas = sağ tık
00:05 +116: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/dokunmatik_arayuz_test.dart: uzun bas = sağ tık
00:05 +117: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/dokunmatik_arayuz_test.dart: uzun bas = sağ tık
00:05 +118: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/dokunmatik_arayuz_test.dart: uzun bas = sağ tık
00:05 +119: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/dokunmatik_arayuz_test.dart: uzun bas = sağ tık
00:05 +120: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/dokunmatik_arayuz_test.dart: uzun bas = sağ tık
00:05 +121: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/dokunmatik_arayuz_test.dart: uzun bas = sağ tık
00:05 +122: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/dokunmatik_arayuz_test.dart: uzun bas = sağ tık
00:06 +123: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/dokunmatik_arayuz_test.dart: uzun bas = sağ tık
00:06 +124: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/dokunmatik_arayuz_test.dart: uzun bas = sağ tık
00:06 +125: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/dokunmatik_arayuz_test.dart: uzun bas = sağ tık
00:06 +126: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/dokunmatik_arayuz_test.dart: uzun bas = sağ tık
00:06 +127: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/dokunmatik_arayuz_test.dart: uzun bas = sağ tık
00:06 +128: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/dokunmatik_arayuz_test.dart: uzun bas = sağ tık
00:06 +129: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/dokunmatik_arayuz_test.dart: uzun bas = sağ tık
00:06 +130: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/dokunmatik_arayuz_test.dart: uzun bas = sağ tık
00:06 +131: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/dokunmatik_arayuz_test.dart: uzun bas = sağ tık
00:06 +132: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/dokunmatik_arayuz_test.dart: uzun bas = sağ tık
00:06 +133: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/hesap_test.dart: Google Terminal bağlantısı şeridi ve Kes düğmesini korur
00:06 +134: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/hesap_test.dart: Google Terminal bağlantısı şeridi ve Kes düğmesini korur
00:06 +135: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/hesap_test.dart: Google Terminal bağlantısı şeridi ve Kes düğmesini korur
00:06 +136: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/hesap_test.dart: Google Terminal bağlantısı şeridi ve Kes düğmesini korur
00:06 +137: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/hesap_test.dart: Google Terminal bağlantısı şeridi ve Kes düğmesini korur
00:07 +138: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/hesap_test.dart: Google Terminal bağlantısı şeridi ve Kes düğmesini korur
00:07 +139: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/hesap_test.dart: Google Terminal bağlantısı şeridi ve Kes düğmesini korur
00:07 +140: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/hesap_test.dart: Google Terminal bağlantısı şeridi ve Kes düğmesini korur
00:07 +141: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/hesap_test.dart: Google Terminal bağlantısı şeridi ve Kes düğmesini korur
00:07 +142: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/hesap_test.dart: Google Terminal bağlantısı şeridi ve Kes düğmesini korur
00:07 +143: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/hesap_test.dart: Google Terminal bağlantısı şeridi ve Kes düğmesini korur
00:07 +144: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/hesap_test.dart: Google Terminal bağlantısı şeridi ve Kes düğmesini korur
00:07 +145: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/hesap_test.dart: Google Terminal bağlantısı şeridi ve Kes düğmesini korur
00:07 +146: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/hesap_test.dart: Google Terminal bağlantısı şeridi ve Kes düğmesini korur
00:07 +147: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/hesap_test.dart: Google Terminal bağlantısı şeridi ve Kes düğmesini korur
00:07 +148: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/hesap_test.dart: Google Terminal bağlantısı şeridi ve Kes düğmesini korur
00:07 +149: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/hesap_test.dart: Google Terminal bağlantısı şeridi ve Kes düğmesini korur
00:07 +150: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/hesap_test.dart: Google Terminal bağlantısı şeridi ve Kes düğmesini korur
00:07 +151: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/hesap_test.dart: Google Terminal bağlantısı şeridi ve Kes düğmesini korur
00:07 +152: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/hesap_test.dart: Google Terminal bağlantısı şeridi ve Kes düğmesini korur
00:07 +153: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/hesap_test.dart: Google Terminal bağlantısı şeridi ve Kes düğmesini korur
00:07 +154: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/hesap_test.dart: Google Terminal bağlantısı şeridi ve Kes düğmesini korur
00:07 +155: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/hesap_test.dart: Google Terminal bağlantısı şeridi ve Kes düğmesini korur
00:07 +156: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/hesap_test.dart: Google Terminal bağlantısı şeridi ve Kes düğmesini korur
00:07 +157: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/hesap_test.dart: Google Terminal bağlantısı şeridi ve Kes düğmesini korur
00:07 +158: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/hesap_test.dart: Google Terminal bağlantısı şeridi ve Kes düğmesini korur
00:07 +159: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/hesap_test.dart: Google Terminal bağlantısı şeridi ve Kes düğmesini korur
00:07 +160: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/hesap_test.dart: Google Terminal bağlantısı şeridi ve Kes düğmesini korur
00:07 +161: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/hesap_test.dart: Google Terminal bağlantısı şeridi ve Kes düğmesini korur
00:07 +162: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/hesap_test.dart: Google Terminal bağlantısı şeridi ve Kes düğmesini korur
00:07 +163: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/hesap_test.dart: Google Terminal bağlantısı şeridi ve Kes düğmesini korur
00:07 +164: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/hesap_test.dart: Google Terminal bağlantısı şeridi ve Kes düğmesini korur
00:07 +165: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/hesap_test.dart: Google Terminal bağlantısı şeridi ve Kes düğmesini korur
00:07 +166: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/hesap_test.dart: Google Terminal bağlantısı şeridi ve Kes düğmesini korur
00:07 +167: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/hesap_test.dart: Google Terminal bağlantısı şeridi ve Kes düğmesini korur
00:07 +168: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/hesap_test.dart: Google Terminal bağlantısı şeridi ve Kes düğmesini korur
00:07 +169: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/hesap_test.dart: Google Terminal bağlantısı şeridi ve Kes düğmesini korur
00:08 +170: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/guncelleme_test.dart: Windows kurucu AfuDeskLauncher.exeyi kurulum ve kurtarmada atomik degistirir
00:08 +171: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/guncelleme_test.dart: Windows kurucu AfuDeskLauncher.exeyi kurulum ve kurtarmada atomik degistirir
00:08 +172: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/guncelleme_test.dart: Windows kurucu AfuDeskLauncher.exeyi kurulum ve kurtarmada atomik degistirir
00:08 +173: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/guncelleme_test.dart: Windows kurucu AfuDeskLauncher.exeyi kurulum ve kurtarmada atomik degistirir
00:08 +174: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/guncelleme_test.dart: Windows kurucu AfuDeskLauncher.exeyi kurulum ve kurtarmada atomik degistirir
00:08 +175: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/guncelleme_test.dart: Windows kurucu AfuDeskLauncher.exeyi kurulum ve kurtarmada atomik degistirir
00:08 +176: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/guncelleme_test.dart: Windows kurucu AfuDeskLauncher.exeyi kurulum ve kurtarmada atomik degistirir
00:08 +177: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/klavye_test.dart: physical HID and unknown logical key are sent
00:08 +178: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/klavye_test.dart: physical HID and unknown logical key are sent
00:08 +179: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/klavye_test.dart: physical HID and unknown logical key are sent
00:08 +180: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/klavye_test.dart: physical HID and unknown logical key are sent
00:08 +181: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/klavye_test.dart: physical HID and unknown logical key are sent
00:08 +182: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/klavye_test.dart: physical HID and unknown logical key are sent
00:08 +183: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/klavye_test.dart: physical HID and unknown logical key are sent
00:08 +184: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/klavye_test.dart: physical HID and unknown logical key are sent
00:08 +185: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/klavye_test.dart: physical HID and unknown logical key are sent
00:08 +186: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/klavye_test.dart: physical HID and unknown logical key are sent
00:08 +187: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/klavye_test.dart: physical HID and unknown logical key are sent
00:08 +188: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/klavye_test.dart: physical HID and unknown logical key are sent
00:08 +189: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/klavye_test.dart: physical HID and unknown logical key are sent
00:08 +190: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/klavye_test.dart: physical HID and unknown logical key are sent
00:08 +191: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/klavye_test.dart: physical HID and unknown logical key are sent
00:08 +192: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/klavye_test.dart: physical HID and unknown logical key are sent
00:08 +193: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/klavye_test.dart: physical HID and unknown logical key are sent
00:08 +194: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/klavye_test.dart: physical HID and unknown logical key are sent
00:08 +195: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/hesap_test.dart: şerit eski bağlantı ekranında da görünür ve oturum akışını izler
00:08 +196: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/arayuz_test.dart: Oturum tekerlek kaydırma gider
00:08 +197: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/arayuz_test.dart: Oturum tekerlek kaydırma gider
00:08 +198: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/arayuz_test.dart: Oturum tekerlek kaydırma gider
00:08 +199: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/hesap_test.dart: ayarlar cihazı çıkarır ve çıkış yapar
00:08 +200: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/hesap_test.dart: ayarlar cihazı çıkarır ve çıkış yapar
00:08 +201: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/hesap_test.dart: ayarlar cihazı çıkarır ve çıkış yapar
00:08 +202: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/hesap_test.dart: ayarlar cihazı çıkarır ve çıkış yapar
00:09 +203: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/hesap_test.dart: ayarlar cihazı çıkarır ve çıkış yapar
00:09 +204: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/arayuz_test.dart: Oturum klavye: tuş basma/bırakma ve Türkçe harf
00:09 +205: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/arayuz_test.dart: Oturum klavye: tuş basma/bırakma ve Türkçe harf
00:09 +206: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/arayuz_test.dart: Oturum klavye: tuş basma/bırakma ve Türkçe harf
00:09 +207: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/arayuz_test.dart: Oturum klavye: tuş basma/bırakma ve Türkçe harf
00:09 +208: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/oturum_yasam_dongusu_test.dart: Oturumun açılış ve dönüşteki ilk karesi içerik çizer
00:09 +209: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/oturum_yasam_dongusu_test.dart: Oturumun açılış ve dönüşteki ilk karesi içerik çizer
00:09 +210: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/oturum_yasam_dongusu_test.dart: Oturumun açılış ve dönüşteki ilk karesi içerik çizer
00:09 +211: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/oturum_yasam_dongusu_test.dart: Oturumun açılış ve dönüşteki ilk karesi içerik çizer
00:09 +212: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/oturum_yasam_dongusu_test.dart: Oturumun açılış ve dönüşteki ilk karesi içerik çizer
00:09 +213: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/oturum_yasam_dongusu_test.dart: Oturumun açılış ve dönüşteki ilk karesi içerik çizer
00:09 +214: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/oturum_yasam_dongusu_test.dart: Oturumun açılış ve dönüşteki ilk karesi içerik çizer
00:09 +215: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/oturum_yasam_dongusu_test.dart: Oturumun açılış ve dönüşteki ilk karesi içerik çizer
00:09 +216: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/oturum_yasam_dongusu_test.dart: Oturumun açılış ve dönüşteki ilk karesi içerik çizer
00:09 +217: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/oturum_yasam_dongusu_test.dart: Oturumun açılış ve dönüşteki ilk karesi içerik çizer
00:09 +218: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/oturum_yasam_dongusu_test.dart: Oturumun açılış ve dönüşteki ilk karesi içerik çizer
00:09 +219: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/oturum_yasam_dongusu_test.dart: Oturumun açılış ve dönüşteki ilk karesi içerik çizer
00:09 +220: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/oturum_yasam_dongusu_test.dart: Oturumun açılış ve dönüşteki ilk karesi içerik çizer
00:10 +221: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/oturum_yasam_dongusu_test.dart: Oturumun açılış ve dönüşteki ilk karesi içerik çizer
00:10 +222: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/oturum_yasam_dongusu_test.dart: Oturumun açılış ve dönüşteki ilk karesi içerik çizer
00:10 +223: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/oturum_yasam_dongusu_test.dart: Oturumun açılış ve dönüşteki ilk karesi içerik çizer
00:10 +224: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/oturum_yasam_dongusu_test.dart: Oturumun açılış ve dönüşteki ilk karesi içerik çizer
00:10 +225: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/oturum_yasam_dongusu_test.dart: Oturumun açılış ve dönüşteki ilk karesi içerik çizer
00:10 +226: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/oyun_modu_test.dart: Oyun modu seçili cihazı açar, masaüstünü başlatmaz
00:10 +227: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/oyun_modu_test.dart: Oyun modu seçili cihazı açar, masaüstünü başlatmaz
00:11 +228: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/oyun_modu_test.dart: Oyun modu seçili cihazı açar, masaüstünü başlatmaz
00:11 +229: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/oyun_modu_test.dart: Oyun modu seçili cihazı açar, masaüstünü başlatmaz
00:11 +230: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/oyun_modu_test.dart: Oyun modu seçili cihazı açar, masaüstünü başlatmaz
00:11 +231: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/oyun_modu_test.dart: Oyun modu seçili cihazı açar, masaüstünü başlatmaz
00:11 +232: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/oyun_modu_test.dart: Oyun modu seçili cihazı açar, masaüstünü başlatmaz
00:11 +233: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/oyun_modu_test.dart: Oyun modu seçili cihazı açar, masaüstünü başlatmaz
00:11 +234: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/oyun_modu_test.dart: Oyun modu seçili cihazı açar, masaüstünü başlatmaz
00:11 +235: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/oyun_modu_test.dart: Oyun modu seçili cihazı açar, masaüstünü başlatmaz
00:11 +236: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/oyun_modu_test.dart: Oyun modu seçili cihazı açar, masaüstünü başlatmaz
00:11 +237: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/oyun_modu_test.dart: Oyun modu seçili cihazı açar, masaüstünü başlatmaz
00:11 +238: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/oyun_modu_test.dart: Oyun modu seçili cihazı açar, masaüstünü başlatmaz
00:11 +239: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/oyun_modu_test.dart: Oyun modu seçili cihazı açar, masaüstünü başlatmaz
00:11 +240: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/ses_host_eski_test.dart: eski host: bas konus guncelleme uyarisini bir kez gosterir
00:11 +241: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/ses_host_eski_test.dart: eski host: bas konus guncelleme uyarisini bir kez gosterir
00:11 +242: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/ses_host_eski_test.dart: eski host: bas konus guncelleme uyarisini bir kez gosterir
00:11 +243: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/ses_host_eski_test.dart: eski host: bas konus guncelleme uyarisini bir kez gosterir
00:11 +244: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/ses_host_eski_test.dart: eski host: bas konus guncelleme uyarisini bir kez gosterir
00:11 +245: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/ses_host_eski_test.dart: eski host: bas konus guncelleme uyarisini bir kez gosterir
00:11 +246: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/ses_host_eski_test.dart: eski host: bas konus guncelleme uyarisini bir kez gosterir
00:11 +247: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/ses_host_eski_test.dart: eski host: bas konus guncelleme uyarisini bir kez gosterir
00:11 +248: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/ses_host_eski_test.dart: eski host: bas konus guncelleme uyarisini bir kez gosterir
00:11 +249: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/ses_host_eski_test.dart: eski host: bas konus guncelleme uyarisini bir kez gosterir
00:11 +250: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/ses_host_eski_test.dart: eski host: bas konus guncelleme uyarisini bir kez gosterir
00:11 +251: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/ses_host_eski_test.dart: eski host: bas konus guncelleme uyarisini bir kez gosterir
00:11 +252: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/ses_host_eski_test.dart: eski host: bas konus guncelleme uyarisini bir kez gosterir
00:11 +253: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/ses_host_eski_test.dart: eski host: bas konus guncelleme uyarisini bir kez gosterir
00:11 +254: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/ses_host_eski_test.dart: eski host: bas konus guncelleme uyarisini bir kez gosterir
00:12 +255: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/ses_host_eski_test.dart: eski host: bas konus guncelleme uyarisini bir kez gosterir
00:12 +256: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/ses_host_eski_test.dart: eski host: bas konus guncelleme uyarisini bir kez gosterir
00:12 +257: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/ses_host_eski_test.dart: eski host: bas konus guncelleme uyarisini bir kez gosterir
00:12 +258: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/ses_host_eski_test.dart: eski host: bas konus guncelleme uyarisini bir kez gosterir
00:12 +259: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/ses_host_eski_test.dart: eski host: bas konus guncelleme uyarisini bir kez gosterir
00:12 +260: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/ses_host_eski_test.dart: eski host: bas konus guncelleme uyarisini bir kez gosterir
00:12 +261: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/oyun_modu_test.dart: Geçersiz bitrate akışı engeller, düzeltilen hedef Rust’a geçer (variant: TargetPlatform.windows)
00:12 +262: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/oyun_modu_test.dart: Geçersiz bitrate akışı engeller, düzeltilen hedef Rust’a geçer (variant: TargetPlatform.windows)
00:12 +263: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/oyun_modu_test.dart: Geçersiz bitrate akışı engeller, düzeltilen hedef Rust’a geçer (variant: TargetPlatform.windows)
00:12 +264: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/oyun_modu_test.dart: Geçersiz bitrate akışı engeller, düzeltilen hedef Rust’a geçer (variant: TargetPlatform.windows)
00:12 +265: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/oyun_modu_test.dart: Geçersiz bitrate akışı engeller, düzeltilen hedef Rust’a geçer (variant: TargetPlatform.windows)
00:12 +266: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/pencere_test.dart: Android dikey oturum ust cubugu 360-433 px araliginda tasmaz
00:12 +267: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/pencere_test.dart: Android dikey oturum ust cubugu 360-433 px araliginda tasmaz
00:12 +268: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/pencere_test.dart: Android dikey oturum ust cubugu 360-433 px araliginda tasmaz
00:12 +269: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/pencere_test.dart: Android dikey oturum ust cubugu 360-433 px araliginda tasmaz
00:12 +270: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/pencere_test.dart: Android dikey oturum ust cubugu 360-433 px araliginda tasmaz
00:12 +271: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/pencere_test.dart: Android dikey oturum ust cubugu 360-433 px araliginda tasmaz
00:12 +272: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/pencere_test.dart: Android dikey oturum ust cubugu 360-433 px araliginda tasmaz
00:12 +273: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/pencere_test.dart: Android dikey oturum ust cubugu 360-433 px araliginda tasmaz
00:12 +274: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/pencere_test.dart: Android dikey oturum ust cubugu 360-433 px araliginda tasmaz
00:12 +275: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/pencere_test.dart: Android dikey oturum ust cubugu 360-433 px araliginda tasmaz
00:12 +276: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/pencere_test.dart: Android dikey oturum ust cubugu 360-433 px araliginda tasmaz
00:13 +277: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/oyun_modu_test.dart: Kurulum beklerken düğme kilitlenir ve hata sonrası açılır (variant: TargetPlatform.windows)
00:13 +278: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/oturum_yasam_dongusu_test.dart: dispose olmus kare ve sifir boyutlu alan hata vermez
00:13 +279: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/terminal_modu_test.dart: kare alanı doldurur ve klavyede son satır görünür kalır
00:13 +280: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/terminal_modu_test.dart: kare alanı doldurur ve klavyede son satır görünür kalır
00:13 +281: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/terminal_modu_test.dart: kare alanı doldurur ve klavyede son satır görünür kalır
00:13 +282: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/terminal_modu_test.dart: kare alanı doldurur ve klavyede son satır görünür kalır
00:13 +283: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/terminal_modu_test.dart: kare alanı doldurur ve klavyede son satır görünür kalır
00:13 +284: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/terminal_modu_test.dart: kare alanı doldurur ve klavyede son satır görünür kalır
00:13 +285: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/terminal_modu_test.dart: kare alanı doldurur ve klavyede son satır görünür kalır
00:13 +286: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/terminal_modu_test.dart: kare alanı doldurur ve klavyede son satır görünür kalır
00:13 +287: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/terminal_modu_test.dart: kare alanı doldurur ve klavyede son satır görünür kalır
00:13 +288: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/terminal_modu_test.dart: kare alanı doldurur ve klavyede son satır görünür kalır
00:13 +289: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/terminal_modu_test.dart: kare alanı doldurur ve klavyede son satır görünür kalır
00:13 +290: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/terminal_modu_test.dart: kare alanı doldurur ve klavyede son satır görünür kalır
00:13 +291: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/terminal_modu_test.dart: kare alanı doldurur ve klavyede son satır görünür kalır
00:13 +292: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/terminal_modu_test.dart: kare alanı doldurur ve klavyede son satır görünür kalır
00:13 +293: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/terminal_modu_test.dart: kare alanı doldurur ve klavyede son satır görünür kalır
00:13 +294: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/terminal_modu_test.dart: kare alanı doldurur ve klavyede son satır görünür kalır
00:13 +295: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/terminal_modu_test.dart: kare alanı doldurur ve klavyede son satır görünür kalır
00:13 +296: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/terminal_modu_test.dart: kare alanı doldurur ve klavyede son satır görünür kalır
00:14 +297: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/terminal_secici_dikey_test.dart: terminal secici true
00:14 +298: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/terminal_secici_dikey_test.dart: terminal secici true
00:14 +299: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/terminal_secici_dikey_test.dart: terminal secici true
00:14 +300: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/terminal_secici_dikey_test.dart: terminal secici true
00:14 +301: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/terminal_secici_dikey_test.dart: terminal secici true
00:14 +302: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/oturum_yasam_dongusu_test.dart: pano gorseli reddedilince veya yeniden baglanmada gecici PNG temizlenir
00:14 +303: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/oturum_yasam_dongusu_test.dart: pano gorseli reddedilince veya yeniden baglanmada gecici PNG temizlenir
00:14 +304: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/oturum_yasam_dongusu_test.dart: pano gorseli reddedilince veya yeniden baglanmada gecici PNG temizlenir
00:15 +305: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/terminal_secici_dikey_test.dart: terminal secici false
00:15 +306: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/terminal_secici_dikey_test.dart: terminal secici false
00:15 +307: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/terminal_modu_test.dart: IME composing commit ve Turkce duzeltme kaybolmaz
00:15 +308: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/terminal_modu_test.dart: IME composing commit ve Turkce duzeltme kaybolmaz
00:15 +309: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/terminal_modu_test.dart: IME composing commit ve Turkce duzeltme kaybolmaz
00:15 +310: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/terminal_modu_test.dart: Space normal klavye tusu olarak aninda iletilir
00:15 +311: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/terminal_modu_test.dart: held microphone repeats until cancel without white overlays
00:15 +312: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/terminal_modu_test.dart: izleme izniyle terminal dugmesi kapali
00:15 +313: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/terminal_modu_test.dart: terminal listesi secim ve baglanti kopusunu yonetir
00:15 +314: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/terminal_modu_test.dart: bos listeden yeni terminal acilir
00:16 +315: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/terminal_modu_test.dart: geciken host onayi kapatilir
00:16 +316: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/terminal_modu_test.dart: terminal yoksa dogrudan acik pencereler listelenir ve secilen pencere acilir
00:16 +317: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/terminal_modu_test.dart: pencere boyutu telefon yonunu korur Size(390.0, 844.0)
00:16 +318: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/terminal_modu_test.dart: pencere boyutu telefon yonunu korur Size(844.0, 390.0)
00:16 +319: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/terminal_modu_test.dart: on gecis ayni baglantiyi korur
00:17 +320: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/terminal_modu_test.dart: oturum kapanirken bas konus Space birakilir
00:17 +321: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/terminal_modu_test.dart: hem terminal hem pencere varsa gecis dugmesi ile diger pencereler gorulebilir
00:18 +322: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/terminal_modu_test.dart: dokunmatik cubuk uzerindeki konusma modu dugmesi modu degistirir
00:18 +323: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/terminal_modu_test.dart: mikrofon aninda Space gonderir ve ayri dugme yoktur
00:18 +324: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/terminal_modu_test.dart: mikrofon ikinci parmakla erken birakilmaz
00:18 +325: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/terminal_modu_test.dart: terminal kapanirken mikrofon Space birakilir
00:18 +326: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/terminal_modu_test.dart: Ctrl+c sirasi dogru (Ctrl acik: false)
00:18 +327: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/terminal_modu_test.dart: Ctrl+c sirasi dogru (Ctrl acik: true)
00:18 +328: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/terminal_modu_test.dart: Ctrl+p sirasi dogru (Ctrl acik: false)
00:18 +329: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/terminal_modu_test.dart: Ctrl+p sirasi dogru (Ctrl acik: true)
00:18 +330: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/terminal_modu_test.dart: active microphone repeats stop on back
00:19 +331: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/terminal_modu_test.dart: active microphone repeats stop on disconnect
00:19 +332: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/terminal_modu_test.dart: active microphone repeats stop on background
00:19 +333: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/terminal_modu_test.dart: active microphone repeats stop on dispose
00:19 +334: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/terminal_modu_test.dart: gorsel yapistir dugmesi dosya izniyle metin yapistirir
00:19 +335: C:/Users/afuuu/AppData/Local/Temp/afudesk-ci-a60f956556fe4fc88df0436bd7cb1e6e/app/test/terminal_modu_test.dart: gorsel yapistir dugmesi panodaki gorseli dosya olarak gonderir
00:19 +336: All tests passed!
```

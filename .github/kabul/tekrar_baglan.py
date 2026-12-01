"""Emülatörde gerçek AfuDesk APK ile: kodla bağlan -> geri çık -> tekrar bağlan (N tur).

Host (sahte_host) her tur için yeni kodu kod.txt dosyasına yazar ve isteği onaylar.
Başarı ölçütü: her turda host günlüğünde yeni bir BAGLANDI satırı ve ekranda
"Bağlantı kapandı." yazısı olmaması. Kullanım: tekrar_baglan.py <apk> <etiket> <tur>
"""
import os
import re
import subprocess
import sys
import time
import xml.etree.ElementTree as ET

APK, ETIKET, TUR = sys.argv[1], sys.argv[2], int(sys.argv[3])
P = "com.afu.afudesk"
CIKTI = f"kabul/tekrar_{ETIKET}"
os.makedirs(CIKTI, exist_ok=True)


def adb(*a, girdi=None):
    return subprocess.run(["adb", *a], capture_output=True, text=True, input=girdi).stdout


def ekran_agaci():
    adb("shell", "uiautomator", "dump", "/sdcard/ui.xml")
    xml = adb("shell", "cat", "/sdcard/ui.xml")
    try:
        return ET.fromstring(xml[xml.index("<?xml"):] if "<?xml" in xml else xml)
    except Exception:
        return None


def dugumler(agac):
    for d in agac.iter("node"):
        yazi = " ".join(filter(None, [d.get("text"), d.get("content-desc"), d.get("hint")]))
        yield d, yazi


def merkez(d):
    x1, y1, x2, y2 = map(int, re.findall(r"\d+", d.get("bounds")))
    return (x1 + x2) // 2, (y1 + y2) // 2


def sistem_penceresi_kapat(agac):
    """Emülatörün 'yanıt vermiyor' penceresi uygulamanın önüne geçerse 'Wait' ile kapat."""
    for d, yazi in dugumler(agac):
        if re.search(r"isn't responding|yanıt vermiyor", yazi):
            for d2, y2 in dugumler(agac):
                if re.fullmatch(r"(Wait|Bekle)", y2.strip()):
                    x, y = merkez(d2)
                    adb("shell", "input", "tap", str(x), str(y))
                    time.sleep(1)
                    return True
    return False


def bekle_ve_dokun(desen, sure=45, sinif=None):
    bitis = time.time() + sure
    while time.time() < bitis:
        agac = ekran_agaci()
        if agac is not None and sistem_penceresi_kapat(agac):
            continue
        if agac is not None:
            for d, yazi in dugumler(agac):
                if re.search(desen, yazi) and (sinif is None or sinif in d.get("class", "")):
                    x, y = merkez(d)
                    adb("shell", "input", "tap", str(x), str(y))
                    return True
        time.sleep(1)
    return False


def ekranda(desen):
    agac = ekran_agaci()
    return agac is not None and any(re.search(desen, y) for _, y in dugumler(agac))


def baglandi_sayisi():
    try:
        return open("kabul/host.log", encoding="utf-8").read().count("BAGLANDI")
    except FileNotFoundError:
        return 0


def kod_al(onceki):
    bitis = time.time() + 120
    while time.time() < bitis:
        try:
            k = open("kabul/host/kod.txt", encoding="utf-8").read().split()
            if len(k) == 2 and k != onceki:
                return k
        except FileNotFoundError:
            pass
        time.sleep(0.5)
    raise SystemExit("kod.txt gelmedi")


def alan_dokun(sira, sure=20):
    """Ekrandaki sira'ncı (0'dan) EditText'e dokunur; Flutter alanları etiketsiz olabilir."""
    bitis = time.time() + sure
    while time.time() < bitis:
        agac = ekran_agaci()
        if agac is not None:
            alanlar = [d for d in agac.iter("node") if "EditText" in d.get("class", "")]
            if len(alanlar) > sira:
                x, y = merkez(alanlar[sira])
                adb("shell", "input", "tap", str(x), str(y))
                return True
        time.sleep(1)
    return False


def kaydet(ad):
    with open(f"{CIKTI}/{ad}.png", "wb") as f:
        f.write(subprocess.run(["adb", "exec-out", "screencap", "-p"], capture_output=True).stdout)
    adb("shell", "uiautomator", "dump", "/sdcard/ui.xml")
    open(f"{CIKTI}/{ad}.xml", "w", encoding="utf-8").write(adb("shell", "cat", "/sdcard/ui.xml"))


def yaz(metin):
    # Uzun metin tek seferde kesilebiliyor: 40'ar karakterlik parçalarla yaz.
    for i in range(0, len(metin), 40):
        adb("shell", "input", "text", metin[i:i + 40].replace(" ", "%s"))
        time.sleep(0.3)


def alan_metni(sira):
    agac = ekran_agaci()
    if agac is None:
        return ""
    alanlar = [d for d in agac.iter("node") if "EditText" in d.get("class", "")]
    return alanlar[sira].get("text", "").replace(chr(10), "") if len(alanlar) > sira else ""


def alani_temizle():
    adb("shell", "input", "keycombination", "113", "29")  # Ctrl+A
    adb("shell", "input", "keyevent", "67")  # Sil


def dogru_yaz(sira, metin, deneme=3):
    for _ in range(deneme):
        alan_dokun(sira)
        alani_temizle()
        yaz(metin)
        time.sleep(1)
        if alan_metni(sira) == metin:
            return True
    return False


rapor = open(f"{CIKTI}/rapor.txt", "w", encoding="utf-8")


def log(s):
    print(s)
    rapor.write(s + "\n")
    rapor.flush()


adb("shell", "settings", "put", "global", "hide_error_dialogs", "1")
adb("shell", "settings", "put", "secure", "immersive_mode_confirmations", "confirmed")
# Ekran klavyesi uzun kodu otomatik düzeltmeyle bozuyor: tüm IME'leri kapat,
# metin doğrudan tuş olayı olarak gitsin.
for ime in adb("shell", "ime", "list", "-s").split():
    adb("shell", "ime", "disable", ime.strip())
adb("uninstall", P)
adb("install", APK)
adb("logcat", "-c")
adb("shell", "monkey", "-p", P, "-c", "android.intent.category.LAUNCHER", "1")
time.sleep(15)

basarili, onceki = 0, None
for tur in range(1, TUR + 1):
    once = baglandi_sayisi()
    kod, parola = onceki = kod_al(onceki)
    if not bekle_ve_dokun(r"Kodla bağlantı"):
        log(f"tur {tur}: 'Kodla bağlantı' bulunamadı")
        kaydet(f"bulunamadi_tur{tur}")
        break
    time.sleep(2)
    # Kodla bağlantı ekranında önce "Bağlan" kartına dokunulur, sonra kod formu açılır.
    if not bekle_ve_dokun(r"Sana gönderilen kodu|^Bağlan$"):
        log(f"tur {tur}: 'Bağlan' kartı bulunamadı")
        kaydet(f"kart_yok_tur{tur}")
        break
    time.sleep(2)
    if tur == 1:
        kaydet("kod_ekrani")
    if not dogru_yaz(0, kod):
        log(f"tur {tur}: kod doğru yazılamadı ({len(alan_metni(0))}/{len(kod)})")
        kaydet(f"kod_yazilamadi_tur{tur}")
        break
    if not dogru_yaz(1, parola):
        log(f"tur {tur}: parola doğru yazılamadı")
        break
    log(f"tur {tur}: kod ve parola doğru yazıldı")
    time.sleep(1)
    if not bekle_ve_dokun(r"Bağlan", sinif="Button"):
        log(f"tur {tur}: Bağlan düğmesi yok")
        kaydet(f"dugme_yok_tur{tur}")
        break
    # Oturum: host BAGLANDI yazana ya da ekranda hata görünene kadar bekle.
    bitis, hata = time.time() + 40, None
    while time.time() < bitis and baglandi_sayisi() == once:
        if ekranda(r"Bağlantı kapandı|Bağlantı koptu|ulaşılamadı|Hata"):
            hata = "ekranda hata"
            break
        time.sleep(1)
    time.sleep(4)
    with open(f"{CIKTI}/tur{tur}.png", "wb") as f:
        f.write(subprocess.run(["adb", "exec-out", "screencap", "-p"], capture_output=True).stdout)
    kapandi = ekranda(r"Bağlantı kapandı")
    yeni = baglandi_sayisi() > once
    ok = yeni and not kapandi and hata is None
    basarili += ok
    log(f"tur {tur}: host_baglandi={'evet' if yeni else 'HAYIR'} ekranda_baglanti_kapandi={'EVET' if kapandi else 'hayır'} {hata or ''} -> {'GECTI' if ok else 'KALDI'}")
    # Geri çık; onay penceresi çıkarsa onayla.
    bekle_ve_dokun(r"^Got it$", sure=2)
    adb("shell", "input", "keyevent", "KEYCODE_BACK")
    time.sleep(2)
    bekle_ve_dokun(r"^(Kes|Bağlantıyı kes|Evet|Çık)$", sure=3)
    time.sleep(3)
    for _ in range(3):
        if ekranda(r"Kodla bağlantı"):
            break
        adb("shell", "input", "keyevent", "KEYCODE_BACK")
        time.sleep(2)
    kaydet(f"cikis_tur{tur}")

open(f"{CIKTI}/logcat.txt", "w", encoding="utf-8").write(adb("logcat", "-d"))
log(f"SONUC {ETIKET}: {basarili}/{TUR}")

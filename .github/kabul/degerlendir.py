"""Kabul ekran görüntülerini ve logları değerlendirir; ölçüt tutmazsa 1 döner."""
import glob
import re
import sys

from PIL import Image, ImageStat

hata = []


def ekran(yol):
    im = Image.open(yol).convert("RGB")
    w, h = im.size
    # Durum ve gezinme çubuklarını dışarıda bırak.
    im = im.crop((0, int(h * 0.08), w, int(h * 0.92))).resize((180, 300))
    px = list(im.getdata())
    beyaz = sum(1 for r, g, b in px if r > 235 and g > 235 and b > 235) / len(px)
    sapma = max(ImageStat.Stat(im).stddev)
    return beyaz, sapma


for grup in ("acilis", "arka"):
    dosyalar = sorted(glob.glob(f"kabul/{grup}/*.png"), key=lambda p: int(re.findall(r"(\d+)\.png", p)[0]))
    iyi = 0
    for d in dosyalar:
        beyaz, sapma = ekran(d)
        if beyaz > 0.6:
            hata.append(f"{d}: beyaz ekran (%{beyaz*100:.0f})")
        elif sapma < 3:
            hata.append(f"{d}: düz/siyah ekran (sapma {sapma:.1f})")
        else:
            iyi += 1
    print(f"{grup}: {iyi}/{len(dosyalar)} ekran içerikli")

olay = open("kabul/olaylar.txt", encoding="utf-8").read()
print(olay)
for anahtar in ("eski_kurulum=ok", "guncelleme_kurulum=ok", "veri_korundu=evet", "veri_klasoru_ayni=evet"):
    if anahtar not in olay:
        hata.append(f"eksik: {anahtar}")
olu = re.findall(r"^(acilis|arka) (\d+) canli=0", olay, re.M)
for g, n in olu:
    hata.append(f"{g} {n}: uygulama çalışmıyor")

log = open("kabul/logcat.txt", encoding="utf-8", errors="ignore").read()
cokme = [l for l in log.splitlines() if "FATAL EXCEPTION" in l or ("AndroidRuntime" in l and "com.afu.afudesk" in l)]
anr = [l for l in log.splitlines() if "ANR in com.afu.afudesk" in l]
flutter = [l for l in log.splitlines() if "flutter" in l.lower() and ("exception" in l.lower() or "StateError" in l)]
print(f"cokme={len(cokme)} anr={len(anr)} flutter_hata={len(flutter)}")
for l in (cokme + anr + flutter)[:20]:
    print("  ", l[:220])
hata += [f"çökme: {l[:120]}" for l in cokme] + [f"ANR: {l[:120]}" for l in anr] + [f"flutter: {l[:120]}" for l in flutter]

print("SONUC:", "GECTI" if not hata else "KALDI")
for h in hata[:40]:
    print("  -", h)
sys.exit(1 if hata else 0)

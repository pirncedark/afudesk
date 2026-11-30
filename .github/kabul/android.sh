#!/usr/bin/env bash
# Emülatörde: eski sürümden güncelleme, 30 açılış, 50 arka plan geçişi.
set -u
P=com.afu.afudesk
mkdir -p kabul/acilis kabul/arka
log() { echo "$*" | tee -a kabul/olaylar.txt; }
baslat() { adb shell monkey -p $P -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1; }
canli() { adb shell pidof $P >/dev/null 2>&1 && echo 1 || echo 0; }
pss() { adb shell dumpsys meminfo $P | awk '/TOTAL PSS:/{print $3; exit} /^ *TOTAL /{print $2; exit}'; }

adb logcat -c
# 1) Güncelleme: eski sürüm kur, aç, sonra yeni sürümü üstüne kur.
adb install eski.apk >/dev/null && log "eski_kurulum=ok" || log "eski_kurulum=HATA"
baslat; sleep 15
log "eski_surum=$(adb shell dumpsys package $P | grep -m1 versionName | tr -d ' ')"
ILK1=$(adb shell dumpsys package $P | grep -m1 firstInstallTime | tr -d ' \r')
VERI1=$(adb shell dumpsys package $P | grep -m1 dataDir | tr -d ' \r')
adb shell am force-stop $P
if adb install -r yeni.apk > kabul/guncelleme.txt 2>&1; then log "guncelleme_kurulum=ok"; else log "guncelleme_kurulum=HATA"; cat kabul/guncelleme.txt; fi
log "yeni_surum=$(adb shell dumpsys package $P | grep -m1 versionName | tr -d ' ')"
ILK2=$(adb shell dumpsys package $P | grep -m1 firstInstallTime | tr -d ' \r')
VERI2=$(adb shell dumpsys package $P | grep -m1 dataDir | tr -d ' \r')
[ "$ILK1" = "$ILK2" ] && log "veri_korundu=evet ($ILK2)" || log "veri_korundu=HAYIR ($ILK1 -> $ILK2)"
[ "$VERI1" = "$VERI2" ] && log "veri_klasoru_ayni=evet" || log "veri_klasoru_ayni=HAYIR"

# 2) 30 soğuk açılış.
for n in $(seq 1 30); do
  adb shell am force-stop $P; sleep 1; baslat; sleep 8
  adb exec-out screencap -p > kabul/acilis/$n.png
  log "acilis $n canli=$(canli)"
done
log "pss_kb_acilis_sonu=$(pss)"

# 3) 50 arka plan -> ön plan.
for n in $(seq 1 50); do
  adb shell input keyevent KEYCODE_HOME; sleep 2; baslat; sleep 3
  adb exec-out screencap -p > kabul/arka/$n.png
  log "arka $n canli=$(canli)"
  if [ $((n % 10)) -eq 0 ]; then log "pss_kb_arka_$n=$(pss)"; fi
done
adb logcat -d > kabul/logcat.txt || true

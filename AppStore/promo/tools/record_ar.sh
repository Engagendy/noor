#!/bin/bash
# Records the promo scenes from the Android emulator (app locale ar, media muted).
# Usage: tools/record_ar.sh <out-dir>   — needs a booted emulator with the debug build installed.
set -e
OUT=${1:-raw}; mkdir -p "$OUT"
UI="python3 $(dirname "$0")/adbui.py"
PKG=com.engagendy.noor.debug
rec() { adb shell rm -f /sdcard/scene.mp4; adb shell screenrecord --bit-rate 16000000 /sdcard/scene.mp4 & RPID=$!; sleep 1.2; }
stop() { sleep 0.8; adb shell pkill -INT screenrecord; wait $RPID 2>/dev/null || true; sleep 1.5; adb pull -q /sdcard/scene.mp4 "$OUT/$1.mp4"; echo "recorded $1"; }
swipe_up() { adb shell input swipe 540 1700 540 ${1:-1100} ${2:-900}; }

# clean status bar + silence
adb shell settings put global sysui_demo_allowed 1
for c in "enter" "clock -e hhmm 0941" "battery -e level 100 -e plugged false" "network -e wifi show -e level 4 -e mobile hide" "notifications -e visible false"; do
  adb shell am broadcast -a com.android.systemui.demo -e command $c >/dev/null; done
adb shell cmd media_session volume --stream 3 --set 0 >/dev/null 2>&1
adb shell cmd locale set-app-locales $PKG --locales ar
adb shell am force-stop $PKG; adb shell am start -n $PKG/com.engagendy.noor.MainActivity >/dev/null; sleep 4

# 1 — Today
rec; sleep 2.5; swipe_up 1200 1400; sleep 1.5; swipe_up 1100 1400; sleep 1.5; stop 1_today

# 2 — Mushaf: Al-Fatiha (p1) → page through to Al-Baqara
$UI tap "القرآن"; sleep 1.5
$UI tap "الفاتحة"; sleep 2.5
rec; sleep 1.8
for i in 1 2; do adb shell input swipe 150 1300 950 1300 350; sleep 2.2; done
stop 2_mushaf

# 3 — Recitation with the ayah highlight (audio muted on device; started before
# recording so buffering isn't filmed)
for i in 1 2; do adb shell input swipe 950 1300 150 1300 350; sleep 1.2; done
adb shell input tap 540 450; sleep 1.2
adb shell input tap 226 194; sleep 3
rec; sleep 15; stop 3_listen
$UI tap "=إيقاف"; sleep 1
adb shell input keyevent BACK; sleep 1

# 4 — Prayer times
$UI tap "الصلاة"; sleep 1.5
rec; sleep 1; $UI tap "الثلاثاء"; sleep 1.2; $UI tap "الأربعاء"; sleep 1.2; $UI tap "الاثنين"; sleep 1.5; stop 4_prayer

# 5 — Athkar → morning/evening (count) → tasbih
$UI tap "الأذكار"; sleep 1.5
rec; sleep 0.8; $UI tap "أذكار الصباح والمساء"; sleep 1.5
adb shell input tap 540 900; sleep 0.9
adb shell input keyevent BACK; sleep 1.2
$UI tap "المسبحة"; sleep 1.2
$UI tap "تصفير" >/dev/null 2>&1 || true; sleep 0.4
for i in 1 2 3 4 5 6 7; do adb shell input tap 540 1190; sleep 0.35; done
sleep 0.6; stop 5_athkar
adb shell input keyevent BACK

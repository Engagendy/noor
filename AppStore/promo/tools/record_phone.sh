#!/bin/bash
# Records the promo scenes on a real Android phone over adb (app locale ar,
# Madani page mode already chosen, media muted, Do Not Disturb on).
# Usage: tools/record_phone.sh <out-dir> [overview|share_ayah|share_hadith|all|
#        whatsnew|prayer_log|hifz|new]   (new = whatsnew clips + prayer_log + hifz)
# Needs ANDROID_SERIAL set when more than one device is attached. Status and
# navigation bars are cropped away later by compose.py, so the phone's own
# icons never reach the video. The share sheet's direct-share row (real
# contacts) is blurred there too.
set -e
OUT=${1:-raw/phone}; WHAT=${2:-all}; mkdir -p "$OUT"
HERE=$(cd "$(dirname "$0")" && pwd)
U() { python3 "$HERE/adbui.py" "$@"; }
PKG=com.engagendy.noor.debug
read W H < <(adb shell wm size | tail -1 | grep -oE '[0-9]+x[0-9]+' | tr x ' ')
X() { echo $(( W * $1 / 1000 )); }   # per-mille → px
Y() { echo $(( H * $1 / 1000 )); }

rec() { adb shell rm -f /sdcard/scene.mp4; adb shell screenrecord --bit-rate 20000000 /sdcard/scene.mp4 & RPID=$!; sleep 1.2; }
stop() { sleep 0.8; adb shell pkill -INT screenrecord; wait $RPID 2>/dev/null || true; sleep 1.5; adb pull -q /sdcard/scene.mp4 "$OUT/$1.mp4"; echo "recorded $1"; }
page_next() { adb shell input swipe $(X 140) $(Y 530) $(X 860) $(Y 530) 350; }
page_prev() { adb shell input swipe $(X 860) $(Y 530) $(X 140) $(Y 530) 350; }
wait_gone() { for i in $(seq 1 40); do sleep 1; U dump | grep -q "$1" || return 0; done; }
latest_share() { adb shell run-as $PKG ls -t cache/shared | grep "$1" | head -1 | tr -d '\r'; }
pull_share() { local f; f=$(latest_share "$1"); adb exec-out run-as $PKG cat "cache/shared/$f" > "$2"; echo "pulled $f -> $2"; }
home() { for i in 1 2 3; do adb shell input keyevent BACK; sleep 0.4; done; adb shell am start -n $PKG/com.engagendy.noor.MainActivity >/dev/null; sleep 2; }

VOL=$(adb shell cmd media_session volume --stream 3 --get 2>/dev/null | grep -oE 'volume is [0-9]+' | grep -oE '[0-9]+' || echo 5)
restore() { adb shell cmd media_session volume --stream 3 --set "$VOL" >/dev/null 2>&1; adb shell cmd notification set_dnd off >/dev/null 2>&1 || true; }
trap restore EXIT
adb shell cmd media_session volume --stream 3 --set 0 >/dev/null 2>&1
adb shell cmd notification set_dnd priority >/dev/null 2>&1 || true
adb shell cmd locale set-app-locales $PKG --locales ar
adb shell am force-stop $PKG; adb shell am start -n $PKG/com.engagendy.noor.MainActivity >/dev/null; sleep 4

overview() {
  # 1 — Today
  U tap "=اليوم"; sleep 1
  rec; sleep 2.2; adb shell input swipe $(X 500) $(Y 700) $(X 500) $(Y 420) 1200; sleep 2.5; stop 1_today
  # 2 — Mushaf: Al-Fatiha (p1) → Al-Baqara
  U tap "=القرآن"; sleep 1.2; U tap "=الفاتحة"; sleep 2.5
  rec; sleep 1.8; page_next; sleep 2.4; page_next; sleep 2.4; stop 2_mushaf
  # 3 — Recitation (started before recording so buffering isn't filmed)
  page_prev; sleep 1; page_prev; sleep 1.2
  adb shell input tap $(X 500) $(Y 180); sleep 1.2; U tap "=تشغيل"; sleep 2.5
  rec; sleep 14; stop 3_listen
  U tap "=إيقاف"; sleep 1; adb shell input keyevent BACK; sleep 1
  # 4 — Prayer times
  U tap "=الصلاة"; sleep 1.2
  rec; sleep 1; U tap "=الثلاثاء"; sleep 1.3; U tap "=الأربعاء"; sleep 1.3; U tap "=الاثنين"; sleep 1.5; stop 4_prayer
  # 5 — Athkar → morning/evening (count) → tasbih
  U tap "=الأذكار"; sleep 1.2
  rec; sleep 0.8; U tap "=أذكار الصباح والمساء"; sleep 1.6
  adb shell input tap $(X 500) $(Y 330); sleep 1
  adb shell input keyevent BACK; sleep 1.1
  U tap "=المسبحة"; sleep 1.1; U tap "=تصفير" >/dev/null 2>&1 || true; sleep 0.4
  for i in 1 2 3 4 5 6 7; do adb shell input tap $(X 500) $(Y 490); sleep 0.35; done
  sleep 0.6; stop 5_athkar
  home
}

share_ayah() {
  U tap "=القرآن"; sleep 1.2; U tap "=الفاتحة"; sleep 2.5
  rec; sleep 1.2
  adb shell input swipe $(X 500) $(Y 500) $(X 500) $(Y 500) 900; sleep 1.4   # long-press line 3
  U tap "=٣"; sleep 1.4                                                         # ayah 3 of the line
  U tap "=+"; sleep 0.7; U tap "=+"; sleep 0.9                                  # three ayat
  adb shell input swipe $(X 500) $(Y 700) $(X 500) $(Y 370) 500; sleep 1.2      # expand the sheet
  U tap "مشاركة كفيديو"; wait_gone "جارٍ إنشاء"; sleep 2.5                       # renders → share sheet
  stop 6_share_ayah
  pull_share ".mp4" "$OUT/6_share_ayah_result.mp4"
  home
}

share_hadith() {
  share_hadith_image; share_dhikr
}

share_hadith_image() {
  U tap "=الحديث"; sleep 1.2
  rec; sleep 1; U tap "=الأربعون النووية"; sleep 1.5
  U tap "عَبْدِ اللَّهِ بْنِ عُمَرَ بْن"; sleep 2.2
  U tap "=مشاركة"; sleep 2.8
  stop 7_share_hadith
  pull_share ".png" "$OUT/7_share_hadith_result.png" || pull_share ".jpg" "$OUT/7_share_hadith_result.jpg"
  adb shell input keyevent BACK; sleep 0.8; home
}

share_dhikr() {
  U tap "=الأذكار"; sleep 1.2
  rec; sleep 1; U tap "=أذكار الاستيقاظ من النوم"; sleep 1.8
  U tap "=مشاركة"; sleep 1.3; adb shell input swipe $(X 500) $(Y 800) $(X 500) $(Y 500) 500; sleep 1; U tap "مشاركة كفيديو"; wait_gone "جارٍ إنشاء"; sleep 2.5
  stop 8_share_dhikr
  pull_share ".mp4" "$OUT/8_share_dhikr_result.mp4"
  home
}

# ---------------------------------------------------------------- new features
# Demo state is seeded BEFORE rec (tools/demo_state.py + the in-app steps below)
# so no setup is filmed. Taps near the nav bar (y > 2300) hit HOME — keep clear.
# Gboard Arabic is the phone's keyboard; `U type` taps its keys.
pos() { U find "$1"; }                                  # "x y" of a labelled node
tapxy() { adb shell input tap "$1" "$2"; }
press() { adb shell input swipe "$1" "$2" "$1" "$2" "${3:-900}"; }
launch() { adb shell am start -n $PKG/com.engagendy.noor.MainActivity >/dev/null; sleep 3.5; }
fresh_today() { adb shell am force-stop $PKG; launch; U tap "=اليوم"; sleep 1; }
hifz_open() { adb shell am start -a android.intent.action.VIEW -d noor://hifz $PKG >/dev/null; sleep 2.2; }
scroll_end() { for i in $(seq 1 22); do adb shell input swipe $(X 500) $(Y 820) $(X 500) $(Y 160) 150; done; sleep 0.8; }
scroll_top() { for i in $(seq 1 22); do adb shell input swipe $(X 500) $(Y 160) $(X 500) $(Y 820) 150; done; sleep 0.8; }

# Universal search: magnifier → type → sections → open an ayah result in the reader.
w_search() {
  python3 "$HERE/demo_state.py" clear_recent; fresh_today
  read mx my < <(pos "=ابحث في كل شيء")
  rec; sleep 1.0
  tapxy $mx $my; sleep 1.0; U type "صبر"; sleep 2.2
  adb shell input keyevent BACK; sleep 1.0                                  # hides the keyboard, keeps the query
  adb shell input swipe $(X 500) $(Y 700) $(X 500) $(Y 330) 900; sleep 1.4  # athkar / tafsir sections
  adb shell input swipe $(X 500) $(Y 330) $(X 500) $(Y 760) 500; sleep 0.8
  tapxy $(X 500) $(Y 430); sleep 6.0                                        # 2:45 → reader (tab bar auto-hides)
  stop w1_search
  home
}

# Continue strip on Today: poem / listening / reading cards, then resume the first.
w_continue() {
  fresh_today
  rec; sleep 1.6
  adb shell input swipe $(X 300) $(Y 520) $(X 900) $(Y 520) 600; sleep 1.5
  adb shell input swipe $(X 300) $(Y 520) $(X 900) $(Y 520) 600; sleep 1.2
  adb shell input swipe $(X 900) $(Y 520) $(X 300) $(Y 520) 600; sleep 0.9
  adb shell input swipe $(X 900) $(Y 520) $(X 300) $(Y 520) 600; sleep 0.9
  tapxy $(X 800) $(Y 520); sleep 4.0                                        # first card (the poem) → resumes at its line
  stop w2_continue
  home
}

# Prayer tab → tick prayers off through the day (long-press for Missed).
pl_mark() {
  python3 "$HERE/demo_state.py" prayer_log; launch; U tap "=الصلاة"; sleep 1.3
  read fx fy < <(pos "حالة الصلاة: الفجر"); read dx dy < <(pos "حالة الصلاة: الظهر")
  local ax=""; ax=$(pos "حالة الصلاة: العصر" 2>/dev/null) || ax=""
  rec; sleep 1.2
  tapxy $fx $fy; sleep 1.4
  if [ -n "$ax" ]; then
    tapxy $dx $dy; sleep 1.4
    press ${ax% *} ${ax#* } 900; sleep 1.2; U tap "=فاتت"; sleep 1.6       # Asr: long-press → Missed
  else
    tapxy $dx $dy; sleep 1.4
    press $dx $dy 900; sleep 1.2; U tap "=فاتت"; sleep 1.6                 # Dhuhr: ticked, then long-press → Missed
  fi
  sleep 1.0
  stop pl1_mark
  home
}

# Prayer log: month grid → day editor → qada counter ("made up one") → edit counts.
pl_log() {
  python3 "$HERE/demo_state.py" prayer_log; launch; U tap "=الصلاة"; sleep 1.3
  adb shell input swipe $(X 500) $(Y 740) $(X 500) $(Y 250) 400; sleep 1
  read lx ly < <(pos "=سجل الصلوات")
  rec; sleep 1.0
  tapxy $lx $ly; sleep 2.8                                                  # month grid
  tapxy $(X 760) $(Y 353); sleep 2.4                                        # Sun 8 Nov (one missed) → day editor
  adb shell input keyevent BACK; sleep 0.9
  adb shell input swipe $(X 500) $(Y 780) $(X 500) $(Y 290) 600; sleep 1.8  # qada card
  tapxy $(X 207) $(Y 596); sleep 1.4                                        # Dhuhr: "made up one"
  tapxy $(X 207) $(Y 540); sleep 1.2
  U tap "=تعديل الأعداد"; sleep 1.5
  tapxy $(X 109) $(Y 695); sleep 0.5; tapxy $(X 109) $(Y 695); sleep 1.2    # Fajr +1 +1
  adb shell input keyevent BACK; sleep 1.2
  stop pl2_log
  home
}

# Reader: long-press an ayah → note / highlight colour / folder → Bookmarks tab.
w_notes() {
  fresh_today; U tap "=القرآن"; sleep 1.2; U tap "=الفاتحة"; sleep 2.5
  rec; sleep 1.2
  press $(X 500) $(Y 510) 900; sleep 1.3; tapxy $(X 905) $(Y 795); sleep 1.4      # line 3 → ayah 3
  adb shell input swipe $(X 500) $(Y 700) $(X 500) $(Y 205) 500; sleep 1.0
  adb shell input swipe $(X 500) $(Y 778) $(X 500) $(Y 287) 500; sleep 1.5        # note / colours / folder rows
  tapxy $(X 600) $(Y 550); sleep 1.4                                              # sky highlight
  adb shell input keyevent BACK; sleep 1.6                                        # closes the sheet
  adb shell input keyevent BACK; sleep 1.4                                        # leaves the reader
  U tap "=المحفوظات" || { adb shell input keyevent BACK; sleep 1.2; U tap "=المحفوظات"; }
  sleep 2.6                                                                       # folders + note preview
  stop w4_notes
  home
}

# Hifz: mark a surah memorized → progress + juz bar.
hf_mark() {
  fresh_today; hifz_open; scroll_end
  read nx ny < <(pos "النصر،")
  rec; sleep 1.2
  tapxy $nx $ny; sleep 1.8
  U tap "تعليم السورة كاملةً"; sleep 1.8
  adb shell input keyevent BACK; sleep 1.0
  scroll_top; sleep 2.6
  stop hf1_mark
  home
}

# Hifz: due list → covered cards → reveal by tap → finish → rate.
hf_review() {
  fresh_today; hifz_open; scroll_top
  read px py < <(pos "صفحة ")
  rec; sleep 1.4
  tapxy $px $py; sleep 2.0                                                        # covered cards
  tapxy $(X 500) $(Y 190); sleep 1.2; tapxy $(X 500) $(Y 300); sleep 1.2; tapxy $(X 500) $(Y 410); sleep 1.2
  tapxy 200 1826; sleep 2.6                                                       # finish → Solid / Shaky / Forgot
  tapxy 900 1862; sleep 2.6                                                       # Solid → back to the list
  stop hf2_review
  home
}

whatsnew() { w_search; w_continue; pl_log; w_notes; hf_review; }
prayer_log() { pl_mark; pl_log; }
hifz() { hf_mark; hf_review; }

case $WHAT in
  overview) overview ;; share_ayah) share_ayah ;; share_hadith) share_hadith ;; share_dhikr) share_dhikr ;;
  whatsnew) whatsnew ;; prayer_log) prayer_log ;; hifz) hifz ;;
  w_search|w_continue|w_notes|pl_mark|pl_log|hf_mark|hf_review) $WHAT ;;
  new) w_search; w_continue; w_notes; pl_mark; pl_log; hf_mark; hf_review ;;
  all) overview; share_ayah; share_hadith ;;
esac

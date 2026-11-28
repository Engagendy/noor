# Promo videos (WhatsApp status, 9:16)

Short vertical videos (≈35 s, under WhatsApp's 60 s status limit), app in the
target language, voice-over only — **no music**. The app's own share videos
play with their recitation/dhikr audio and **no voice-over on top** of them.

| key            | content |
|----------------|---------|
| `overview`     | Today → Madani mushaf → recitation → prayer times → athkar/tasbih → end card |
| `share_ayah`   | long-press an ayah → choose number of ayat → share as video → the result |
| `share_hadith` | hadith as image, dhikr as video (Hamad Al-Duraihim) → the results |
| `whatsnew`     | universal search → Continue strip → prayer log → notes & highlights → hifz review → end card |
| `prayer_log`   | mark prayers → long-press Missed → month grid → qada counter → end card |
| `hifz`         | mark memorized → progress/juz bar → covered review cards → rate → end card |

## Pipeline
1. **Record** on a real Android phone (`.debug` build, installs beside the Play
   build): `ANDROID_SERIAL=<id> tools/record_phone.sh raw/phone all`.
   Drives the UI over adb by on-screen label (`tools/adbui.py`), mutes media
   and turns on Do Not Disturb while recording, pulls the app's generated
   share files. App language comes from the per-app locale (`ar`, `en`, `ur`…),
   reader must already be in Madani page mode.
2. **Voice-over**: one line per scene in `<lang>/<key>/script.txt`, synthesised
   with Microsoft neural TTS via `edge-tts` (Arabic: `ar-SA-HamedNeural`,
   −4 % rate), silence-trimmed and loudness-normalised to `vo<N>.wav`.
3. **Compose**: `/tmp/promo-venv/bin/python tools/compose.py <key> <lang>` →
   `out/noor-<key>-<lang>.mp4`. Footage/timing is in `videos.json` (shared by
   all languages), on-screen captions in `captions.json` (per language).
   Each scene's footage is stretched to fit its voice line.
   `tools/make_vo.sh <key>` synthesises the voice lines; `tools/demo_state.py` seeds
   sample prayer-log data into the `.debug` app and `tools/record_phone.sh raw/phone new`
   records the whatsnew/prayer_log/hifz clips (`adbui.py type` taps Arabic on Gboard).

venv: `python3 -m venv /tmp/promo-venv && /tmp/promo-venv/bin/pip install edge-tts pillow arabic-reshaper python-bidi`.

## Privacy
`raw/` is git-ignored: the phone's share sheet shows real contacts. The
compositor crops the status/nav bars and blurs the direct-share row
(`BLUR_RECT`) on segments flagged `"blur"` — re-check it after recording on a
different phone. SF Arabic has no middle dot: use "،" in Arabic captions.

## A new language
Re-record with the app in that language (`cmd locale set-app-locales
com.engagendy.noor.debug --locales en`), re-time `videos.json` if needed,
add `<lang>/<key>/script.txt` + a `captions.json` block, pick a voice
(`edge-tts --list-voices`).

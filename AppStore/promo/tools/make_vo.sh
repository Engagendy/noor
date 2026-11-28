#!/bin/bash
# Synthesises ar/<key>/vo<N>.wav from ar/<key>/script.txt (edge-tts, Hamed, -4 %),
# trims silence, normalises loudness. Usage: tools/make_vo.sh <key> [lang]
set -e
KEY=$1; LANG_=${2:-ar}; D="$(cd "$(dirname "$0")/.." && pwd)/$LANG_/$KEY"
V=${VOICE:-ar-SA-HamedNeural}
n=0
while IFS= read -r line; do
  [ -z "$line" ] && continue; n=$((n+1))
  /tmp/promo-venv/bin/edge-tts --voice "$V" --rate=-4% --text "$line" --write-media "/tmp/vo_$$.mp3" >/dev/null 2>&1
  ffmpeg -v error -y -i "/tmp/vo_$$.mp3" -af "silenceremove=start_periods=1:start_threshold=-45dB,areverse,silenceremove=start_periods=1:start_threshold=-45dB,areverse,loudnorm=I=-16:TP=-1.5" -ar 48000 -ac 2 "$D/vo$n.wav"
  echo "vo$n $(ffprobe -v error -show_entries format=duration -of csv=p=0 "$D/vo$n.wav")"
done < "$D/script.txt"

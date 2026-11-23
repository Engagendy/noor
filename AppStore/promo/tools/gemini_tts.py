#!/usr/bin/env python3
"""Gemini TTS for the promo voice-over (Interactions API, 24 kHz mono WAV).

    tools/gemini_tts.py samples                 # one sentence, several male voices → samples/gemini-<Voice>.wav
    tools/gemini_tts.py script <key> <Voice>    # <lang>/<key>/script.txt → vo<N>.wav (ar only for now)

API key: $GEMINI_API_KEY, else the first line of ~/.config/noor-promo/gemini.key
(chmod 600). It is sent only in the x-goog-api-key header and never printed.
"""
import base64, json, os, subprocess, sys, urllib.request, urllib.error, wave

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MODEL = os.environ.get("GEMINI_TTS_MODEL", "gemini-3.8-flash-tts")
URL = "https://generativelanguage.googleapis.com/v1beta/interactions"
STYLE = ("Modern Standard Arabic, a calm, warm and dignified male narrator for an "
         "Islamic app advert; unhurried, sincere, no hype; pronounce the diacritics as written")
MALE = ["Charon", "Orus", "Iapetus", "Algenib", "Rasalgethi", "Sadaltager", "Alnilam", "Algieba"]
SAMPLE = ("شارِكْ آياتِ القرآنِ في حالتِك… بصوتِ قارئِك المفضَّل. "
          "اضغطْ على الآيةِ مطوَّلًا، وحدِّدْ عددَ الآيات، ثم اخترْ: مشاركة كفيديو.")

def api_key():
    k = os.environ.get("GEMINI_API_KEY")
    if not k:
        p = os.path.expanduser("~/.config/noor-promo/gemini.key")
        if os.path.exists(p):
            k = open(p).readline().strip()
    if not k:
        sys.exit("No Gemini key: set GEMINI_API_KEY or write it to ~/.config/noor-promo/gemini.key")
    return k

def find_audio(obj):
    """First base64 audio payload anywhere in the response."""
    if isinstance(obj, dict):
        mime = str(obj.get("mime_type") or obj.get("mimeType") or "")
        if "data" in obj and isinstance(obj["data"], str) and ("audio" in mime or len(obj["data"]) > 1000):
            return base64.b64decode(obj["data"]), mime
        for v in obj.values():
            r = find_audio(v)
            if r: return r
    elif isinstance(obj, list):
        for v in obj:
            r = find_audio(v)
            if r: return r
    return None

def tts(text, voice, out, style=STYLE):
    body = {
        "model": MODEL,
        "input": [{"type": "user_input", "content": [{
            "type": "text", "text": text,
            "annotations": [{"type": "speech_metadata", "style": style}]}]}],
        "response_format": {"type": "audio"},
        "generation_config": {"speech_config": [{"voice": voice}]},
    }
    req = urllib.request.Request(URL, data=json.dumps(body).encode(), method="POST",
                                 headers={"Content-Type": "application/json", "x-goog-api-key": api_key()})
    try:
        resp = json.load(urllib.request.urlopen(req, timeout=120))
    except urllib.error.HTTPError as e:
        sys.exit(f"{voice}: HTTP {e.code} {e.read().decode()[:400]}")
    got = find_audio(resp)
    if not got:
        sys.exit(f"{voice}: no audio in response: {json.dumps(resp)[:400]}")
    data, mime = got
    if data[:4] == b"RIFF":
        open(out, "wb").write(data)
    else:  # headerless 16-bit LE PCM, 24 kHz mono
        with wave.open(out, "wb") as w:
            w.setnchannels(1); w.setsampwidth(2); w.setframerate(24000); w.writeframes(data)

def post(src, dst):
    """Trim edge silence and normalise like the edge-tts lines."""
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", src, "-af",
                    "silenceremove=start_periods=1:start_threshold=-45dB,areverse,"
                    "silenceremove=start_periods=1:start_threshold=-45dB,areverse,"
                    "loudnorm=I=-16:TP=-1.5:LRA=7", "-ar", "48000", "-ac", "2", dst], check=True)

if __name__ == "__main__":
    cmd = sys.argv[1]
    if cmd == "samples":
        os.makedirs(os.path.join(ROOT, "samples"), exist_ok=True)
        for v in (sys.argv[2:] or MALE):
            raw = f"/tmp/gem-{v}.wav"; tts(SAMPLE, v, raw)
            post(raw, os.path.join(ROOT, "samples", f"gemini-{v}.wav")); print(f"{v} ok")
    elif cmd == "script":
        key, voice = sys.argv[2], sys.argv[3]
        d = os.path.join(ROOT, "ar", key)
        for i, line in enumerate(open(os.path.join(d, "script.txt")).read().strip().splitlines(), 1):
            raw = f"/tmp/gem-{key}-{i}.wav"; tts(line, voice, raw)
            post(raw, os.path.join(d, f"vo{i}.wav")); print(f"{key} {i} ok")

#!/usr/bin/env python3
"""Builds the vertical (1080×1920) promo videos from phone screen recordings,
per-line voice-over and the app's own share outputs.

    /tmp/promo-venv/bin/python tools/compose.py <video-key> [lang]

Scene kinds
  phone  — recording segments in a phone frame on the brand green, caption on
           top. Segments are concatenated and time-stretched to fit the line.
  full   — a 1080×1920 clip the app produced (share video), full bleed, with
           its OWN audio (the recitation / dhikr) and no voice-over on top.
  image  — a still the app produced (share image), framed on the green.
  card   — the store end card (AppStore/marketing/noor-both-status.jpg).

The phone's status and navigation bars are cropped away; share-sheet contact
rows (real phone numbers) are blurred on segments flagged `blur`.
Text is shaped with arabic-reshaper + python-bidi (this Pillow has no raqm),
same approach as AppStore/marketing/make_store_screens.py.
"""
import json, math, os, subprocess, sys, tempfile
from PIL import Image, ImageDraw, ImageFont, ImageFilter
import arabic_reshaper
from bidi.algorithm import get_display

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
W, H, FPS = 1080, 1920, 30
GREEN, GOLD, PAPER, INK = "#0E6B5C", "#B98A2F", "#FAF6EE", "#1F2933"
AR_FONT = "/System/Library/Fonts/SFArabic.ttf"
LAT_FONT = "/System/Library/Fonts/SFNS.ttf"
END_CARD = os.path.join(ROOT, "..", "marketing", "noor-both-status.jpg")

# raw phone recording geometry (Honor REA-NX9 at 1100×2442)
RAW_W, RAW_H = 1100, 2442
CROP_TOP, CROP_BOTTOM = 140, 2320          # drop status bar / 3-button nav bar
BLUR_RECT = (0, 1640, 1100, 320)           # x, y, w, h — share-sheet contacts row
# screen placement inside the canvas
SCR_TOP, SCR_BOTTOM = 300, 1862
SCR_H = SCR_BOTTOM - SCR_TOP
SCR_W = round(SCR_H * RAW_W / (CROP_BOTTOM - CROP_TOP)) // 2 * 2
SCR_X = (W - SCR_W) // 2
BEZEL, RADIUS = 14, 58
LEAD, TAIL = 0.20, 0.45                    # silence around each VO line

_re = arabic_reshaper.ArabicReshaper(configuration={"delete_harakat": False})
def shape(s, lang):
    return get_display(_re.reshape(s)) if lang in ("ar", "ur", "fa") else s
def font(lang, size):
    return ImageFont.truetype(AR_FONT if lang in ("ar", "ur", "fa") else LAT_FONT, size)

def star8(d, cx, cy, r, fill):
    for rot in (0, math.pi / 4):
        d.polygon([(cx + r * math.cos(rot + k * math.pi / 2), cy + r * math.sin(rot + k * math.pi / 2))
                   for k in range(4)], fill=fill)

def background():
    im = Image.new("RGBA", (W, H), GREEN)
    pat = Image.new("RGBA", (W, H), (0, 0, 0, 0)); d = ImageDraw.Draw(pat)
    step = int(W * 0.16)
    for y in range(-step, H + step, step):
        for x in range(-step, W + step, step):
            star8(d, x + (step // 2 if (y // step) % 2 else 0), y, int(step * 0.31), (255, 255, 255, 10))
    im.alpha_composite(pat)
    glow = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    ImageDraw.Draw(glow).ellipse([W * 0.1, H * 0.35, W * 0.9, H * 1.05], fill=(255, 255, 255, 26))
    im.alpha_composite(glow.filter(ImageFilter.GaussianBlur(W * 0.12)))
    return im

def caption(d, head, sub, lang, color="white", sub_color=(255, 255, 255, 215), top=78):
    fh, fs = font(lang, 66), font(lang, 40)
    if head:
        d.text((W // 2, top), shape(head, lang), font=fh, fill=color, anchor="mt")
    if sub:
        d.text((W // 2, top + 104), shape(sub, lang), font=fs, fill=sub_color, anchor="mt")

def phone_overlay(head, sub, lang, path):
    """Canvas with caption + bezel and a transparent, rounded screen hole."""
    im = background(); d = ImageDraw.Draw(im)
    caption(d, head, sub, lang)
    body = [SCR_X - BEZEL, SCR_TOP - BEZEL, SCR_X + SCR_W + BEZEL, SCR_BOTTOM + BEZEL]
    shadow = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    ImageDraw.Draw(shadow).rounded_rectangle([body[0], body[1] + 18, body[2], body[3] + 18], RADIUS + BEZEL, fill=(0, 0, 0, 90))
    im.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(24)))
    ImageDraw.Draw(im).rounded_rectangle(body, RADIUS + BEZEL, fill="#111111")
    # punch the screen hole (supersampled for a smooth corner)
    m = Image.new("L", (W * 2, H * 2), 0)
    ImageDraw.Draw(m).rounded_rectangle([SCR_X * 2, SCR_TOP * 2, (SCR_X + SCR_W) * 2, SCR_BOTTOM * 2], RADIUS * 2, fill=255)
    hole = m.resize((W, H), Image.LANCZOS)
    a = im.getchannel("A").point(lambda v: v)
    a.paste(0, mask=hole)
    im.putalpha(a)
    im.save(path)

def image_frame(img_path, head, sub, lang, path):
    im = background(); d = ImageDraw.Draw(im)
    caption(d, head, sub, lang, top=300)
    shot = Image.open(img_path).convert("RGB")
    tw = 980; th = round(shot.height * tw / shot.width)
    shot = shot.resize((tw, th), Image.LANCZOS)
    m = Image.new("L", (tw * 2, th * 2), 0)
    ImageDraw.Draw(m).rounded_rectangle([0, 0, tw * 2 - 1, th * 2 - 1], 56, fill=255)
    card = shot.convert("RGBA"); card.putalpha(m.resize((tw, th), Image.LANCZOS))
    x, y = (W - tw) // 2, (H - th) // 2 + 120
    sh = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    ImageDraw.Draw(sh).rounded_rectangle([x, y + 22, x + tw, y + th + 22], 28, fill=(0, 0, 0, 110))
    im.alpha_composite(sh.filter(ImageFilter.GaussianBlur(26)))
    im.alpha_composite(card, (x, y))
    im.convert("RGB").save(path)

def full_overlay(head, sub, lang, path):
    """Caption over the top band of an app-made 1080×1920 share video."""
    im = Image.new("RGBA", (W, H), (0, 0, 0, 0)); d = ImageDraw.Draw(im)
    pill_font = font(lang, 34)
    caption(d, head, None, lang, color=GREEN, top=150)
    if sub:
        t = shape(sub, lang); bw = d.textlength(t, font=pill_font) + 64
        d.rounded_rectangle([(W - bw) / 2, 262, (W + bw) / 2, 326], 32, fill=GOLD)
        d.text((W // 2, 294), t, font=pill_font, fill="white", anchor="mm")
    im.save(path)

def dur(p):
    return float(subprocess.check_output(["ffprobe", "-v", "error", "-show_entries", "format=duration",
                                          "-of", "csv=p=0", p]).decode())

def run(args):
    subprocess.run(["ffmpeg", "-v", "error", "-y"] + args, check=True)

ENC = ["-c:v", "libx264", "-preset", "slow", "-crf", "19", "-pix_fmt", "yuv420p", "-r", str(FPS),
       "-c:a", "aac", "-b:a", "160k", "-ar", "48000", "-ac", "2"]

def scene_audio(vo, d, out):
    """VO with LEAD silence before, padded with silence to exactly d seconds."""
    if vo:
        run(["-i", vo, "-af", f"adelay={int(LEAD*1000)}:all=1,apad", "-t", f"{d:.3f}", "-ar", "48000", "-ac", "2", out])
    else:
        run(["-f", "lavfi", "-i", "anullsrc=r=48000:cl=stereo", "-t", f"{d:.3f}", out])

def render_phone(sc, raw_dir, lang, tmp, out, d):
    ov = os.path.join(tmp, "ov.png"); phone_overlay(sc.get("head"), sc.get("sub"), lang, ov)
    segs = sc["segments"]
    L = sum(s[2] - s[1] for s in segs)
    factor = d / L
    inputs, chains = [], []
    for i, (clip, t0, t1, *opt) in enumerate(segs):
        inputs += ["-i", os.path.join(raw_dir, clip + ".mp4")]
        c = (f"[{i}:v]trim={t0}:{t1},setpts=PTS-STARTPTS,fps={FPS},scale={RAW_W}:{RAW_H},setsar=1")
        if opt and opt[0] == "blur":
            x, y, w, h = BLUR_RECT
            c += (f",split[a{i}][b{i}];[b{i}]crop={w}:{h}:{x}:{y},boxblur=28:4[bb{i}];"
                  f"[a{i}][bb{i}]overlay={x}:{y}")
        c += f",crop={RAW_W}:{CROP_BOTTOM-CROP_TOP}:0:{CROP_TOP},scale={SCR_W}:{SCR_H}[s{i}]"
        chains.append(c)
    n = len(segs)
    cat = "".join(f"[s{i}]" for i in range(n)) + f"concat=n={n}:v=1:a=0,setpts=PTS*{factor:.5f},fps={FPS}[v]"
    ovi = n
    fc = ";".join(chains) + ";" + cat + \
        f";color=c=black:s={W}x{H}:r={FPS}:d={d:.3f}[bg];[bg][v]overlay={SCR_X}:{SCR_TOP}:shortest=0[p];[p][{ovi}:v]overlay=0:0[out]"
    aud = os.path.join(tmp, "a.wav"); scene_audio(sc.get("vo"), d, aud)
    run(inputs + ["-loop", "1", "-i", ov, "-i", aud, "-filter_complex", fc, "-map", "[out]", "-map", f"{n+1}:a",
                  "-t", f"{d:.3f}"] + ENC + [out])

def render_full(sc, raw_dir, lang, tmp, out, d):
    ov = os.path.join(tmp, "ov.png"); full_overlay(sc.get("head"), sc.get("sub"), lang, ov)
    src = os.path.join(raw_dir, sc["clip"])
    t0 = sc.get("start", 0)
    fade = 0.6
    fc = (f"[0:v]trim={t0}:{t0+d},setpts=PTS-STARTPTS,fps={FPS},scale={W}:{H},setsar=1[v];[v][1:v]overlay=0:0[out];"
          f"[0:a]atrim={t0}:{t0+d},asetpts=PTS-STARTPTS,loudnorm=I=-18:TP=-2,afade=t=out:st={d-fade:.3f}:d={fade},"
          f"aformat=sample_rates=48000:channel_layouts=stereo,apad[a]")
    run(["-i", src, "-loop", "1", "-i", ov, "-filter_complex", fc, "-map", "[out]", "-map", "[a]",
         "-t", f"{d:.3f}"] + ENC + [out])

def render_still(img, sc, tmp, out, d, push=True):
    aud = os.path.join(tmp, "a.wav"); scene_audio(sc.get("vo"), d, aud)
    frames = int(d * FPS)
    z = "min(1+0.0006*on,1.06)" if push else "1"
    fc = (f"[0:v]scale={W*2}:{H*2},zoompan=z='{z}':x='iw/2-(iw/zoom/2)':y='ih/2-(ih/zoom/2)':"
          f"d={frames}:s={W}x{H}:fps={FPS},setsar=1[out]")
    run(["-loop", "1", "-i", img, "-i", aud, "-filter_complex", fc, "-map", "[out]", "-map", "1:a",
         "-t", f"{d:.3f}"] + ENC + [out])

def build(key, lang="ar"):
    spec = json.load(open(os.path.join(ROOT, "videos.json")))[key]
    raw_dir = os.path.join(ROOT, spec.get("raw", "raw/phone"))
    vo_dir = os.path.join(ROOT, lang, key)
    texts = json.load(open(os.path.join(ROOT, "captions.json")))[lang][key]
    out_dir = os.path.join(ROOT, "out"); os.makedirs(out_dir, exist_ok=True)
    parts = []
    with tempfile.TemporaryDirectory() as tmp:
        for i, sc in enumerate(spec["scenes"]):
            sc = dict(sc)
            cap = texts[i] if i < len(texts) else {}
            sc["head"], sc["sub"] = cap.get("head"), cap.get("sub")
            if "vo" in sc:
                sc["vo"] = os.path.join(vo_dir, f"vo{sc['vo']}.wav")
                d = LEAD + dur(sc["vo"]) + TAIL + sc.get("extra", 0)
            else:
                d = sc["dur"]
            part = os.path.join(tmp, f"p{i:02d}.mp4")
            if sc["kind"] == "phone":
                render_phone(sc, raw_dir, lang, tmp, part, d)
            elif sc["kind"] == "full":
                render_full(sc, raw_dir, lang, tmp, part, d)
            elif sc["kind"] == "image":
                img = os.path.join(tmp, "img.png")
                image_frame(os.path.join(raw_dir, sc["image"]), sc["head"], sc["sub"], lang, img)
                render_still(img, sc, tmp, part, d)
            elif sc["kind"] == "card":
                render_still(END_CARD, sc, tmp, part, d, push=False)
            parts.append(part)
            print(f"  scene {i} {sc['kind']:5s} {d:5.2f}s")
        lst = os.path.join(tmp, "list.txt")
        open(lst, "w").write("".join(f"file '{p}'\n" for p in parts))
        out = os.path.join(out_dir, f"noor-{key}-{lang}.mp4")
        run(["-f", "concat", "-safe", "0", "-i", lst, "-c", "copy", "-movflags", "+faststart", out])
    print(f"{out}  {dur(out):.1f}s  {os.path.getsize(out)/1e6:.1f} MB")

if __name__ == "__main__":
    build(sys.argv[1], sys.argv[2] if len(sys.argv) > 2 else "ar")

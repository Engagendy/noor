#!/usr/bin/env python3
"""Audit one EveryAyah per-ayah reciter folder for missing or clipped files.

Run from a network that can reach everyayah.com (corporate filters often
block it as "religion"):

    python3 tools/audit_everyayah_reciter.py warsh/warsh_yassin_al_jazaery_64kbps

Checks, in order:
  1. the directory listing has every Hafs-numbered file 001001 … 114006;
  2. (with --download) every file decodes, and flags files that end while
     the voice is still loud (cut mid-recitation) or whose seconds-per-word
     is implausibly low for the ayah (words counted from quran.sqlite —
     the text is only read, never modified).

Needs ffmpeg/ffprobe on PATH. Files are cached under /tmp/everyayah-audit.
"""
import argparse, json, os, re, sqlite3, subprocess, sys, urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DB = os.path.join(ROOT, "Core/ContentDB/Sources/ContentDB/Resources/quran.sqlite")
HOST = "https://everyayah.com/data"

def words_per_ayah():
    con = sqlite3.connect(f"file:{DB}?mode=ro", uri=True)
    rows = con.execute("select surah_id, ayah, length(text)-length(replace(text,' ',''))+1 from verse")
    return {(s, a): w for s, a, w in rows}

def listing(folder):
    html = urllib.request.urlopen(f"{HOST}/{folder}/", timeout=60).read().decode("utf-8", "replace")
    return {(int(m[1]), int(m[2])) for m in re.finditer(r"(\d{3})(\d{3})\.mp3", html)}

def measure(path):
    probe = subprocess.run(["ffprobe", "-v", "error", "-show_entries", "format=duration",
                            "-of", "csv=p=0", path], capture_output=True, text=True).stdout.strip()
    if not probe:
        return None
    def rms(args):
        err = subprocess.run(["ffmpeg", "-v", "info", *args, "-af",
                              "astats=measure_overall=RMS_level:measure_perchannel=0",
                              "-f", "null", "-"], capture_output=True, text=True).stderr
        m = re.search(r"RMS level dB: (-?[\d.]+|-inf)", err)
        return float(m[1]) if m and m[1] != "-inf" else -99.0
    return float(probe), rms(["-sseof", "-0.4", "-i", path]), rms(["-ss", "1.5", "-t", "3", "-i", path])

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("folder", help="e.g. warsh/warsh_yassin_al_jazaery_64kbps")
    ap.add_argument("--download", action="store_true", help="also fetch and analyse every file (~250 MB)")
    args = ap.parse_args()
    words = words_per_ayah()
    have = listing(args.folder)
    missing = sorted(k for k in words if k not in have)
    print(f"{args.folder}: {len(have & set(words))}/{len(words)} ayah files present; missing {len(missing)}")
    for k in missing:
        print(f"  missing {k[0]}:{k[1]}")
    if not args.download:
        return
    cache = os.path.join("/tmp/everyayah-audit", args.folder.replace("/", "_"))
    os.makedirs(cache, exist_ok=True)
    bad = []
    for i, k in enumerate(sorted(words)):
        name = f"{k[0]:03d}{k[1]:03d}.mp3"
        path = os.path.join(cache, name)
        if not os.path.exists(path):
            try:
                urllib.request.urlretrieve(f"{HOST}/{args.folder}/{name}", path)
            except Exception as e:
                bad.append((k, f"download failed: {e}")); continue
        m = measure(path)
        if m is None:
            bad.append((k, "not decodable")); continue
        dur, tail, mid = m
        spw = dur / words[k]
        verdict = []
        if tail > mid - 6: verdict.append(f"ends mid-voice (tail {tail:.0f} dB vs {mid:.0f} dB)")
        if spw < 0.45: verdict.append(f"too short ({dur:.1f}s for {words[k]} words)")
        if verdict: bad.append((k, "; ".join(verdict)))
        if i % 200 == 0: print(f"  … {i}/{len(words)}", file=sys.stderr)
    print(f"defective files: {len(bad)}")
    for k, why in bad:
        print(f"  {k[0]}:{k[1]}  {why}")
    json.dump([{"ayah": f"{k[0]}:{k[1]}", "problem": why} for k, why in bad],
              open(os.path.join(cache, "report.json"), "w"), indent=1)

if __name__ == "__main__":
    main()

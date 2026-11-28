#!/usr/bin/env python3
"""Build the bundled "similar ayat" (mutashabihat) reference table.

Source: https://github.com/Waqar144/Quran_Mutashabihat_Data
        file mutashabiha_data.json, pinned at commit
        7b259fc73669701695df1e9902215972255a18ee (kept verbatim in
        Tools/source/mutashabiha_data.json so this build is reproducible
        offline).  Licence: CC0 1.0 Universal (Tools/source/
        mutashabiha_data.LICENSE.txt).  Hand-curated, "based on the work of
        Qari Idrees Al Asim (late)" and the maintainer's own experience; it is
        explicitly NOT exhaustive.  Recorded in LICENSES.md.

The raw file is keyed by juz; each entry is
    {"src": {"ayah": N | [N, N+1, ...]}, "muts": [{"ayah": ...}, ...], "ctx": 2?}
with ABSOLUTE ayah numbers (1..6236 in mushaf order); a multi-ayah block is
the full consecutive list of its numbers.  `ctx` means the original app also shows the ayah that
FOLLOWS the matching ayah, for context.

This script reads that file plus the bundled quran.sqlite (read-only, only the
`surah` ayah counts) and emits ONE deterministic JSON file holding REFERENCES
ONLY -- no Quran text.  Steps: convert absolute numbers to surah:ayah, validate
every reference (in range, a block stays inside one surah), union the sources
that appear in more than one entry, symmetrise (if A lists B then B lists A;
the block <-> block relation is kept as is), drop self-references and
duplicates.  `ctx` is carried per edge (OR-ed when edges merge) and a reverse
edge inherits it.

Output shape (sorted, stable; the identical bytes go to both platforms):
    {"version": 1,
     "source": "Waqar144/Quran_Mutashabihat_Data@<sha>",
     "ayat": {"2:58-58": [{"s": 7, "from": 161, "to": 161, "ctx": true}]}}
The key "<surah>:<first>-<last>" names a SOURCE BLOCK (one ayah or a run of
ayat inside one surah); its value lists the similar blocks (surah `s`, ayat
from..to); "ctx" is present only when true.  To look an ayah up, take the
keys of that surah whose [first, last] range contains it (a client indexes the
keys per surah once).  An ayah can sit in several source blocks (a single
ayah and a longer block that contains it); a lookup returns all of them.

Usage: Tools/build_mutashabihat.py
Outputs: Core/ContentDB/Sources/ContentDB/Resources/mutashabihat.json
         android/app/src/main/assets/mutashabihat.json   (identical bytes)
"""
import hashlib
import json
import os
import sqlite3
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RAW = os.path.join(ROOT, "Tools", "source", "mutashabiha_data.json")
DB = os.path.join(ROOT, "Core/ContentDB/Sources/ContentDB/Resources/quran.sqlite")
OUTS = [
    os.path.join(ROOT, "Core/ContentDB/Sources/ContentDB/Resources/mutashabihat.json"),
    os.path.join(ROOT, "android/app/src/main/assets/mutashabihat.json"),
]
SHA = "7b259fc73669701695df1e9902215972255a18ee"


def main():
    con = sqlite3.connect("file:%s?mode=ro" % DB, uri=True)
    counts = [r[0] for r in con.execute("SELECT ayah_count FROM surah ORDER BY id")]
    con.close()
    assert len(counts) == 114 and sum(counts) == 6236, "unexpected surah table"
    starts = []  # starts[i] = absolute number of the last ayah before surah i+1
    run = 0
    for c in counts:
        starts.append(run)
        run += c

    def resolve(absn):
        if not isinstance(absn, int) or not 1 <= absn <= 6236:
            raise SystemExit("absolute ayah out of range: %r" % (absn,))
        s = max(i for i, st in enumerate(starts) if st < absn)
        return s + 1, absn - starts[s]

    def block(v):
        # A block is a single number or the FULL consecutive run of absolute
        # numbers it covers (2, 3, 4 or 6 long in the raw file).
        if isinstance(v, int):
            v = [v]
        if not (isinstance(v, list) and v and v == list(range(v[0], v[0] + len(v)))):
            raise SystemExit("bad block %r" % (v,))
        (s1, a1), (s2, a2) = resolve(v[0]), resolve(v[-1])
        if s1 != s2:
            raise SystemExit("block crosses surahs: %r" % (v,))
        return (s1, a1, a2)

    with open(RAW, "rb") as f:
        raw = json.loads(f.read())

    edges = {}  # (source block, similar block) -> ctx
    entries = 0
    src_seen = {}
    selfrefs = 0
    for juz in sorted(raw, key=int):
        for e in raw[juz]:
            entries += 1
            src = block(e["src"]["ayah"])
            src_seen[src] = src_seen.get(src, 0) + 1
            ctx = bool(e.get("ctx"))
            for m in e["muts"]:
                dst = block(m["ayah"])
                if dst == src:
                    selfrefs += 1
                    continue
                edges[(src, dst)] = edges.get((src, dst), False) or ctx
    forward = len(edges)
    for (a, b), ctx in list(edges.items()):
        if (b, a) not in edges:
            edges[(b, a)] = ctx
    added = len(edges) - forward

    by_src = {}
    for (a, b), ctx in edges.items():
        by_src.setdefault(a, []).append((b, ctx))
    ayat = {}
    for a in sorted(by_src):
        ms = []
        for b, ctx in sorted(by_src[a]):
            m = {"s": b[0], "from": b[1], "to": b[2]}
            if ctx:
                m["ctx"] = True
            ms.append(m)
        ayat["%d:%d-%d" % a] = ms

    out = {"version": 1, "source": "Waqar144/Quran_Mutashabihat_Data@" + SHA, "ayat": ayat}
    data = (json.dumps(out, ensure_ascii=True, separators=(",", ":")) + "\n").encode()
    for path in OUTS:
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "wb") as f:
            f.write(data)

    touched = set()
    for (a, b) in edges:
        for blk in (a, b):
            for n in range(blk[1], blk[2] + 1):
                touched.add((blk[0], n))
    print("entries read:            %d" % entries)
    print("distinct raw sources:    %d" % len(src_seen))
    print("sources in >1 entry:     %d" % sum(1 for v in src_seen.values() if v > 1))
    print("self-references dropped: %d" % selfrefs)
    print("edges (raw, deduped):    %d" % forward)
    print("edges added by symmetry: %d" % added)
    print("edges (final):           %d" % len(edges))
    print("source blocks (final):   %d" % len(by_src))
    print("ayat touched:            %d of 6236" % len(touched))
    print("bytes: %d  sha256: %s" % (len(data), hashlib.sha256(data).hexdigest()))


if __name__ == "__main__":
    sys.exit(main())

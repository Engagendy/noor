#!/usr/bin/env python3
"""Tiny adb UI helper for scripted promo recordings.
  ("=text" matches the whole label exactly)
  adbui.py find <text>        -> prints centre "x y" of first node whose text/desc contains <text>
  adbui.py tap <text>         -> taps it
  adbui.py dump               -> lists text/desc + bounds of all labelled nodes
  adbui.py type <arabic>      -> types Arabic on the phone's Gboard Arabic keyboard by tapping keys
                                 (adb `input text` cannot send Arabic). Letters only, plus space;
                                 geometry measured on the Honor REA-NX9 at 1100x2442 (keyboard open).
"""
import re, subprocess, sys, xml.etree.ElementTree as ET

def nodes():
    subprocess.run(["adb", "shell", "uiautomator", "dump", "/sdcard/ui.xml"], capture_output=True)
    xml = subprocess.run(["adb", "exec-out", "cat", "/sdcard/ui.xml"], capture_output=True).stdout
    for n in ET.fromstring(xml).iter("node"):
        label = n.get("text") or n.get("content-desc") or ""
        b = re.findall(r"\d+", n.get("bounds", ""))
        if label and len(b) == 4:
            x1, y1, x2, y2 = map(int, b)
            yield label, (x1 + x2) // 2, (y1 + y2) // 2, n.get("bounds")

def find(t):
    exact = t.startswith("=")
    t = t.lstrip("=")
    for label, x, y, _ in nodes():
        if (label == t) if exact else (t in label):
            return x, y
    sys.exit(f"not found: {t}")

# Gboard Arabic, key centres as fractions of the screen (1100x2442 reference)
ROWS = [("جحخهعغفقثصض", 1775), ("طكمنتالبيسش", 1925), ("#دظزوةىرؤءذ", 2077)]   # "#" = backspace
def type_arabic(text, delay=0.25):
    import time
    out = subprocess.run(["adb", "shell", "wm", "size"], capture_output=True, text=True).stdout
    w, h = map(int, re.findall(r"(\d+)x(\d+)", out)[-1])
    keys = {" ": (600, 2230)}
    for row, y in ROWS:
        for i, c in enumerate(row):
            if c != "#": keys[c] = (1044 - 99 * i, y)
    for ch in text:
        x, y = keys[ch]
        subprocess.run(["adb", "shell", "input", "tap", str(x * w // 1100), str(y * h // 2442)])
        time.sleep(delay)

cmd = sys.argv[1]
if cmd == "dump":
    for label, x, y, b in nodes():
        print(f"{b}\t{label[:60]!r}")
elif cmd == "find":
    print(*find(sys.argv[2]))
elif cmd == "tap":
    x, y = find(sys.argv[2])
    subprocess.run(["adb", "shell", "input", "tap", str(x), str(y)])
elif cmd == "type":
    type_arabic(sys.argv[2])

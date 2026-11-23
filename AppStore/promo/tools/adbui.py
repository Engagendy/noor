#!/usr/bin/env python3
"""Tiny adb UI helper for scripted promo recordings.
  ("=text" matches the whole label exactly)
  adbui.py find <text>        -> prints centre "x y" of first node whose text/desc contains <text>
  adbui.py tap <text>         -> taps it
  adbui.py dump               -> lists text/desc + bounds of all labelled nodes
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

cmd = sys.argv[1]
if cmd == "dump":
    for label, x, y, b in nodes():
        print(f"{b}\t{label[:60]!r}")
elif cmd == "find":
    print(*find(sys.argv[2]))
elif cmd == "tap":
    x, y = find(sys.argv[2])
    subprocess.run(["adb", "shell", "input", "tap", str(x), str(y)])

#!/usr/bin/env python3
"""Seeds sample data into the .debug app's "noor" SharedPreferences (adds /
replaces only the keys named here) so a recording never films setup.
  demo_state.py prayer_log    — Nov 1–yesterday prayers (mostly full days, a few
                                missed), today unmarked, qada counts 3/2/1/0/0
  demo_state.py clear_recent  — forget the recent search queries
The app is force-stopped first (it caches prefs) — relaunch afterwards.
Sample data only; Quran text is never written."""
import datetime, html, re, subprocess, sys
PKG = "com.engagendy.noor.debug"
PATH = "shared_prefs/noor.xml"

def adb(*a, **k): return subprocess.run(["adb", *a], capture_output=True, **k)
def read(): return adb("exec-out", "run-as", PKG, "cat", PATH).stdout.decode()
def write(xml):
    p = subprocess.run(["adb", "shell", f"run-as {PKG} sh -c 'cat > {PATH}'"], input=xml.encode(), capture_output=True)
    assert p.returncode == 0, p.stderr

def set_string(xml, name, value):
    tag = f'<string name="{name}">{html.escape(value, quote=True)}</string>'
    pat = re.compile(rf'<string name="{re.escape(name)}">.*?</string>|<string name="{re.escape(name)}" />', re.S)
    return pat.sub(lambda _: tag, xml) if pat.search(xml) else xml.replace("</map>", f"    {tag}\n</map>")

def drop(xml, name):
    return re.sub(rf'\s*<string name="{re.escape(name)}">.*?</string>', "", xml, flags=re.S)

# fajr…isha: 1 prayed, 2 missed. Deterministic, mostly full days.
PATTERN = ["11111", "11111", "11111", "11011", "11111", "11111", "11111", "11112", "11111", "11111",
           "11111", "10111", "11111", "11111", "11111", "11111", "21111", "11111", "11111", "11111",
           "11111", "11111", "11101", "11111", "11111", "11111", "11111"]
def prayer_log():
    import json
    today = datetime.date.today()
    days = {}
    for i, p in enumerate(PATTERN):
        d = datetime.date(today.year, today.month, 1) + datetime.timedelta(days=i)
        if d < today: days[d.isoformat()] = p
    return json.dumps({"days": days, "qada": [3, 2, 1, 0, 0]}, separators=(",", ":"))

if __name__ == "__main__":
    adb("shell", "am", "force-stop", PKG)
    xml = read()
    assert "<map>" in xml and len(xml) > 200, "could not read prefs"
    if sys.argv[1] == "prayer_log": xml = set_string(xml, "prayer.log", prayer_log())
    elif sys.argv[1] == "clear_recent": xml = drop(xml, "search.recent")
    write(xml)

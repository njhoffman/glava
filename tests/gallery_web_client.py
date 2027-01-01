#!/usr/bin/env python3
"""The page's requests to examples/gallery_web.py, for tests/gallery.bats, which runs this on Xvfb with a sandbox"""
import json
import os
import re
import shutil
import subprocess
import sys
import time
import urllib.error
import urllib.request

server = subprocess.Popen([os.environ["EX"] + "/gallery.sh", "web", "--port=0"], stdout=subprocess.PIPE, text=True)
url = re.search(r"http://\S+/", server.stdout.readline())[0]


def ask(path, body=None, **headers):
    """(status, what it says)"""
    send = {"Content-Type": "application/json"} if body is not None else {}
    send.update({k.replace("_", "-"): v for k, v in headers.items()})
    r = urllib.request.Request(url + path, None if body is None else json.dumps(body).encode(), send)
    try:
        with urllib.request.urlopen(r, timeout=30) as f:
            raw, status = f.read(), f.status
    except urllib.error.HTTPError as e:
        raw, status = e.read(), e.code
    try:
        return status, json.loads(raw)
    except ValueError:
        return status, raw


def check(ok, *what):
    if not ok:
        sys.exit("FAILED: %s" % " ".join(map(str, what)))


def until(f, seconds=30):
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        out = f()
        if out:
            return out
        time.sleep(0.2)
    return None


def windows(name):
    out = subprocess.run(["xdotool", "search", "--name", "^GLava gallery: %s$" % name], capture_output=True, text=True).stdout
    return out.split()


try:
    status, page = ask("")
    check(status == 200 and b"GLava gallery" in page, "the page:", status)
    status, got = ask("api/presets")
    names = [p["name"] for p in got["presets"]]
    check(names == ["bars", "wave"] and "fire" in got["styles"], "presets:", names)

    # another site's page, by a request of its own or a name that leads here
    for path, body, headers in (("api/presets", None, {"Host": "evil.test"}), ("api/stop", {}, {"Origin": "http://evil.test"}),
                                ("api/stop", {}, {"Content_Type": "text/plain"})):
        status, _ = ask(path, body, **headers)
        check(status in (403, 415), "another site's request passes:", path, headers, status)
    for path in ("clip/../gallery.sh", "clip/%2e%2e%2fgallery.sh", "nothing"):
        check(ask(path)[0] == 404, path)

    status, got = ask("api/preset?name=bars&style=own")
    width = next(s for s in got["settings"] if s["name"] == "BAR_WIDTH")
    check(width["kind"] == "pixels" and not width["edited"], width)
    status, got = ask("api/run", {"name": "bars", "style": "own"})
    check(status == 200 and got["live"]["name"] == "bars", "run:", got)
    window = until(lambda: windows("bars"))
    check(window, "no window")

    change = {"name": "bars", "style": "own", "flag": "-D"}
    status, got = ask("api/change", {**change, "values": {"BAR_WIDTH": "PX(20)"}})
    check(status == 200 and "'BAR_WIDTH=PX(20)'" in got["command"], "change:", got)
    for values in ({"BAR_WIDTH": "PX(20"}, {"NOSUCH": "1"}, {"BAR_WIDTH": "1\n-r x"}, {"BAR_WIDTH": 3}):
        check(ask("api/change", {**change, "values": values})[0] == 400, "a bad value passes:", values)
    time.sleep(1)
    check(windows("bars") == window, "a change opened another window")
    # one glava cannot draw is said, and the window comes back with the next
    ask("api/change", {**change, "values": {"COLOR": "nonsense"}})
    check(until(lambda: "nonsense" in ((ask("api/status")[1]["live"] or {}).get("error") or "")), "no error:", ask("api/status"))
    ask("api/change", {**change, "values": {"COLOR": None}})
    check(until(lambda: windows("bars")) and not ask("api/status")[1]["live"]["error"], "it stays broken:", ask("api/status"))

    status, got = ask("api/export", {"name": "bars", "style": "own", "as": "from-glava"})
    check(status == 200 and got["said"] == "Preset from-glava added", "export:", got)
    status, got = ask("api/try", {"name": "bars", "style": "own"})
    check(status == 200 and got["said"] == "Bars shows on the desktop, unsaved", "try:", got)
    check(ask("api/untry", {})[0] == 200, "untry")
    check(ask("api/save", {"name": "bars", "style": "own", "as": "../x"})[0] == 400, "a name with a path passes")
    check(ask("api/save", {"name": "bars", "style": "own", "as": "wave"})[0] == 400, "another preset's name passes")
    status, got = ask("api/save", {"name": "bars", "style": "own", "as": "mine", "title": "Mine"})
    check(status == 200, "save:", got)
    mine = next(p for p in ask("api/presets")[1]["presets"] if p["name"] == "mine")
    check(mine["title"] == "Mine" and mine["mine"], mine)
    check(ask("api/rate", {"name": "mine", "style": "own", "value": "3"})[1] == {"rating": 3}, "rate")

    if shutil.which("ffmpeg"):
        clip = until(lambda: ask("api/clips", {"name": "wave", "styles": ["own"]})[1]["own"], 60)
        check(clip, "no clip:", ask("api/status"))
        status, raw = ask("clip/" + clip)
        check(status == 200 and raw[:4] == b"\x1aE\xdf\xa3", "not a webm:", status)
        status, part = ask("clip/" + clip, Range="bytes=4-9")
        check(status == 206 and part == raw[4:10], "part of a clip:", status)
    else:
        check("ffmpeg" in ask("api/status")[1]["clips"], "the missing ffmpeg is not said")
    check(ask("api/stop", {})[1]["live"] is None and until(lambda: not windows("mine")), "the window stays")
finally:
    server.terminate()
    check(server.wait(20) == 0, "it ends with", server.returncode)

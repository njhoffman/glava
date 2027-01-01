#!/usr/bin/env python3
"""Which sound the gallery's windows listen to.

  gallery_audio.py now          look once, and write the answer to GALLERY_STATE/audio.now
  gallery_audio.py watch PID    keep looking while process PID runs, and have the open windows follow a change
  gallery_audio.py next         the next choice: automatic, each output that plays, the generated signal
  gallery_audio.py label        the choice in words
  gallery_audio.py args         glava's arguments for it, each ended by a NUL (none for the default output and the signal)

Automatic is the default output while it plays, else one that does: music sent to another output, or to a virtual one
that relays it from elsewhere, leaves the default output silent. The choice is in GALLERY_STATE: `synthetic` for the
generated signal, `audio` with an output's name, neither for automatic. It needs pactl (and parec, to tell an output
that plays silence from one that is heard); without them it is always the default output.
"""
import array
import json
import os
import subprocess
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import gallery_data as data

GALLERY = str(Path(__file__).resolve().parent / "gallery.sh")
EVERY = float(os.environ.get("GALLERY_AUDIO_SECONDS") or 3)
HEAR = os.environ.get("GALLERY_HEAR_SECONDS") or "0.5"  # the longest wait for an output's sound; more in the tests


def state():
    d = os.environ.get("GALLERY_STATE")
    return Path(d) if d and Path(d).is_dir() else data.fail("no GALLERY_STATE")


def pactl(*args):
    try:
        out = subprocess.run(["pactl", *args], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                             stderr=subprocess.DEVNULL, timeout=3, env={**os.environ, "LC_ALL": "C"})
    except (OSError, subprocess.TimeoutExpired):
        return ""
    return out.stdout.decode("utf-8", "replace") if out.returncode == 0 else ""


def listing(what):
    try:
        return json.loads(pactl("-f", "json", "list", what) or "[]")
    except ValueError:
        return []


def heard(names):
    """Those of the outputs with a sound on them: a third of a second of each, all at once"""
    runs = {}
    for n in names:
        try:
            runs[n] = subprocess.Popen(["timeout", "-k", "1", HEAR, "parec", "-d", n + ".monitor", "--format=s16le", "--rate=8000",
                                        "--channels=1", "--latency-msec=50"], stdin=subprocess.DEVNULL,
                                       stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
        except OSError:
            return list(names)  # no parec: a stream that plays counts as heard
    out = []
    for n, p in runs.items():
        raw = p.communicate()[0]
        samples = array.array("h")
        samples.frombytes(raw[:len(raw) // 2 * 2])
        if any(abs(s) > 8 for s in samples):
            out.append(n)
    return out


def look(last=None):
    """{"outputs": [{name, title, plays}], "default": name}, the default output first"""
    default, sinks = pactl("get-default-sink").strip(), listing("sinks")
    fed = {i.get("sink") for i in listing("sink-inputs") if not i.get("corked")}
    names = [s["name"] for s in sinks if s.get("index") in fed]
    playing = set(heard(names) if names else ())
    outputs = [{"name": s["name"], "title": s.get("description") or s["name"], "plays": s["name"] in playing}
               for s in sinks]
    outputs.sort(key=lambda o: o["name"] != default)
    return {"default": default, "outputs": outputs, "auto": automatic(outputs, default, last)}


def automatic(outputs, default, last):
    """The default output while it plays, else the one chosen last while it does, else another that does; in silence
    it stays where it was, so a pause between two songs moves nothing"""
    plays = [o["name"] for o in outputs if o["plays"]]
    for n in (default, last):
        if n in plays:
            return n
    if plays:
        return plays[0]
    return last if last in [o["name"] for o in outputs] else default


def read_now(d):
    try:
        return json.loads((d / "audio.now").read_text())
    except (OSError, ValueError):
        return None


def refresh(d):
    now = look((read_now(d) or {}).get("auto"))
    tmp = d / ("audio.now.%d" % os.getpid())
    tmp.write_text(json.dumps(now))
    tmp.replace(d / "audio.now")
    return now


def choice(d):
    if (d / "synthetic").exists():
        return "signal"
    try:
        return (d / "audio").read_text().strip() or "auto"
    except OSError:
        return "auto"


def chosen(d, now=None):
    """(the choice, its output or None, in words)"""
    what, now = choice(d), now or read_now(d) or {"default": "", "outputs": [], "auto": ""}
    if what == "signal":
        return what, None, "generated signal"
    name = now["auto"] if what == "auto" else what
    o = next((o for o in now["outputs"] if o["name"] == name), None)
    if not o:
        return what, None, "default output" if what == "auto" else name + " (gone)"
    return what, o, ("auto, " if what == "auto" else "") + o["title"] + ("" if o["plays"] else " (silent)")


def args(d):
    what, o, _ = chosen(d)
    now = read_now(d) or {"default": ""}
    # the default output is glava's own choice, and glava follows it when it changes
    if o is None or (what == "auto" and o["name"] == now["default"]):
        return []
    return ["-r", 'setsource "%s.monitor"' % o["name"]]


def step(d):
    """Automatic, each output that plays, the signal, and round again"""
    now = refresh(d)
    have = ["auto"] + [o["name"] for o in now["outputs"] if o["plays"]] + ["signal"]
    what = choice(d)
    to = have[(have.index(what) + 1) % len(have)] if what in have else "auto"
    for f in ("synthetic", "audio"):
        (d / f).unlink(missing_ok=True)
    if to == "signal":
        (d / "synthetic").touch()
    elif to != "auto":
        (d / "audio").write_text(to + "\n")


def watch(d, pid):
    said = None
    while d.is_dir() and Path("/proc/%d" % pid).exists():
        before = args(d)
        try:
            refresh(d)
            words = chosen(d)[2]
            if args(d) != before or words != said:
                subprocess.run([GALLERY, "--audio-changed"] + (["windows"] if args(d) != before else []),
                               stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            said = words
        except OSError:
            if d.is_dir():
                raise
        time.sleep(EVERY)


def main(argv):
    if not argv or argv[0] in ("-h", "--help"):
        print(__doc__.strip(), file=sys.stdout if argv else sys.stderr)
        return 0 if argv else 2
    d = state()
    if argv == ["now"]:
        refresh(d)
    elif argv[0] == "watch" and len(argv) == 2 and argv[1].isdigit():
        watch(d, int(argv[1]))
    elif argv == ["next"]:
        step(d)
    elif argv == ["label"]:
        print(chosen(d)[2])
    elif argv == ["args"]:
        sys.stdout.write("".join(a + "\0" for a in args(d)))
    else:
        print(__doc__.strip(), file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    try:
        sys.exit(data.run(main))
    except KeyboardInterrupt:
        sys.exit(130)

#!/usr/bin/env python3
"""Measures what each of the gallery's presets costs, so they can be compared.

  gallery_bench.py [--runs=N] [--size=WxH] [PRESET...]     measure them (all), print the table, and keep the numbers
  gallery_bench.py --show [PRESET]                         the numbers kept: the table, or a line about one

Each preset runs alone, in its own colors, with the generated signal and no limit on its frame rate, and glava times
its own frames (GLAVA_BENCH_FRAMES). From those come what it costs at 60 frames a second:

  frame   milliseconds a frame takes, CPU and GPU together (the median of the runs)
  60 fps  the share of each 1/60 s that is: near 100% it cannot keep up
  CPU     percent of one core at 60 frames a second
  memory  the most main memory it used; video its video memory, where nvidia-smi says

The windows must stay in sight, and what else uses the GPU adds to the numbers: they compare presets of one run on one
machine, not machines. They are kept in ~/.local/state/glava/gallery-bench.json, where the gallery's preview finds them.
examples/gallery.sh starts it (`gallery.sh --bench`). Presets that fail are named (status 1). It needs X11.
"""
import json
import os
import re
import shutil
import statistics
import subprocess
import sys
import tempfile
import time
import xml.etree.ElementTree as ET
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import gallery_data as data

GALLERY = str(Path(__file__).resolve().parent / "gallery.sh")
FRAMES, WARMUP, LIMIT = 500, 60, 60
SPREAD = 25  # percent between a preset's runs from which its number is marked as uncertain


def store():
    return Path(os.environ.get("XDG_STATE_HOME") or Path.home() / ".local/state") / "glava" / "gallery-bench.json"


def kept():
    try:
        return json.loads(store().read_text())
    except (OSError, ValueError):
        return {"presets": {}}


def video_memory(pid):
    """MiB, None where nvidia-smi does not say"""
    try:
        out = subprocess.run(["nvidia-smi", "-q", "-x"], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                             stderr=subprocess.DEVNULL, timeout=5).stdout
        for p in ET.fromstring(out).iter("process_info"):
            if p.findtext("pid") == str(pid):
                return int(p.findtext("used_memory").split()[0])
    except (OSError, subprocess.TimeoutExpired, ET.ParseError, ValueError, AttributeError):
        pass
    return None


def peak_memory(pid):
    """MiB, None when it has ended"""
    try:
        m = re.search(r"VmHWM:\s+(\d+)", Path("/proc/%d/status" % pid).read_text())
        return int(m.group(1)) / 1024 if m else None
    except OSError:
        return None


def measure(g, name, size, video):
    """One run: {frame_ms, p99_ms, cpu_ms, memory[, video]}; a Failure says why not"""
    preset = g.preset(name)
    with tempfile.TemporaryDirectory(prefix="glava-gallery-bench.") as tmp:
        d = Path(tmp)
        config, fifo = d / "config", d / "audio.fifo"
        if preset.path.name == "preset":
            shutil.copytree(preset.path.parent, config, ignore=shutil.ignore_patterns("preset"))
        else:
            config.mkdir()
        os.mkfifo(fifo)
        # after the preset's own: the same size for each, and nothing that waits
        args = [os.environ.get("GLAVA") or "glava", "--config-dir", str(config), "-a", "fifo", "-s", str(fifo),
                *g.args(name), "-r", "setgeometry 60 60 %d %d" % size, "-r", "setfocused false", "-r", "setswap 0",
                "-r", "setframerate 0", "-r", 'settitle "GLava benchmark: %s"' % name]
        source = subprocess.Popen([GALLERY, "--signal", str(fifo), "22050"], stdin=subprocess.DEVNULL,
                                  stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        memory, gpu, run = None, None, None
        try:
            with open(d / "log", "w+", errors="replace") as log:
                run = subprocess.Popen(args, stdin=subprocess.PIPE, stdout=log, stderr=subprocess.STDOUT, env={
                    **os.environ, "GLAVA_BENCH_FRAMES": str(FRAMES), "GLAVA_BENCH_WARMUP": str(WARMUP)})
                try:
                    run.stdin.write("".join(x + "\n" for x in preset.pipe).encode())
                    run.stdin.flush()
                except BrokenPipeError:
                    pass  # it has ended: said below
                end, started = time.monotonic() + LIMIT, time.monotonic()
                while run.poll() is None:
                    memory = peak_memory(run.pid) or memory
                    if video and not gpu and time.monotonic() - started > 0.5:
                        gpu = video_memory(run.pid)
                    if time.monotonic() > end:
                        data.fail("%s: not done after %d seconds" % (name, LIMIT))
                    time.sleep(0.02)
                log.seek(0)
                said = log.read()
        finally:
            for p in (run, source):
                if p and p.poll() is None:
                    p.kill()
                if p:
                    p.wait()
            if run:
                try:
                    run.stdin.close()
                except BrokenPipeError:
                    pass
    m = re.search(r"^GLAVA_BENCH (\{.*\})$", said, re.M)
    if not m:
        lines = [x for x in said.splitlines() if x.strip()]
        data.fail("%s: %s" % (name, lines[-1] if lines else "glava said nothing (status %d)" % run.returncode))
    b = json.loads(m.group(1))
    if b.get("skipped"):
        data.fail("%s: its window was hidden for %d frames" % (name, b["skipped"]))
    out = {"frame_ms": 1000 / b["fps"], "p99_ms": b["frame_ms"]["p99"], "cpu_ms": 10 * b["cpu_pct"] / b["fps"],
           "memory": memory or 0}
    if gpu:  # 0 is before it had any
        out["video"] = gpu
    return out


def combine(runs):
    """The median of each number, and how far apart the frame times were, in percent"""
    out = {k: round(statistics.median([r[k] for r in runs if k in r]), 3) for k in {k for r in runs for k in r}}
    times = [r["frame_ms"] for r in runs]
    out["spread"] = round(100 * (max(times) - min(times)) / statistics.median(times))
    return out


def order(presets):
    return sorted(presets, key=lambda n: (presets[n]["frame_ms"], n))


def table(found):
    presets = found["presets"]
    width = max([len(n) for n in presets] + [6])
    print("%-*s %9s %7s %7s %8s %7s" % (width, "preset", "frame", "60 fps", "CPU", "memory", "video"))
    for n in order(presets):
        p = presets[n]
        print("%-*s %6.2f ms %6.1f%% %6.1f%% %4.0f MiB %7s%s" % (
            width, n, p["frame_ms"], p["frame_ms"] * 6, p["cpu_ms"] * 6, p["memory"],
            "%.0f MiB" % p["video"] if "video" in p else "-",
            "  (its runs differ by %d%%)" % p["spread"] if p.get("spread", 0) > SPREAD else ""))


def line(found, name):
    """What the preview says about one; nothing when it was not measured"""
    p = found["presets"].get(name)
    if p:
        print("%.2f ms a frame at %s (%d of %d, cheapest first), %.1f%% CPU at 60 fps, %.0f MiB" % (
            p["frame_ms"], found.get("size", "?"), order(found["presets"]).index(name) + 1, len(found["presets"]),
            p["cpu_ms"] * 6, p["memory"]))


def main(argv):
    runs, size, show, names = 3, (800, 600), False, []
    for a in argv:
        m = re.fullmatch(r"--size=([1-9]\d{1,4})x([1-9]\d{1,4})", a)
        if a in ("-h", "--help"):
            print(__doc__.strip())
            return 0
        if a == "--bench":  # after a switch of its own
            continue
        if a == "--show":
            show = True
        elif re.fullmatch(r"--runs=[1-9]\d?", a):
            runs = int(a[7:])
        elif m:
            size = int(m[1]), int(m[2])
        elif a.startswith("-"):
            data.fail("--bench takes --runs=N (1 to 99), --size=WxH, --show and presets, not " + a)
        else:
            names.append(a)
    if show:
        found = kept()
        if names:
            line(found, names[0])
        elif found["presets"]:
            table(found)
        else:
            data.fail("nothing measured yet (glava-gallery --bench)")
        return 0
    g = data.Gallery()
    everything, names = not names, names or [n for n in sorted(g.presets) if not g.hidden(n)]
    for n in names:
        g.preset(n)
    video, results, failed = bool(shutil.which("nvidia-smi")), {n: [] for n in names}, {}
    print("%d presets, %d runs each, at %dx%d: keep the windows in sight" % (len(names), runs, *size), flush=True)
    for i in range(runs):  # in rounds: what the machine does meanwhile spreads over all of them
        for n in names:
            if n in failed:
                continue
            try:
                results[n].append(measure(g, n, size, video and i == 0))
            except data.Failure as e:
                failed[n] = str(e)
                print("FAIL  %s" % e, flush=True)
        print("round %d of %d done" % (i + 1, runs), flush=True)
    now = {"date": time.strftime("%Y-%m-%d %H:%M"), "size": "%dx%d" % size, "runs": runs,
           "presets": {n: combine(r) for n, r in results.items() if r and n not in failed}}
    if now["presets"]:
        print()
        table(now)
        old = kept()
        if not everything and old.get("size") == now["size"]:  # some measured again: with the others as they were
            now["presets"] = {**old["presets"], **now["presets"]}
        if everything or old.get("size") in (None, now["size"]):
            store().parent.mkdir(parents=True, exist_ok=True)
            tmp = store().with_suffix(".new")
            tmp.write_text(json.dumps(now, indent=1, sort_keys=True) + "\n")
            tmp.replace(store())
    return 1 if failed else 0


if __name__ == "__main__":
    try:
        sys.exit(data.run(main))
    except KeyboardInterrupt:
        sys.exit(130)

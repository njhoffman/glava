#!/usr/bin/env python3
"""Random --pipe lines and reloads, for tests/asan.bats: pipe_fuzz.py GLAVA FIFO SECONDS SEED

Runs GLAVA on $DISPLAY with a tone on FIFO and, for SECONDS, sends it random lines (the same ones for a SEED): values,
#request, #define, #undef and #reload, some broken. Then a last `#reload`, whose ID must come back, and TERM. Exits 0
when glava took it all and ended normally; its output goes to stderr. None of the requests makes a new window, since a
reload that does ends glava on a configuration error, as it should.
"""
import json
import math
import os
import random
import signal
import struct
import subprocess
import sys
import threading
import time

TOKENS = [
    "#request", "#define", "#undef", "#reload", "fg", "fg2", "bg", "=", "background", "mod", "bars", "wave", "circle",
    "halo", "vu", "graph", "radial", "setgeometry", "0", "0", "50%", "50%", "setbg", "#ff", "#ff000080", "setmonitor",
    "screen", '"', '"none"', "setsource", "COLOR", "@fg:@fg2:@bg:(1", "COLOR_MODE", "FLOW", "PULSE", "PALETTE",
    "#fff,", "@fg", "@x:(@fg:#", "(", ")", "1e9", "-1", "nan", "BLOOM", "50", "CENTER", "SCOPE", "WAVE", "SPARKS",
    "PARTICLES", "3", "setavgframes", "16", "1", "setbufscale", "4", "setsmoothpass", "false", "TRUE", "setaccelfft",
    "setinterpolate", "true", "setbufsize", "4096", "setsamplesize", "256", "setmirror", "x" * 140, "y" * 5000,
    "@x:" + "(" * 1500, "\\", "##", "/*", "\t", "NBARS", "C_RADIUS", "BAR_WIDTH", '"a b', "image", "setchannel",
    "mono", "setopacity", "none", "setreference", "600", "setsamplerate", "44100", "setidle", "\xff",
]
HEADS = ["#request ", "#define ", "#undef ", "", "fg = ", "#reload ", "#reload"]


def tone(fifo, stop):
    fd = os.open(fifo, os.O_RDWR)  # never blocks at open, whatever glava does
    data = b"".join(struct.pack("<hh", v, v) for v in (int(12000 * math.sin(i * 0.125)) for i in range(512)))
    os.set_blocking(fd, False)
    while not stop.wait(512 / 22050):
        try:
            os.write(fd, data)
        except BlockingIOError:
            pass  # not read: the audio is restarting


def main():
    glava, fifo, seconds, seed = sys.argv[1], sys.argv[2], float(sys.argv[3]), int(sys.argv[4])
    rng = random.Random(seed)
    events, stop = [], threading.Event()
    r, w = os.pipe()
    p = subprocess.Popen(
        [glava, "-a", "fifo", "-s", fifo, "-r", "setgeometry 0 0 200 150", "-r", "setopacity none", f"--status-fd={w}",
         "--pipe=fg", "--pipe=fg2", "--pipe=bg", "--pipe=background"],
        stdin=subprocess.PIPE, stdout=sys.stderr, pass_fds=[w])
    os.close(w)

    def read_events():
        with os.fdopen(r, errors="replace") as f:
            events.extend(map(json.loads, f))

    def wait_for(want, limit):
        end = time.time() + limit
        while time.time() < end and p.poll() is None:
            if any(map(want, list(events))):
                return True
            time.sleep(0.1)
        return False

    def send(line):
        p.stdin.write(line.encode("latin-1") + b"\n")
        p.stdin.flush()

    threading.Thread(target=read_events, daemon=True).start()
    threading.Thread(target=tone, args=(fifo, stop), daemon=True).start()
    sent, problem = [], None
    try:
        if not wait_for(lambda e: e["event"] == "ready", 30):
            problem = "no window"
        end = time.time() + seconds
        while not problem and time.time() < end:
            head = rng.choice(HEADS)
            line = head
            if head != "#reload":
                line += " ".join(rng.choice(TOKENS) for _ in range(rng.randint(1, 5)))
            sent.append(line)
            send(line)
            time.sleep(0.15 if head == "#reload" else 0.005)
        if not problem:
            send("#reload the-end")
            if not wait_for(lambda e: e.get("id") == "the-end", 30):
                problem = "no answer to the last reload"
    except BrokenPipeError:
        problem = "the pipe closed"
    stop.set()
    if p.poll() is None and not problem:
        p.send_signal(signal.SIGTERM)
    try:
        rc = p.wait(20)
    except subprocess.TimeoutExpired:
        p.kill()
        rc, problem = p.wait(), problem or "TERM did not end it"
    if rc and not problem:
        problem = "it failed"
    names = [e["event"] for e in events]
    print(f"seed {seed}: {len(sent)} lines, {names.count('reload')} reloads, {names.count('reload_failed')} failed,"
          f" exit status {rc}")
    if problem:
        print(f"{problem}; the last lines sent:", *(repr(line[:200]) for line in sent[-12:]), sep="\n  ")
    return 1 if problem else 0


sys.exit(main())

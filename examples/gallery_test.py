#!/usr/bin/env python3
"""Runs the gallery's presets and styles and says which of them do not work.

  gallery_test.py [--all] [--jobs=N] [--keep=DIR] [PRESET...]

Each runs in a small window of its own on the current display, with the generated signal. It works when glava opens its
window, says nothing on its standard error, and draws something that moves. Without --all: every preset in its own
colors, and every style once with each module; --all: every preset in every style it takes. PRESET: those alone, in every
style. --keep saves a picture of each that fails, and glava's words. Status 1 when one fails.

examples/gallery.sh starts it (`gallery.sh --test`). GLAVA is the binary. It needs python3-gi (GTK 3) and X11.
"""
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import gallery_data as data
from gallery_demo import GALLERY, ends_with_us

from gi.repository import Gdk, GdkX11

WIDTH, HEIGHT, GAP = 320, 180, 12
LIMIT = float(os.environ.get("GALLERY_TEST_SECONDS") or 12)  # for a window to open, draw and move
# not the preset's: it is being stopped, and what the display lacks (Xvfb)
QUIET = ("Interrupt received", "WARNING: no compositor is running", "WARNING: no GLX swap control extension")


def combinations(g, names, everything):
    """(preset, style) pairs, in the order of the list"""
    for n in names:
        g.preset(n)
    if names or everything:
        return [(n, s) for n in names or sorted(g.presets) for s in g.styles_of(n)]
    seen, out = set(), []
    for n in sorted(g.presets):
        for s in g.styles_of(n):
            if s == data.OWN or (g.presets[n].module, s) not in seen:
                out.append((n, s))
                if s != data.OWN:
                    seen.add((g.presets[n].module, s))
    return out


def picture(display, xid):
    """The window's pixels, None while it cannot be read"""
    Gdk.error_trap_push()
    w = GdkX11.X11Window.foreign_new_for_display(display, xid)
    # get_geometry asks the server: get_width is what GDK saw first, from before the window took its size
    _, _, width, height = w.get_geometry() if w else (0, 0, 0, 0)
    shot = Gdk.pixbuf_get_from_window(w, 0, 0, width, height) if width > 1 and height > 1 else None
    Gdk.flush()
    return None if Gdk.error_trap_pop() else shot


def colors(shot):
    """The red, green and blue bytes, without alpha and the rows' padding"""
    n, row, width = shot.get_n_channels(), shot.get_rowstride(), shot.get_width()
    raw = shot.read_pixel_bytes().get_data()
    rows = (raw[y * row:y * row + width * n] for y in range(shot.get_height()))
    return b"".join(bytes(v for i, v in enumerate(r) if i % 4 != 3) if n == 4 else r for r in rows)


def drawn(pixels):
    """Something is there: more than one pixel in a thousand stands out from the most common brightness"""
    count = [0] * 256
    for v in pixels[1::3]:
        count[v] += 1
    for v in pixels[2::3]:
        count[v] += 1
    base = max(range(256), key=count.__getitem__)
    return sum(c for v, c in enumerate(count) if abs(v - base) > 20) * 1000 > sum(count)


class Run:
    def __init__(self, g, name, style, slot, across):
        self.name, self.style, self.slot = name, style, slot
        self.window = self.first = self.shot = None
        self.saw = False
        self.end = time.monotonic() + LIMIT
        self.dir = Path(tempfile.mkdtemp(prefix="glava-gallery-test."))
        config, fifo = self.dir / "config", self.dir / "audio.fifo"
        preset = g.preset(name)
        if preset.path.name == "preset":
            shutil.copytree(preset.path.parent, config, ignore=shutil.ignore_patterns("preset"))
        else:
            config.mkdir()
        os.mkfifo(fifo)
        x, y = slot % across, slot // across
        args = [os.environ.get("GLAVA") or "glava", "--config-dir", str(config), "-a", "fifo", "-s", str(fifo),
                "-r", 'settitle "GLava test: %s (%s)"' % (name, style), "-r", "setfocused false"]
        # after the preset's own geometry, which would put the windows on top of each other: without a compositor
        # only what is not covered can be read
        place = ["-r", "setgeometry %d %d %d %d" % (GAP + x * (WIDTH + GAP), 40 + y * (HEIGHT + 3 * GAP), WIDTH, HEIGHT)]
        self.status, self.log = self.dir / "status", self.dir / "log"
        self.signal = subprocess.Popen([GALLERY, "--signal", str(fifo), "22050"], stdin=subprocess.DEVNULL,
                                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, preexec_fn=ends_with_us)
        with open(self.status, "w") as status, open(self.log, "w") as log:
            self.process = subprocess.Popen(args + g.args(name, style) + place + ["--status-fd=%d" % status.fileno()],
                                            stdin=subprocess.PIPE, stdout=subprocess.DEVNULL, stderr=log,
                                            pass_fds=(status.fileno(),), preexec_fn=ends_with_us)
        try:
            self.process.stdin.write("".join(x + "\n" for x in preset.pipe).encode())
            self.process.stdin.flush()
        except BrokenPipeError:
            pass  # it has ended: said below

    def said(self):
        lines = self.log.read_text(errors="replace").splitlines()
        return [x for x in lines if x.strip() and not x.startswith(QUIET)]

    def look(self, display):
        """None while undecided, "" when it works, else what is wrong"""
        said = self.said()
        if self.process.poll() is not None:
            return "glava ended (status %d): %s" % (self.process.returncode, said[-1] if said else "it said nothing")
        if not self.window:
            for line in self.status.read_text().splitlines():
                try:
                    e = json.loads(line)
                except ValueError:
                    continue
                if e.get("event") == "ready":
                    self.window = int(e["window"], 16)
        shot = picture(display, self.window) if self.window else None
        if shot:
            self.shot, pixels = shot, colors(shot)
            if drawn(pixels):
                self.saw = True
                if self.first is None:
                    self.first = pixels
                elif pixels != self.first:
                    return "it says: " + said[0] if said else ""
        if time.monotonic() < self.end:
            return None
        return ("no window" if not self.window else "its window cannot be read" if not self.shot
                else "nothing moves" if self.saw else "nothing drawn") + (": " + said[0] if said else "")

    def close(self):
        for p in (self.process, self.signal):
            if p.poll() is None:
                p.terminate()
        for p in (self.process, self.signal):
            try:
                p.wait(3)
            except subprocess.TimeoutExpired:
                p.kill()
                p.wait()
        try:
            self.process.stdin.close()
        except BrokenPipeError:
            pass
        shutil.rmtree(self.dir, ignore_errors=True)

    def keep(self, where):
        where.mkdir(parents=True, exist_ok=True)
        base = where / ("%s.%s" % (self.name, self.style))
        if self.shot:
            self.shot.savev(str(base) + ".png", "png", [], [])
        shutil.copy(self.log, str(base) + ".log")


def main(argv):
    everything, jobs, keep, names = False, 6, None, []
    for a in argv:
        if a in ("-h", "--help"):
            print(__doc__.strip())
            return 0
        if a == "--test":
            continue
        if a == "--all":
            everything = True
        elif a.startswith("--jobs=") and a[7:].isdigit() and 1 <= int(a[7:]) <= 32:
            jobs = int(a[7:])
        elif a.startswith("--keep=") and a[7:]:
            keep = Path(a[7:])
        elif a.startswith("-"):
            data.fail("--test takes --all, --jobs=N (1 to 32), --keep=DIR and presets, not " + a)
        else:
            names.append(a)
    g = data.Gallery()
    todo = combinations(g, names, everything)
    display = Gdk.Display.get_default() or data.fail("--test: cannot open the X display")
    monitor = display.get_monitor(0).get_geometry()
    across = max(1, (monitor.width - GAP) // (WIDTH + GAP))
    jobs = min(jobs, across * max(1, (monitor.height - 40) // (HEIGHT + 3 * GAP)), len(todo))
    print("%d to run, %d at a time" % (len(todo), jobs), flush=True)
    running, free, failed, done, started = [], list(range(jobs)), [], 0, time.monotonic()
    queue = iter(todo)
    try:
        while True:
            while free:
                pair = next(queue, None)
                if pair is None:
                    break
                running.append(Run(g, *pair, free.pop(0), across))
            if not running:
                break
            for r in list(running):
                wrong = r.look(display)
                if wrong is None:
                    continue
                if wrong:
                    failed.append(r)
                    print("FAIL  %s, %s: %s" % (r.name, r.style, wrong), flush=True)
                    if keep:
                        r.keep(keep)
                running.remove(r)
                r.close()
                free.append(r.slot)
                done += 1
                if done % 100 == 0:
                    print("%d of %d, %d failed" % (done, len(todo), len(failed)), flush=True)
            time.sleep(0.1)
    finally:
        for r in running:
            r.close()
    print("%d run, %d failed, in %d s" % (done, len(failed), time.monotonic() - started))
    return 1 if failed or g.broken else 0


if __name__ == "__main__":
    try:
        sys.exit(data.run(main))
    except KeyboardInterrupt:
        sys.exit(130)

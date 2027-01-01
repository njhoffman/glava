#!/usr/bin/env python3
"""The gallery as a web page: clips of every preset in every color style, and each setting with a control of its own.

  gallery_web.py [--port=N] [--open]     serve it on 127.0.0.1 until Ctrl-C (default port: 8477)
  gallery_web.py --record [--all]        record the clips that are missing (--all: of every style too), and end

A preset opened there runs in a glava window beside the browser, and follows each control as it moves (#define and #reload
over --pipe). What is changed is saved as a preset of your own (gallery_data.py), or handed to backdrop.

Clips are recorded on a display of their own (Xvfb), so nothing shows while they are made: the presets in their own
colors first, a style when it is first looked at. They are kept in ~/.cache/glava/gallery, named for what decides their
picture: the preset and style, the module's shaders and the source of glava's renderer. So a change to one of those records
them anew, and another version of glava alone does not. One that no gallery has used for a week is deleted. That needs
Xvfb and ffmpeg; without them the page has no clips and works otherwise.
examples/gallery.sh starts it (`gallery.sh web`). GLAVA is the binary.
"""
import collections
import concurrent.futures
import contextlib
import ctypes
import hashlib
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, unquote, urlsplit

sys.path.insert(0, str(Path(__file__).resolve().parent))
import gallery_audio as audio
import gallery_bench as bench
import gallery_data as data
import gallery_editor as editor

HERE = Path(__file__).resolve().parent
GALLERY = str(HERE / "gallery.sh")
PORT = 8477
WIDTH, HEIGHT, RATE, SECONDS = 480, 270, 24, 3
FORMAT = "2"  # of the clips: another number records them all anew
RENDERER = ("render.c", "bands.c", "autogain.c", "glsl_ext.c")  # what draws them; meson.build has the same list
KEEP_DAYS = 7  # how long a clip that no gallery uses stays
WORKERS = 3


def ends_with_us(libc=ctypes.CDLL(None)):
    """In a child before it runs its program: TERM it when the thread that started it ends"""
    libc.prctl(1, signal.SIGTERM)  # PR_SET_PDEATHSIG


def glava():
    return os.environ.get("GLAVA") or "glava"


def stop(*processes):
    for p in processes:
        if p and p.poll() is None:
            p.terminate()
    for p in processes:
        if p:
            try:
                p.wait(3)
            except subprocess.TimeoutExpired:
                p.kill()
                p.wait()


def start(g, name, args, where, source, **options):
    """glava with the preset's own module and the audio `source` (None: the generated signal): (glava, signal)"""
    preset, config = g.preset(name), where / "config"
    if preset.path.name == "preset":
        shutil.copytree(preset.path.parent, config, ignore=shutil.ignore_patterns("preset"))
    else:
        config.mkdir()
    tones, command = None, [glava(), "--config-dir", str(config)]
    if source is None:
        fifo = where / "audio.fifo"
        os.mkfifo(fifo)
        command += ["-a", "fifo", "-s", str(fifo)]
        tones = subprocess.Popen([GALLERY, "--signal", str(fifo), "22050"], stdin=subprocess.DEVNULL,
                                 stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, preexec_fn=ends_with_us)
    else:
        command += source
    try:
        run = subprocess.Popen(command + args, stdin=subprocess.PIPE, preexec_fn=ends_with_us, **options)
    except OSError as e:
        stop(tones)
        data.fail("cannot run %s: %s" % (glava(), e.strerror))
    tell(run, preset.pipe)
    return run, tones


def tell(run, lines):
    with contextlib.suppress(BrokenPipeError, ValueError):
        run.stdin.write("".join(x + "\n" for x in lines).encode())
        run.stdin.flush()


def renderer():
    """Names the renderer by its source: the checkout's, or what the build noted of it beside an installed gallery"""
    with contextlib.suppress(OSError):
        return hashlib.sha256(b"".join((HERE.parent / "glava" / f).read_bytes() for f in RENDERER)).hexdigest()
    with contextlib.suppress(OSError):
        return (HERE / "renderer.sha256").read_text().split()[0]
    return subprocess.run([glava(), "--version"], capture_output=True, text=True).stdout.strip()


def shaders_of(module):
    """Names what the module draws with: its shaders and defaults, and those every module shares"""
    top = editor.shader_dir()
    if top is None:
        return subprocess.run([glava(), "--version"], capture_output=True, text=True).stdout.strip()
    files = [top / f for f in ("rc.glsl", "env_default.glsl", "smooth_parameters.glsl", module + ".glsl")]
    files += sorted(f for d in (module, "util") for f in (top / d).rglob("*"))
    found = hashlib.sha256()
    for f in files:
        if f.is_file():
            found.update(("%s\0%s\0" % (f.relative_to(top), hashlib.sha256(f.read_bytes()).hexdigest())).encode())
    return found.hexdigest()


class Clips:
    """The recorded clips, and the threads that record the missing ones"""

    def __init__(self):
        self.dir = Path(os.environ.get("XDG_CACHE_HOME") or Path.home() / ".cache") / "glava" / "gallery"
        self.queue, self.failed, self.busy = collections.OrderedDict(), {}, set()
        self.changed = threading.Condition()
        self.display, self.server, self.over = None, None, False
        self.renderer, self.shaders = renderer(), {}
        self.index, self.indexing = {}, threading.Lock()
        missing = [p for p in ("Xvfb", "ffmpeg") if not shutil.which(p)]
        self.why_not = "clips need %s" % " and ".join(missing) if missing else ""

    def open(self):
        if self.why_not:
            return
        r, w = os.pipe()
        # started by the main thread, which outlives the others: PDEATHSIG goes by the thread
        self.server = subprocess.Popen(["Xvfb", "-displayfd", str(w), "-screen", "0", "%dx%dx24" % (WIDTH * WORKERS, HEIGHT),
                                        "-nolisten", "tcp"], pass_fds=(w,), stdin=subprocess.DEVNULL,
                                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, preexec_fn=ends_with_us)
        os.close(w)
        with os.fdopen(r) as f:
            number = f.readline().strip()
        if not number:
            self.why_not = "clips: Xvfb does not start"
            return
        self.display = ":" + number
        self.dir.mkdir(parents=True, exist_ok=True)
        for slot in range(WORKERS):
            threading.Thread(target=self.work, args=(slot,), daemon=True).start()

    def close(self):
        with self.changed:
            self.over = True
            self.queue.clear()
            self.changed.notify_all()
            self.changed.wait_for(lambda: not self.busy, 10)
        stop(self.server)

    def file(self, g, name, style):
        """Where its clip is, or goes: named for all that decides what it shows"""
        preset = g.preset(name)
        args = data_args(g, name, style)
        module = data.module_of(args)
        if module not in self.shaders:
            self.shaders[module] = shaders_of(module)
        key = [FORMAT, self.renderer, self.shaders[module], *args, *preset.pipe]
        if preset.path.name == "preset":
            for f in sorted(preset.path.parent.rglob("*")):
                if f.is_file():
                    key.append(hashlib.sha256(f.read_bytes()).hexdigest())
        return self.dir / (hashlib.sha256("\0".join(key).encode()).hexdigest()[:24] + ".webm")

    def tidy(self, g):
        """Delete the clips that no gallery has used for KEEP_DAYS. Those of this one count as used now; another install's,
        with other shaders, are kept by its own use"""
        found = {(n, s): self.file(g, n, s).name for n in g.presets for s in g.styles_of(n)}
        mine = set(found.values())
        old, gone = time.time() - KEEP_DAYS * 86400, 0
        for f in self.dir.glob("*"):
            if not re.fullmatch(r"[0-9a-f]{24}\.(webm|part\d+)", f.name):
                continue
            with contextlib.suppress(OSError):  # another gallery may have been faster
                if f.name in mine:
                    os.utime(f)
                elif f.stat().st_mtime < old:
                    f.unlink()
                    gone += 1
        self.write_index(g, {pair: f for pair, f in found.items() if (self.dir / f).is_file()})
        return gone

    def write_index(self, g, clips):
        """index.json beside the clips, for other programs: each preset with a clip, its clips by style and its cost.
        With the clips given, those alone; a list of the gallery that ran last"""
        costs = bench.kept()["presets"]
        with self.indexing:
            self.index.update(clips)
            presets = {}
            for (name, style), f in sorted(self.index.items()):
                p = g.presets.get(name)
                if p is None:  # deleted since
                    continue
                c = costs.get(name)
                e = presets.setdefault(name, {"title": p.title, "module": p.module, "clips": {}, "cost": c and {
                    k: c.get(k) for k in ("frame_ms", "cpu_ms", "memory")}})
                e["clips"][style] = f
            with contextlib.suppress(OSError):  # no directory (no clips), or a full disk: the clips are there without it
                new = self.dir / ("index.%d.part" % os.getpid())
                new.write_text(json.dumps({"format": 1, "presets": presets}, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
                new.replace(self.dir / "index.json")

    def ask(self, g, pairs, first=False):
        """Record these when they are missing; with `first`, before what waits"""
        if self.why_not:
            return
        with self.changed:
            for pair in reversed(pairs) if first else pairs:
                f = self.file(g, *pair)
                if f.exists() or f in self.busy or f in self.failed:
                    continue
                self.queue.setdefault(f, (g, *pair))
                if first:
                    self.queue.move_to_end(f, last=False)
            self.changed.notify_all()

    def work(self, slot):
        while True:
            with self.changed:
                self.changed.wait_for(lambda: self.queue or self.over)
                if self.over:
                    return
                f, (g, name, style) = self.queue.popitem(last=False)
                self.busy.add(f)
            try:
                self.record(g, name, style, f, slot)
                self.write_index(g, {(name, style): f.name})
            except (OSError, data.Failure, subprocess.SubprocessError) as e:
                self.failed[f] = str(e)
                data.warn("no clip of %s, %s: %s" % (name, style, e))
            finally:
                with self.changed:
                    self.busy.discard(f)
                    self.changed.notify_all()

    def record(self, g, name, style, to, slot):
        x = slot * WIDTH
        args = data_args(g, name, style)
        args += ["-r", "setgeometry %d 0 %d %d" % (x, WIDTH, HEIGHT), "-r", "setdecorated false", "-r", "setframerate 30"]
        # a waterfall has to fill its window first
        settle = 6 if "waterfall" in g.preset(name).module else 2.5
        with tempfile.TemporaryDirectory(prefix="glava-clip.") as tmp:
            d = Path(tmp)
            with open(d / "log", "w+", errors="replace") as log:
                run, tones = start(g, name, args + ["--status-fd=%d" % log.fileno()], d, None, stdout=log, stderr=log,
                                   pass_fds=(log.fileno(),),
                                   env={**os.environ, "DISPLAY": self.display, "GLAVA_WM_WAIT": "0"})
                try:
                    end = time.monotonic() + 20
                    while '"event":"ready"' not in Path(log.name).read_text(errors="replace"):
                        if run.poll() is not None or time.monotonic() > end:
                            said = [s for s in Path(log.name).read_text(errors="replace").splitlines() if not s.startswith("{")]
                            data.fail(said[-1] if said else "glava opened no window")
                        time.sleep(0.05)
                    time.sleep(settle)
                    new = d / "clip.webm"
                    out = subprocess.run(
                        ["nice", "ffmpeg", "-nostdin", "-loglevel", "error", "-f", "x11grab", "-draw_mouse", "0",
                         "-framerate", str(RATE), "-video_size", "%dx%d" % (WIDTH, HEIGHT), "-i", "%s+%d,0" % (self.display, x),
                         "-t", str(SECONDS), "-c:v", "libvpx-vp9", "-deadline", "realtime", "-cpu-used", "7", "-crf", "36",
                         "-b:v", "0", "-pix_fmt", "yuv420p", "-an", str(new)], capture_output=True, text=True, timeout=60)
                    if out.returncode or run.poll() is not None:
                        data.fail(out.stderr.strip().splitlines()[-1] if out.stderr.strip() else "glava ended")
                finally:
                    stop(run, tones)
                    with contextlib.suppress(BrokenPipeError):
                        run.stdin.close()
            part = to.with_suffix(".part%d" % slot)
            shutil.copyfile(new, part)
            part.replace(to)

    def waiting(self):
        return len(self.queue) + len(self.busy)


def data_args(g, name, style):
    """The preset in the style as it is saved, without edits: what a clip shows"""
    return list(g.styled(name, style))


class Live:
    """The glava window that follows the page"""

    def __init__(self, state):
        self.state = state
        self.run = self.tones = self.dir = None
        self.name = self.style = self.args = None
        self.error, self.stale = "", False
        self.source = []
        # one thread that stays: glava ends with the thread that started it, and a request's ends with the request
        self.starter = concurrent.futures.ThreadPoolExecutor(1)

    def running(self):
        return self.run is not None and self.run.poll() is None

    def show(self, g, name, style):
        """The preset with its edits: in the open window when that can take the change, else in a new one"""
        args = g.args(name, style)
        source = None if (self.state / "synthetic").exists() else audio.args(self.state)
        if self.running() and name == self.name and source == self.source and not self.stale:
            lines = data.live_changes(self.args, args, {n: d for n, d, _ in editor.settings(data.module_of(args))},
                                      {n: v for n, _, _, _, v in editor.requests() if v})
            if lines is not None:
                self.args, self.style, self.error = args, style, ""
                if lines:
                    tell(self.run, lines + ["#reload"])
                return
        self.close()
        self.name, self.style, self.args, self.source = name, style, args, source
        self.error, self.stale = "", False
        self.dir = tempfile.TemporaryDirectory(prefix="live.", dir=self.state)
        pipe = [] if any(a == "--pipe" or a.startswith(("--pipe=", "-p")) for a in args) else ["--pipe=fg"]
        r, w = os.pipe()
        log = open(Path(self.dir.name) / "log", "w")
        try:
            self.run, self.tones = self.starter.submit(start, g, name, [
                "-r", "setgeometry 60 60 960 540", "-r", "setfocused false", "-r", 'settitle "GLava gallery: %s"' % name,
                *args, *pipe, "--status-fd=%d" % w], Path(self.dir.name), source, stdout=log, stderr=log, pass_fds=(w,)).result()
        except data.Failure:
            os.close(r)
            raise
        finally:
            os.close(w)
            log.close()
        threading.Thread(target=self.listen, args=(r, self.run), daemon=True).start()

    def listen(self, fd, run):
        with os.fdopen(fd, errors="replace") as f:
            for line in f:
                try:
                    e = json.loads(line)
                except ValueError:
                    continue
                if run is not self.run:
                    return
                if e.get("event") == "error":
                    self.error = self.error or e.get("message") or "glava reports an error"  # the first says most
                elif e.get("event") == "reload_failed":
                    self.stale = True  # it runs with something else than it was told: the next change opens it anew

    def close(self):
        run, self.run = self.run, None
        if run:
            stop(run, self.tones)
            with contextlib.suppress(BrokenPipeError):
                run.stdin.close()
            self.tones = None
            self.dir.cleanup()


class Site:
    """What the page asks for. One request at a time: they change files and the window"""

    def __init__(self, state):
        self.state, self.lock = state, threading.RLock()
        self.clips, self.live = Clips(), Live(state)
        self.g = data.Gallery()

    def reload(self):
        self.g = data.Gallery()

    def presets(self):
        g, costs, mine = self.g, bench.kept(), data.config_dir() / "presets"
        ranks = {n: i + 1 for i, n in enumerate(bench.order(costs["presets"]))}
        out = []
        for n in sorted(g.presets):
            p, c = g.presets[n], costs["presets"].get(n)
            out.append({
                "name": n, "title": p.title, "shows": p.headers.get("shows", ""), "module": p.module, "hidden": g.hidden(n),
                "mine": mine.resolve() in p.path.resolve().parents, "edited": data.edited(n),
                "styles": [{"name": s, "rating": g.rating(n, s), "clip": self.clip(n, s)} for s in g.styles_of(n)],
                "cost": c and {"frame_ms": c["frame_ms"], "cpu": c["cpu_ms"] * 6, "memory": c["memory"],
                               "rank": ranks[n], "of": len(ranks)}})
        return {"presets": out, "styles": {s: {"title": g.style_title(s), "kind": "static" if s == data.OWN else g.styles[s].kind,
                                               "colors": [] if s == data.OWN else editor.stops(g.styles[s].defines.get("PALETTE", ""))}
                                           for s in [data.OWN, *g.styles]}}

    def clip(self, name, style):
        f = self.clips.file(self.g, name, style)
        return f.name if f.exists() else None

    def preset(self, name, style):
        g = self.g
        if style not in g.styles_of(name):
            data.fail("%s has no style %s" % (name, style))
        args, edits = g.args(name, style), data.read_edits(name)
        mine, asked = data.defines(args), data.defines(args, "-r")
        settings = []
        for n, default, about in editor.settings(g.preset(name).module):
            base = editor.plain(default)
            settings.append({
                "name": n, "kind": editor.kind(n, default), "about": about, "choices": editor.CHOICES.get(n, ()),
                "installed": base, "value": mine.get(n, base), "set": n in mine, "edited": n in edits["-D"]})
        requests = [{"name": n, "kind": "hex" if takes.startswith("RRGGBB") else "amount" if NUMBER.fullmatch(was) else "text",
                     "choices": choices, "about": about[:1].upper() + about[1:], "installed": bare(was),
                     "value": bare(asked.get(n, was)), "set": n in asked, "edited": n in edits["-r"]}
                    for n, takes, choices, about, was in editor.requests()]
        return {"name": name, "style": style, "module": g.preset(name).module, "settings": settings, "requests": requests,
                "colors": list(data.COLORS), "edited": data.edited(name), "bakes": data.bakes(name, style),
                "command": command(args)}

    def change(self, name, style, flag, values):
        """Set some settings (null: as installed) in the window and the page, saved nowhere yet"""
        if flag not in data.SEPARATOR or not isinstance(values, dict):
            data.fail("a change is settings (-D) or requests (-r)")
        g, known = self.g, {n: d for n, d, _ in editor.settings(self.g.preset(name).module)}
        takes = {r[0]: r for r in editor.requests()}
        for k, v in values.items():
            if v is not None and (not isinstance(v, str) or "\n" in v or "\0" in v or len(v) > 2000):
                data.fail("%s: a value is one line of text" % k)
            if flag == "-D":
                if k not in known:
                    data.fail("%s has no setting %s" % (g.preset(name).module, k))
                problem = v is not None and editor.wrong(k, known[k], v)
            else:
                problem = k not in takes and "no request %s here" % k
            if problem:
                data.fail(problem)
        edits, saved = data.read_edits(name), data.defines(g.styled(name, style), flag)
        for k, v in values.items():
            if v == saved.get(k):
                edits[flag].pop(k, None)
            else:
                edits[flag][k] = v
        data.write_edits(name, edits)
        if self.live.running() and self.live.name == name:
            self.live.show(g, name, style)
        return self.preset(name, style)

    def save(self, name, style, as_name, title):
        data.check_name(as_name)
        if title and ("\n" in title or len(title) > 200):
            data.fail("a title is one short line")
        shipped = as_name in self.g.presets
        if shipped and as_name != name:
            data.fail("there is a preset %s already" % as_name)
        baked = data.bakes(name, style)  # the style's colors are the preset's own then
        f = data.save(self.g, name, as_name, style)
        if title:
            text = f.read_text(encoding="utf-8")
            line = "# title: " + title
            text = re.sub(r"(?m)^# *title:.*$", lambda _: line, text, count=1) if re.search(r"(?m)^# *title:", text) else line + "\n" + text
            data.write_file(f, text)
        self.reload()
        if self.live.name == name:
            self.live.close()
            self.live.show(self.g, as_name, style if not baked and style in self.g.styles_of(as_name) else data.OWN)
        self.clips.ask(self.g, [(as_name, data.OWN)], first=True)
        return {"name": as_name, "file": str(f)}

    def export(self, name, style, as_name):
        """The preset as it is now, a look of backdrop's"""
        data.check_name(as_name)
        return self.backdrop(name, style, "import", as_name)

    def try_on(self, name, style):
        """The preset as it is now on the desktop, where backdrop shows its visualizers: nothing is saved"""
        said = self.backdrop(name, style, "try")["said"]
        return {"said": said.splitlines()[0] if said else ""}

    def backdrop(self, name, style, action, *more):
        """`backdrop visualizer ACTION` of a file with the preset (name None: of none): what it says"""
        if not shutil.which("backdrop"):
            data.fail("backdrop is not installed")
        args = self.g.args(name, style) if name else []
        with tempfile.TemporaryDirectory(prefix="glava-export.") as d:
            if name:
                f = Path(d) / (name + ".preset")
                f.write_text("\n".join(["# title: " + self.g.preset(name).title, *data.arg_lines(args)]) + "\n", encoding="utf-8")
                more = (str(f), *more)
            try:
                out = subprocess.run(["backdrop", "visualizer", action, *more], stdin=subprocess.DEVNULL, capture_output=True,
                                     text=True, timeout=30, env={**os.environ, "NO_COLOR": "1"})
            except subprocess.TimeoutExpired:
                data.fail("backdrop does not answer")
        said = (out.stdout + out.stderr).strip()
        if out.returncode:
            data.fail("backdrop: " + (said.splitlines()[-1] if said else "status %d" % out.returncode))
        return {"said": said}

    def status(self):
        live = self.live
        if live.running() and live.source is not None and audio.args(self.state) != live.source:
            live.show(self.g, live.name, live.style)  # another output plays now
        return {"live": {"name": live.name, "style": live.style, "error": live.error} if live.running() else None,
                "ended": live.error if not live.running() else "", "waiting": self.clips.waiting(), "clips": self.clips.why_not,
                "audio": audio.chosen(self.state)[2], "backdrop": bool(shutil.which("backdrop"))}

    def post(self, what, b):
        """One change the page asks for: what it answers"""
        def text(key, default=None):
            v = b.get(key, default)
            return v if isinstance(v, str) else data.fail("needs %s" % key)
        if what == "audio":
            audio.step(self.state)
            if self.live.running():
                self.live.show(self.g, self.live.name, self.live.style)
            return self.status()
        if what == "stop":
            self.live.close()
            return self.status()
        if what == "untry":
            return self.backdrop(None, None, "try", "--clear")
        name, style = text("name"), text("style", data.OWN)
        if style not in self.g.styles_of(name):
            data.fail("%s has no style %s" % (name, style))
        if what == "run":
            self.live.show(self.g, name, style)
            return self.status()
        if what == "change":
            return self.change(name, style, text("flag"), b.get("values"))
        if what == "reset":
            data.write_edits(name, {"-D": {}, "-r": {}})
            if self.live.running() and self.live.name == name:
                self.live.show(self.g, name, style)
            return self.preset(name, style)
        if what == "save":
            return self.save(name, style, text("as"), text("title", ""))
        if what == "export":
            return self.export(name, style, text("as"))
        if what == "try":
            return self.try_on(name, style)
        if what == "rate":
            data.rate(self.g, name, style, text("value"))
            self.reload()
            return {"rating": self.g.rating(name, style)}
        if what == "clips":
            styles = b.get("styles")
            if not isinstance(styles, list) or not all(s in self.g.styles_of(name) for s in styles):
                data.fail("needs the preset's styles")
            self.clips.ask(self.g, [(name, s) for s in styles], first=True)
            return {s: self.clip(name, s) for s in styles}
        return None


NUMBER = re.compile(r"-?(\d+\.?\d*|\.\d+)")


def bare(value):
    """A request's one word without its quotes, which it does not need"""
    m = re.fullmatch(r'"([\w.!+-]+)"', value)
    return m[1] if m else value


def command(args):
    safe = re.compile(r"[A-Za-z0-9_=./:#,@+-]+")
    return " ".join(["glava"] + [a if safe.fullmatch(a) else "'%s'" % a.replace("'", "'\\''") for a in args])


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    site = None

    def log_message(self, *args):
        pass

    def ours(self):
        """Only the page itself: another site's script reaches this port too, by a request or a name that points here"""
        port = self.server.server_address[1]
        hosts = {"%s:%d" % (h, port) for h in ("127.0.0.1", "localhost")}
        origin = self.headers.get("Origin")
        return self.headers.get("Host") in hosts and (origin is None or origin.partition("://")[2] in hosts)

    def answer(self, status, body, kind="application/json", **headers):
        raw = body if isinstance(body, bytes) else (json.dumps(body) + "\n").encode()
        self.send_response(status)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(raw)))
        self.send_header("X-Content-Type-Options", "nosniff")
        for k, v in {"Cache-Control": "no-store", **headers}.items():
            self.send_header(k.replace("_", "-"), v)
        self.end_headers()
        with contextlib.suppress(ConnectionError):
            self.wfile.write(raw)

    def guard(self, act):
        try:
            if not self.ours():
                self.close_connection = True
                self.answer(403, {"error": "not from this page"})
            else:
                act()
        except data.Failure as e:
            self.answer(400, {"error": str(e)})
        except ConnectionError:
            self.close_connection = True
        except Exception as e:  # noqa: BLE001 (one request's failure is that request's)
            print("gallery: web: %s: %s" % (type(e).__name__, e), file=sys.stderr)
            self.answer(500, {"error": "%s: %s" % (type(e).__name__, e)})

    def do_GET(self):
        self.guard(self.get)

    def do_POST(self):
        self.guard(self.post)

    def get(self):
        url, site = urlsplit(self.path), self.site
        q = {k: v[0] for k, v in parse_qs(url.query).items()}
        if url.path == "/":
            self.answer(200, (HERE / "gallery_web.html").read_bytes(), "text/html; charset=utf-8", Content_Security_Policy=(
                "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; connect-src 'self'; "
                "media-src 'self'; img-src 'self' data:; frame-ancestors 'none'"))
        elif url.path.startswith("/clip/"):
            self.clip(unquote(url.path[6:]))
        elif url.path == "/api/presets":
            with site.lock:
                self.answer(200, site.presets())
        elif url.path == "/api/preset":
            with site.lock:
                self.answer(200, site.preset(q.get("name", ""), q.get("style", data.OWN)))
        elif url.path == "/api/status":
            with site.lock:
                self.answer(200, site.status())
        else:
            self.answer(404, {"error": "nothing here"})

    def clip(self, name):
        f = self.site.clips.dir / name
        if not re.fullmatch(r"[0-9a-f]{24}\.webm", name) or not f.is_file():
            self.answer(404, {"error": "no such clip"})
            return
        raw = f.read_bytes()
        cache = {"Cache-Control": "max-age=31536000, immutable", "Accept-Ranges": "bytes"}
        # a browser loops a video by asking for its start again
        m = re.fullmatch(r"bytes=(\d+)-(\d*)", self.headers.get("Range") or "")
        if m and int(m[1]) < len(raw):
            a, b = int(m[1]), min(int(m[2] or len(raw) - 1), len(raw) - 1)
            self.answer(206, raw[a:b + 1], "video/webm", Content_Range="bytes %d-%d/%d" % (a, b, len(raw)), **cache)
        else:
            self.answer(200, raw, "video/webm", **cache)

    def post(self):
        size = int(self.headers.get("Content-Length") or 0)
        # a form of another site cannot send this type without asking first
        if self.headers.get("Content-Type", "").partition(";")[0] != "application/json" or size > 65536:
            self.close_connection = True
            self.answer(415, {"error": "needs a little JSON"})
            return
        try:
            b = json.loads(self.rfile.read(size) or b"{}")
        except ValueError:
            b = None
        if not isinstance(b, dict):
            data.fail("needs a JSON object")
        with self.site.lock:
            out = self.site.post(self.path[len("/api/"):] if self.path.startswith("/api/") else "", b)
        self.answer(*((200, out) if out is not None else (404, {"error": "nothing here"})))


class Server(ThreadingHTTPServer):
    daemon_threads = True

    def handle_error(self, request, client_address):
        if not isinstance(sys.exc_info()[1], ConnectionError):  # a browser may leave at any moment
            super().handle_error(request, client_address)


def record(site, everything):
    g, clips = site.g, site.clips
    if clips.why_not:
        data.fail(clips.why_not)
    pairs = [(n, s) for n in sorted(g.presets) for s in (g.styles_of(n) if everything else [data.OWN])]
    clips.ask(g, pairs)
    total = clips.waiting()
    print("%d clips, %d to record" % (len(pairs), total), flush=True)
    said = total
    while clips.waiting():
        time.sleep(1)
        if clips.waiting() <= said - 25:
            said = clips.waiting()
            print("%d of %d" % (total - said, total), flush=True)
    print("recorded %d, %d failed; they are in %s" % (total - len(clips.failed), len(clips.failed), clips.dir))
    return 1 if clips.failed else 0


def main(argv):
    port, show, only, everything = PORT, False, False, False
    for a in argv:
        if a in ("-h", "--help"):
            print(__doc__.strip())
            return 0
        if a == "web":  # after a switch of its own
            continue
        if re.fullmatch(r"--port=\d{1,5}", a) and int(a[7:]) < 65536:
            port = int(a[7:])
        elif a == "--open":
            show = True
        elif a == "--record":
            only = True
        elif a == "--all":
            everything = True
        else:
            data.fail("web takes --port=N, --open, --record and --all, not " + a)

    def leave(*_):
        raise KeyboardInterrupt
    signal.signal(signal.SIGTERM, leave)
    signal.signal(signal.SIGHUP, leave)
    with tempfile.TemporaryDirectory(prefix="glava-gallery-web.", dir=os.environ.get("XDG_RUNTIME_DIR")) as tmp:
        os.environ["GALLERY_STATE"] = tmp
        site, server = Site(Path(tmp)), None
        try:
            if not only:
                Handler.site = site
                try:
                    server = Server(("127.0.0.1", port), Handler)
                except OSError as e:
                    data.fail("cannot serve on port %d: %s" % (port, e.strerror))
            site.clips.open()
            site.clips.tidy(site.g)
            if only:
                return record(site, everything)
            audio.refresh(site.state)
            subprocess.Popen([str(HERE / "gallery_audio.py"), "watch", str(os.getpid())], stdin=subprocess.DEVNULL,
                             stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, preexec_fn=ends_with_us)
            site.clips.ask(site.g, [(n, data.OWN) for n in sorted(site.g.presets)])
            url = "http://127.0.0.1:%d/" % server.server_address[1]
            print("The gallery is on %s (Ctrl-C ends it)" % url, flush=True)
            if site.clips.why_not:
                print("gallery: " + site.clips.why_not, file=sys.stderr)
            if show and shutil.which("xdg-open"):
                subprocess.Popen(["xdg-open", url], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                 stderr=subprocess.DEVNULL, start_new_session=True)
            server.serve_forever()
        except KeyboardInterrupt:
            return 0
        finally:
            site.live.close()
            site.clips.close()
            if server:
                server.server_close()


if __name__ == "__main__":
    sys.exit(data.run(main))

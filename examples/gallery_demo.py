#!/usr/bin/env python3
"""GLava's demo mode: runs the gallery's presets one after another, with text over the window and keys that work in it.

  gallery_demo.py [--focus] [PRESET]     start with PRESET (the first without one); --focus gives its window the keyboard

examples/gallery.sh starts it (ctrl-d in the list, or `gallery.sh --demo`). GLAVA is the binary, GALLERY_DEMO_SECONDS
how long a preset stays (20), GALLERY_STATE the gallery's state directory (a temporary one without it). The text is a
see-through window that lets clicks through, kept above glava's; it needs python3-gi (GTK 3) and X11. The keys come from
glava itself (--status-fd's `key` events), so they work while its window has the focus.
"""
import ctypes
import functools
import json
import os
import shlex
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import time
import warnings
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import gallery_audio as audio
import gallery_data as data

warnings.simplefilter("ignore", DeprecationWarning)  # GTK 3 itself is
os.environ["GDK_BACKEND"] = "x11"
os.environ["GDK_SCALE"] = "1"  # pixels, as glava's own window
os.environ["NO_AT_BRIDGE"] = "1"  # no widgets here for the accessibility bus, which only adds a warning without one
try:
    import gi
    gi.require_version("Gtk", "3.0")
    gi.require_version("Gdk", "3.0")
    gi.require_version("GdkX11", "3.0")
    gi.require_version("PangoCairo", "1.0")
    gi.require_foreign("cairo")
    import cairo
    from gi.repository import GLib
    # nor for the theme: what GTK finds wrong with the desktop's is not the gallery's to say (other warnings are)
    GLib.log_set_handler("Gtk", GLib.LogLevelFlags.LEVEL_WARNING, lambda domain, level, message, _:
                         "Theme parsing error" in message or print("%s: %s" % (domain, message), file=sys.stderr), None)
    from gi.repository import GdkX11, Gtk, Pango, PangoCairo  # noqa: F401 (GdkX11 gives a window its get_xid)
except (ImportError, ValueError) as e:
    sys.exit("gallery: demo mode needs GTK 3 for Python (python3-gi, python3-gi-cairo, gir1.2-gtk-3.0): %s" % e)

GALLERY = str(Path(__file__).resolve().parent / "gallery.sh")
EDITOR = str(Path(__file__).resolve().parent / "gallery_editor.py")
SECONDS = float(os.environ.get("GALLERY_DEMO_SECONDS") or 20)
START_LIMIT = 20  # seconds for a glava to open its window
STARS = ("removed next time", "★☆☆", "★★☆", "★★★")


def ends_with_us(libc=ctypes.CDLL(None)):
    """In a child before it runs its program: TERM it when this process ends, however it ends"""
    libc.prctl(1, signal.SIGTERM)  # PR_SET_PDEATHSIG


def guarded(callback):
    """A GLib callback that an exception does not end: GLib drops a timer whose callback raised. It is said once"""
    @functools.wraps(callback)
    def call(self, *args, **options):
        try:
            return callback(self, *args, **options)
        except Exception as e:  # noqa: BLE001 (whatever it was, the demo and its windows go on)
            if not isinstance(e, data.Failure):
                e = "%s: %s" % (type(e).__name__, e)
            data.warn("demo: %s: %s" % (callback.__name__, e))
            return callback.__name__ in ("tick", "second", "lines")  # the others run once
    return call


class Xlib:
    """The few X calls GDK does not make for another program's window"""

    class Attributes(ctypes.Structure):
        _fields_ = [(n, ctypes.c_int) for n in ("x", "y", "width", "height", "border_width", "depth")] + [
            ("visual", ctypes.c_void_p), ("root", ctypes.c_ulong)] + [
            (n, ctypes.c_int) for n in ("cls", "bit_gravity", "win_gravity", "backing_store")] + [
            ("backing_planes", ctypes.c_ulong), ("backing_pixel", ctypes.c_ulong), ("save_under", ctypes.c_int),
            ("colormap", ctypes.c_ulong), ("map_installed", ctypes.c_int), ("map_state", ctypes.c_int),
            ("all_event_masks", ctypes.c_long), ("your_event_mask", ctypes.c_long),
            ("do_not_propagate_mask", ctypes.c_long), ("override_redirect", ctypes.c_int), ("screen", ctypes.c_void_p)]

    class Changes(ctypes.Structure):
        _fields_ = [(n, ctypes.c_int) for n in ("x", "y", "width", "height", "border_width")] + [
            ("sibling", ctypes.c_ulong), ("stack_mode", ctypes.c_int)]

    def __init__(self):
        x = self.x = ctypes.CDLL("libX11.so.6")
        ulong, ptr = ctypes.c_ulong, ctypes.c_void_p
        x.XOpenDisplay.restype = ptr
        x.XOpenDisplay.argtypes = [ctypes.c_char_p]
        x.XDefaultRootWindow.restype = ulong
        x.XDefaultRootWindow.argtypes = [ptr]
        x.XGetWindowAttributes.argtypes = [ptr, ulong, ptr]
        x.XTranslateCoordinates.argtypes = [ptr, ulong, ulong, ctypes.c_int, ctypes.c_int, ptr, ptr, ptr]
        x.XQueryTree.argtypes = [ptr, ulong, ptr, ptr, ptr, ptr]
        x.XFree.argtypes = [ptr]
        x.XConfigureWindow.argtypes = [ptr, ulong, ctypes.c_uint, ptr]
        x.XGetInputFocus.argtypes = [ptr, ptr, ptr]
        x.XSync.argtypes = [ptr, ctypes.c_int]
        x.XInternAtom.restype = ulong
        x.XInternAtom.argtypes = [ptr, ctypes.c_char_p, ctypes.c_int]
        x.XGetWindowProperty.argtypes = [ptr, ulong, ulong, ctypes.c_long, ctypes.c_long, ctypes.c_int, ulong,
                                         ptr, ptr, ptr, ptr, ptr]
        # a window may go away between two calls: that is not an error here (the default handler exits)
        self.handler = ctypes.CFUNCTYPE(ctypes.c_int, ptr, ptr)(lambda d, e: 0)
        x.XSetErrorHandler.argtypes = [ptr]
        x.XSetErrorHandler(ctypes.cast(self.handler, ptr))
        self.d = x.XOpenDisplay(None) or data.fail("demo mode: cannot open the X display")
        self.root = x.XDefaultRootWindow(self.d)

    def geometry(self, w):
        """(x, y, width, height) on the screen, None unless the window is there to be seen"""
        a = self.Attributes()
        if not self.x.XGetWindowAttributes(self.d, w, ctypes.byref(a)) or a.map_state != 2:
            return None
        px, py, child = ctypes.c_int(), ctypes.c_int(), ctypes.c_ulong()
        self.x.XTranslateCoordinates(self.d, w, self.root, 0, 0, ctypes.byref(px), ctypes.byref(py), ctypes.byref(child))
        return px.value, py.value, a.width, a.height

    def fullscreen(self, w):
        state, full = (self.x.XInternAtom(self.d, n, 0) for n in (b"_NET_WM_STATE", b"_NET_WM_STATE_FULLSCREEN"))
        kind, size, n, left = ctypes.c_ulong(), ctypes.c_int(), ctypes.c_ulong(), ctypes.c_ulong()
        got = ctypes.POINTER(ctypes.c_ulong)()
        if self.x.XGetWindowProperty(self.d, w, state, 0, 64, 0, 4, ctypes.byref(kind), ctypes.byref(size),  # 4: XA_ATOM
                                     ctypes.byref(n), ctypes.byref(left), ctypes.byref(got)) or not got:
            return False
        try:
            return full in got[:n.value]
        finally:
            self.x.XFree(got)

    def top(self, w):
        """The window's outermost parent: the window manager's frame, or itself"""
        for _ in range(16):
            root, parent, kids, n = ctypes.c_ulong(), ctypes.c_ulong(), ctypes.c_void_p(), ctypes.c_uint()
            if not self.x.XQueryTree(self.d, w, ctypes.byref(root), ctypes.byref(parent), ctypes.byref(kids),
                                     ctypes.byref(n)):
                return w
            if kids:
                self.x.XFree(kids)
            if parent.value in (0, root.value):
                return w
            w = parent.value
        return w

    def raise_over(self, w, below):
        c = self.Changes(sibling=self.top(below), stack_mode=0)
        self.x.XConfigureWindow(self.d, w, (1 << 5) | (1 << 6), ctypes.byref(c))
        self.x.XSync(self.d, 0)

    def focused(self, w):
        if not w:
            return False
        f, revert = ctypes.c_ulong(), ctypes.c_int()
        self.x.XGetInputFocus(self.d, ctypes.byref(f), ctypes.byref(revert))
        return f.value not in (0, 1) and self.top(f.value) == self.top(w)


def escape(s):
    return GLib.markup_escape_text(str(s))


class Overlay(Gtk.Window):
    """Panels of text over a window, in its corners: the shape is the panels alone, and clicks go through"""

    PAD = 10

    def __init__(self, xlib):
        super().__init__(type=Gtk.WindowType.POPUP)
        self.xlib, self.panels, self.at, self.over = xlib, {}, None, None
        # named as glava, so compositor rules for it (no shadow, no dimming) hold for the text too
        self.set_title("GLava")
        self.set_wmclass("glava-demo", "GLava")
        self.set_app_paintable(True)
        self.set_accept_focus(False)
        visual = self.get_screen().get_rgba_visual()
        self.clear = visual is not None and self.get_screen().is_composited()
        if self.clear:
            self.set_visual(visual)
        self.connect("draw", self.paint)
        self.realize()
        self.get_window().input_shape_combine_region(cairo.Region(), 0, 0)

    def follow(self, w):
        """Over window w (None: hidden)"""
        at = self.xlib.geometry(w) if w else None
        if at is None or not any(self.panels.values()):
            self.at = None
            self.hide()
            return
        if at != self.at:
            self.at = at
            self.move(at[0], at[1])
            self.resize(at[2], at[3])
            self.set_default_size(at[2], at[3])
            self.reshape()
        if not self.get_visible():
            self.show()
        self.xlib.raise_over(self.get_window().get_xid(), w)

    def show_text(self, where, markup):
        if self.panels.get(where) != markup:
            self.panels[where] = markup
            self.reshape()
            self.queue_draw()

    def layouts(self):
        """Each panel's layout and rectangle"""
        if not self.at:
            return
        _, _, width, height = self.at
        for where in ("top-left", "top-right", "bottom-center", "middle-center"):
            markup = self.panels.get(where)
            if not markup:
                continue
            layout = self.create_pango_layout("")
            font = Pango.FontDescription("sans")
            font.set_absolute_size(max(11, min(height / 45, 18)) * Pango.SCALE)
            layout.set_font_description(font)
            layout.set_width(max(width - 4 * self.PAD, 1) * Pango.SCALE)
            layout.set_ellipsize(Pango.EllipsizeMode.END)
            layout.set_height(max(height - 4 * self.PAD, 1) * Pango.SCALE)
            layout.set_markup(markup, -1)
            layout.set_tabs(self.tabs(layout))
            _, ink = layout.get_pixel_extents()
            w, h = ink.width + 2 * self.PAD, ink.height + self.PAD
            x = {"left": self.PAD, "right": width - w - self.PAD}.get(where.split("-")[-1], (width - w) // 2)
            y = {"top": self.PAD, "middle": (height - h) // 2}.get(where.split("-")[0], height - h - self.PAD)
            yield layout, ink, x, y, w, h

    @staticmethod
    def tabs(layout):
        # a key list's and a setting list's second column
        tabs = Pango.TabArray.new(1, True)
        tabs.set_tab(0, Pango.TabAlign.LEFT, layout.get_font_description().get_size() * 6 // Pango.SCALE)
        return tabs

    def reshape(self):
        region = cairo.Region()
        for _, _, x, y, w, h in self.layouts():
            region.union(cairo.RectangleInt(int(x), int(y), int(w), int(h)))
        self.get_window().shape_combine_region(region, 0, 0)

    def paint(self, _, cr):
        for layout, ink, x, y, w, h in self.layouts():
            # over what a panel before it left there (a small window), not mixed with it
            cr.set_operator(cairo.OPERATOR_SOURCE)
            cr.set_source_rgba(0, 0, 0, 0.6 if self.clear else 1)
            cr.rectangle(x, y, w, h)
            cr.fill()
            cr.set_operator(cairo.OPERATOR_OVER)
            cr.set_source_rgba(1, 1, 1, 0.95)
            cr.move_to(x + self.PAD - ink.x, y + self.PAD / 2 - ink.y)
            PangoCairo.show_layout(cr, layout)
        return True


class Glava:
    """One running glava: its window, keys and frame rate"""

    def __init__(self, demo, name, style, focus, synthetic, full=None):
        self.demo, self.name, self.style, self.full = demo, name, style, full
        self.window = self.ended = None
        self.fps = self.ups = None
        self.error, self.undone = "", False
        self.started = time.monotonic()
        self.process = self.signal = self.log = self.read = None
        self.buffers, self.sources = {}, []
        self.dir = Path(tempfile.mkdtemp(prefix="demo.", dir=demo.state))
        try:
            self.run(focus, synthetic)
        except BaseException:
            self.close()
            raise

    def run(self, focus, synthetic):
        demo, name = self.demo, self.name
        config = self.dir / "config"
        preset = demo.gallery.preset(name)
        if preset.path.name == "preset":  # with a module of its own
            shutil.copytree(preset.path.parent, config, ignore=shutil.ignore_patterns("preset"))
        else:
            config.mkdir()
        self.args = demo.gallery.args(name, self.style)
        at = (self.full[0] + 60, self.full[1] + 60) if self.full else (60, 60)  # on the monitor the last one fills
        args = [os.environ.get("GLAVA") or "glava", "--config-dir", str(config), "-r", "setgeometry %d %d 640 360" % at,
                "-r", 'settitle "GLava demo"', "-r", "setfocused " + ("true" if focus else "false"),
                "-r", "setprintframes true"]
        if self.full:
            args += ["-r", 'addxwinstate "fullscreen"']
        if synthetic:
            fifo = self.dir / "audio.fifo"
            os.mkfifo(fifo)
            args += ["-a", "fifo", "-s", str(fifo)]
            self.signal = subprocess.Popen([GALLERY, "--signal", str(fifo), "22050"], stdin=subprocess.DEVNULL,
                                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                                           preexec_fn=ends_with_us)
        else:
            args += audio.args(demo.state)
        args += self.args
        if not any(a == "--pipe" or a.startswith(("--pipe=", "-p")) for a in self.args):
            args.append("--pipe=fg")  # for #define and #reload; a module without @fg only warns
        self.read, write = os.pipe()
        self.log = open(self.dir / "log", "w+", encoding="utf-8", errors="replace")
        try:
            self.process = subprocess.Popen(args + ["--status-fd=%d" % write], stdin=subprocess.PIPE,
                                            stdout=subprocess.PIPE, stderr=self.log, pass_fds=(write,),
                                            preexec_fn=ends_with_us)
        finally:
            os.close(write)
        for fd, take in ((self.read, self.status), (self.process.stdout.fileno(), self.frames)):
            os.set_blocking(fd, False)
            self.sources.append(GLib.io_add_watch(fd, GLib.PRIORITY_DEFAULT,
                                                  GLib.IOCondition.IN | GLib.IOCondition.HUP, self.lines, take))
        self.send(preset.pipe)

    @guarded
    def lines(self, fd, _, take):
        try:
            chunk = os.read(fd, 65536)
        except BlockingIOError:
            return True
        except OSError:
            return False
        buf = self.buffers.get(fd, b"") + chunk
        *whole, self.buffers[fd] = buf.split(b"\n")
        for line in whole:
            take(line.decode("utf-8", "replace"))
        return bool(chunk)

    def status(self, line):
        try:
            e = json.loads(line)
        except ValueError:
            return
        if e.get("event") == "ready":
            self.window = int(e["window"], 16)
            self.demo.is_ready(self)
        elif e.get("event") == "error":
            self.error = e.get("message") or ""
        elif e.get("event") == "reload_failed":
            self.undone = True
            self.demo.say("glava kept the old settings: " + self.error)
        elif e.get("event") == "key" and self is self.demo.shown:
            # a letter's case says whether shift was down, an arrow's does not
            self.demo.key(("shift+" if e.get("shift") and len(e["key"]) > 1 else "") + e["key"])

    def frames(self, line):
        if line.startswith("FPS: "):
            parts = line.replace(",", "").split()
            self.fps, self.ups = float(parts[1]), float(parts[3])

    def send(self, lines):
        try:
            self.process.stdin.write("".join(x + "\n" for x in lines).encode())
            self.process.stdin.flush()
        except (BrokenPipeError, ValueError):
            pass

    def restyle(self, style):
        """Take the style in this window, when only settings whose defaults are known change"""
        new = self.demo.gallery.args(self.name, style)
        if self.undone:
            return False  # what it runs with is not what it was told
        lines = data.live_changes(self.args, new, self.demo.defaults(data.module_of(new)))
        if lines is None:
            return False
        self.args, self.style = new, style
        self.send(lines + ["#reload"])
        return True

    def why(self):
        if self.error:
            return self.error
        self.log.seek(0)
        said = self.log.read().strip().splitlines()
        return said[-1] if said else "exit status %s" % self.process.returncode

    def close(self):
        if self.ended:
            return
        self.ended = True
        for s in self.sources:
            GLib.source_remove(s) if GLib.MainContext.default().find_source_by_id(s) else None
        for p in (self.process, self.signal):
            if p and p.poll() is None:
                p.terminate()
        for p in (self.process, self.signal):
            if p:
                try:
                    p.wait(2)
                except subprocess.TimeoutExpired:
                    p.kill()
                    p.wait()
        for f in (self.process and self.process.stdin, self.process and self.process.stdout, self.log):
            try:
                f and f.close()
            except OSError:
                pass
        if self.read is not None:
            os.close(self.read)
        shutil.rmtree(self.dir, ignore_errors=True)


class Demo:
    def __init__(self, start, focus, state):
        self.state, self.focus = state, focus
        self.gallery = data.Gallery()
        self.xlib = Xlib()
        self.overlay = Overlay(self.xlib)
        self.loop, self.over = GLib.MainLoop(), False
        self.names = self.visible()
        if not self.names:
            data.fail("no presets")
        self.name = start or self.names[0]
        self.gallery.preset(self.name)
        self.style = self.gallery.current_style(self.name)
        self.shown = self.coming = None   # the glava seen, and the one starting
        self.paused = self.help = self.all_styles = False
        self.info, self.resources = 0, 0  # 0 the name, 1 its settings, 2 nothing; 0 nothing, 1 FPS, 2 more
        self.message, self.message_until = "", 0
        self.known, self.start_timer, self.failures = {}, None, 0
        self.editor = None
        self.usage, self.usage_text, self.gpu, self.gpu_text = None, "", None, ""
        self.next_at = time.monotonic() + SECONDS
        self.seen = self.files()
        if not audio.read_now(state):  # no list that looks already
            audio.refresh(state)
            subprocess.Popen([str(Path(audio.__file__).resolve()), "watch", str(os.getpid())], stdin=subprocess.DEVNULL,
                             stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, preexec_fn=ends_with_us,
                             env={**os.environ, "GALLERY_STATE": str(state)})
        self.heard = audio.args(state)
        (state / "demo.pid").write_text("%d\n" % os.getpid())
        for s in (signal.SIGTERM, signal.SIGINT, signal.SIGHUP):
            GLib.unix_signal_add(GLib.PRIORITY_DEFAULT, s, self.quit)
        GLib.timeout_add(100, self.tick)
        GLib.timeout_add(1000, self.second)
        self.start()

    def files(self):
        """What says that the list changed this preset's style, or a rating"""
        def stamp(p):
            try:
                return p.stat().st_mtime_ns
            except OSError:
                return 0
        return self.name, stamp(data.style_state(self.name)), stamp(data.ratings_file()), \
            stamp(data.edits_file(self.name))

    def run(self):
        try:
            if not self.over:
                self.loop.run()
        finally:
            if self.editor and self.editor.poll() is None:
                self.editor.terminate()
            for g in (self.shown, self.coming):
                if g:
                    g.close()
            for f in ("demo.pid", "demo.json"):
                (self.state / f).unlink(missing_ok=True)

    def quit(self):
        self.over = True  # before the loop runs, too
        self.loop.quit()

    def visible(self):
        return [n for n in sorted(self.gallery.presets) if not self.gallery.hidden(n)]

    def defaults(self, module):
        """The module's settings as installed"""
        if module not in self.known:
            try:
                out = subprocess.run([os.environ.get("GLAVA") or "glava", "--list=defines", "-m", module],
                                     capture_output=True, text=True, timeout=5).stdout
            except (OSError, subprocess.TimeoutExpired):
                out = ""
            self.known[module] = {f[0]: f[1] for f in (x.split("\t") for x in out.splitlines()) if len(f) > 1}
        return self.known[module]

    # the preset shown

    def go(self, name, style=None, same_window=False, record=True):
        self.gallery = data.Gallery()  # what the gallery or an editor changed since
        self.names = self.visible()
        if name not in self.gallery.presets:  # deleted meanwhile: the one after its place
            if not self.names:
                print("gallery: no presets left", file=sys.stderr)
                self.quit()
                return
            name, style = next((n for n in self.names if n > name), self.names[0]), None
        self.name, self.style = name, style or self.gallery.current_style(name)
        self.next_at = time.monotonic() + SECONDS
        if record and style and style in self.gallery.styles_of(name):
            data.set_style(self.gallery, name, style)
        if same_window and self.shown and not self.coming and self.shown.name == name and self.shown.restyle(style):
            self.start_timer and GLib.source_remove(self.start_timer)
            self.start_timer = None
        else:
            # a key held down runs through the names without starting each
            self.start_timer and GLib.source_remove(self.start_timer)
            self.start_timer = GLib.timeout_add(150, self.start)
        self.tell_list()
        self.refresh()

    @guarded
    def start(self):
        self.start_timer = None
        if self.coming:
            self.coming.close()
            self.coming = None
        focus = self.focus if not self.shown else self.xlib.focused(self.shown.window)
        # a window manager may keep a window that opens under a fullscreen one hidden (i3 does), and it is never ready
        try:
            self.coming = Glava(self, self.name, self.style, focus, (self.state / "synthetic").exists(), self.filled())
        except (OSError, data.Failure) as e:  # shutil.Error is an OSError
            self.failed(self.name, "cannot run it: %s" % e)
        self.refresh()
        return False

    def filled(self):
        """Where the window shown is when it is fullscreen, else None"""
        w = self.shown and not self.shown.ended and self.shown.window
        return self.xlib.geometry(w) if w and self.xlib.fullscreen(w) else None

    def failed(self, name, why):
        """On to the next preset, unless none works"""
        self.say("%s failed: %s" % (name, why))
        (self.state / ("failed." + name)).write_text(why + "\n")
        self.failures += 1
        if self.failures >= 3 and not self.shown:
            print("gallery: three presets in a row failed, the last: " + why, file=sys.stderr)
            self.quit()
        elif self.name == name and not data.edited(name):
            self.step(1)

    def is_ready(self, g):
        if g is self.coming:
            # the next window is up: now the last one goes
            old, self.shown, self.coming = self.shown, g, None
            self.failures = 0
            self.usage = None
            if old:
                old.close()
            self.next_at = time.monotonic() + SECONDS
        self.refresh()

    def step(self, by):
        names = self.names or self.visible()
        if self.name in names:
            i = names.index(self.name) + by
        else:  # it was hidden meanwhile: the one after its place
            i = sum(n < self.name for n in names) + (0 if by > 0 else -1)
        if names:
            self.go(names[i % len(names)])

    def step_style(self, by):
        have = self.gallery.styles_of(self.name)
        if len(have) < 2:
            self.say("this preset has only its own colors")
            return
        self.go(self.name, have[(have.index(self.style) + by) % len(have) if self.style in have else 0], True)

    def rotate(self):
        have = self.gallery.styles_of(self.name)
        if self.all_styles and self.style in have and have.index(self.style) + 1 < len(have):
            self.step_style(1)
            return
        self.step(1)
        if self.all_styles:
            self.go(self.name, data.OWN)
        self.seen = self.files()

    def rate(self, value):
        data.rate(self.gallery, self.name, self.style, value)
        self.tell_list(reload=True)
        if value == "0":
            whole = self.style == data.OWN
            self.say(("%s: hidden, and removed when presets are next built" if whole else "%s: that style is hidden")
                     % self.name)
            self.step(1) if whole else self.go(self.name, None)
        else:
            self.refresh()

    # what happens

    def key(self, key):
        if key in ("Right", "l"):
            self.step(1)
        elif key in ("Left", "h"):
            self.step(-1)
        elif key in ("shift+Right", "L"):
            self.step_style(1)
        elif key in ("shift+Left", "H"):
            self.step_style(-1)
        elif key in ("0", "1", "2", "3", "KP_0", "KP_1", "KP_2", "KP_3"):
            self.rate(key[-1])
        elif key == "space":
            self.paused = not self.paused
            self.next_at = time.monotonic() + SECONDS
        elif key in ("question", "shift+question"):
            self.help = not self.help
        elif key == "i":
            self.info = (self.info + 1) % 3
        elif key == "I":
            self.resources = (self.resources + 1) % 3
            self.second()
        elif key == "c":
            self.all_styles = not self.all_styles
            self.say("every color style of each preset" if self.all_styles else "each preset in its best style")
        elif key == "a":
            audio.step(self.state)
            self.heard = audio.args(self.state)
            self.say("audio: " + audio.chosen(self.state)[2])
            self.start()
        elif key == "e":
            self.edit([self.name, self.style])
        elif key == "s" and data.edited(self.name):
            self.edit(["--save", self.name, self.style])
        elif key == "r" and data.edited(self.name):
            data.write_edits(self.name, {"-D": {}, "-r": {}})
            self.say("as it was saved")
        elif key == "Escape" and self.help:
            self.help = False
        elif key in ("q", "Escape"):
            self.quit()
        self.refresh()

    def edit(self, args):
        """The editor, or its save menu: the preset stays until it is closed"""
        if self.editor:
            return
        if not shutil.which("rofi"):
            self.say("editing needs rofi")
            return
        self.editor = subprocess.Popen([EDITOR] + args, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                       stderr=subprocess.PIPE, text=True, preexec_fn=ends_with_us)

    def edited(self):
        out, err = self.editor.communicate()
        self.editor = None
        self.next_at = time.monotonic() + SECONDS
        names = out.split()
        self.gallery = data.Gallery()
        if self.name not in self.gallery.presets or (names and names[-1] != self.name and names[-1] in self.gallery.presets):
            self.go(names[-1] if names else self.name)
        elif err.strip():
            self.say(err.strip().splitlines()[-1])
        self.tell_list(reload=True)

    @guarded
    def tick(self):
        now = time.monotonic()
        if self.editor and self.editor.poll() is not None:
            self.edited()
        g = self.coming
        if g and (g.process.poll() is not None or now - g.started > START_LIMIT):
            why = g.why() if g.process.poll() is not None else "no window after %d seconds" % START_LIMIT
            g.close()
            self.coming = None
            self.failed(g.name, why)
        if self.coming and not self.coming.full and self.filled():
            self.start()  # made fullscreen meanwhile: the one starting would stay under it
        g = self.shown
        if g and not self.coming and not self.start_timer and g.process.poll() is not None:
            if g.process.returncode:
                print("gallery: %s: %s" % (g.name, g.why()), file=sys.stderr)
            self.quit()  # its window was closed
        seen, self.seen = self.seen, self.files()
        if seen[0] == self.name and seen != self.seen:
            self.gallery = data.Gallery()
            self.names = self.visible()
            if self.name not in self.gallery.presets:
                self.go(self.name)
                return True
            style = self.gallery.current_style(self.name)
            if style != self.style or seen[3] != self.seen[3]:
                # not written back: it is what the file says, and may say another by now
                self.go(self.name, style, True, False)
            self.refresh()
        if not (self.paused or self.coming or self.start_timer or self.editor) and now >= self.next_at:
            self.rotate()
        heard = audio.args(self.state)
        if heard != self.heard:  # the watcher found another output playing
            self.heard = heard
            if not self.coming and not (self.state / "synthetic").exists():
                self.say("audio: " + audio.chosen(self.state)[2])
                self.start()
        if self.message and now > self.message_until:
            self.message = ""
            self.refresh()
        self.overlay.follow(self.shown.window if self.shown and not self.shown.ended else None)
        return True

    @guarded
    def second(self):
        g = self.shown
        if self.resources == 2 and g:
            self.usage_text = self.measure(g.process.pid)
        else:
            self.usage = None
        self.refresh()
        return True

    def measure(self, pid):
        try:
            stat = Path("/proc/%d/stat" % pid).read_text().rpartition(")")[2].split()
            status = dict(x.split(":", 1) for x in Path("/proc/%d/status" % pid).read_text().splitlines() if ":" in x)
        except OSError:
            return ""
        now, ticks = time.monotonic(), (int(stat[11]) + int(stat[12])) / os.sysconf("SC_CLK_TCK")
        cpu = "" if not self.usage else "%.1f%%" % (100 * (ticks - self.usage[1]) / max(now - self.usage[0], 0.01))
        self.usage = now, ticks
        # nvidia-smi takes a while to answer: ask, and read what it said the last time
        if self.gpu is None and shutil.which("nvidia-smi"):
            self.gpu = subprocess.Popen(["nvidia-smi", "--query-gpu=utilization.gpu,memory.used,temperature.gpu",
                                         "--format=csv,noheader"], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                                        text=True)
        elif self.gpu is not None and self.gpu.poll() is not None:
            f = [x.strip() for x in self.gpu.stdout.read().split("\n")[0].split(",")]
            self.gpu.stdout.close()
            self.gpu_text = "\nGPU, all\t%s, %s, %s C" % tuple(f) if len(f) == 3 else ""
            self.gpu = None
        return "CPU\t%s\nMemory\t%d MiB\nThreads\t%s%s" % (
            cpu or "...", int(status.get("VmRSS", "0").split()[0]) // 1024, status.get("Threads", "?").strip(), self.gpu_text)

    def say(self, message):
        self.message, self.message_until = message, time.monotonic() + 4
        self.refresh()

    # what is seen

    def refresh(self):
        show = self.overlay.show_text
        rating = self.gallery.rating(self.name, self.style)
        name = "<b>%s</b>" % escape(self.name)
        if rating is not None:
            name += "  <span foreground='#ffd060'>%s</span>" % STARS[rating]
        if data.edited(self.name):
            name += "\n<span alpha='80%'>edited: s saves, r resets</span>"
        have = self.gallery.styles_of(self.name)
        if self.style != data.OWN:
            place = "%d/%d" % (have.index(self.style) + 1, len(have)) if self.style in have else ""
            name += "\n<span alpha='80%%'>%s %s</span>" % (escape(self.gallery.style_title(self.style)), place)
        if self.paused:
            name += "\n<span alpha='70%'>paused</span>"
        if self.info == 1:
            name += "\n\n" + self.settings()
        show("top-right", "" if self.info == 2 else name)
        g, left = self.shown, ""
        if self.resources and g:
            left = "%.0f FPS" % g.fps if g.fps is not None else "... FPS"
            if self.resources == 2:
                left = "FPS\t%s" % ("%.1f" % g.fps if g.fps is not None else "...")
                if g.fps:
                    left += "\nFrame\t%.2f ms\nAudio\t%.0f updates/s" % (1000 / g.fps, g.ups)
                if g.window and self.xlib.geometry(g.window):
                    left += "\nSize\t%dx%d" % tuple(self.xlib.geometry(g.window)[2:])
                left += "\n" + self.usage_text
        show("top-left", left.strip())
        show("middle-center", self.keys() if self.help else "")
        show("bottom-center", escape(self.message))
        tmp = self.state / "demo.json.new"
        tmp.write_text(json.dumps({
            "preset": self.name, "style": self.style, "paused": self.paused, "styles": self.all_styles,
            "window": g.window if g else None, "starting": bool(self.coming or self.start_timer), "panels": {k: v for k, v in self.overlay.panels.items() if v}}) + "\n")
        tmp.replace(self.state / "demo.json")

    def settings(self):
        args, out, i = self.gallery.args(self.name, self.style), [], 0
        while i < len(args):
            a = args[i]
            if a in ("-m", "-D", "-r") and i + 1 < len(args):
                name, _, value = args[i + 1].partition("=" if a == "-D" else " ") if a != "-m" else ("module", "", args[i + 1])
                out.append((name, value))
                i += 2
            else:
                out.append((a, ""))
                i += 1
        return "\n".join("<span alpha='75%%'>%s</span>  %s" % (escape(n), escape(v)) for n, v in out)

    def keys(self):
        keys = [("h l  ← →", "previous, next preset"), ("H L  ⇧← ⇧→", "previous, next color style"),
                ("1 2 3", "rate this preset and style"), ("0", "hide it, and remove it next time"),
                ("space", "go on by itself" if self.paused else "pause"),
                ("c", "only the best style of each" if self.all_styles else "every color style too"),
                ("a", "next audio source (%s)" % audio.chosen(self.state)[2]),
                ("e", "edit it")] + ([("s", "save the changes"), ("r", "drop the changes")] if data.edited(self.name) else []) + [
                ("i", ("show its settings", "hide the name", "show the name")[self.info]),
                ("I", ("show FPS", "show resource use", "hide resource use")[self.resources]),
                ("?", "hide these keys"), ("q", "leave demo mode")]
        return "\n".join("<b>%s</b>\t%s" % (escape(k), escape(what)) for k, what in keys)

    # the gallery's list

    @guarded
    def tell_list(self, reload=False):  # returns None: a GLib timeout runs it once
        """The list's cursor on the preset shown, and its rows anew; nothing without a list"""
        path = self.state / "fzf.sock"
        if not path.exists():
            return
        try:
            if reload:
                fzf(path, "POST", "reload-sync(%s --rows)+refresh-preview" % shlex.quote(GALLERY))
                GLib.timeout_add(700, self.tell_list)  # the row may be new, or have moved
                return
            found = json.loads(fzf(path, "GET", "", "/?limit=100000"))
            for n, m in enumerate(found.get("matches", []), 1):
                if m.get("text", "").split("\t")[0] == self.name:
                    fzf(path, "POST", "pos(%d)" % n)
                    break
        except (OSError, ValueError):
            pass


def fzf(path, method, body, url="/"):
    """One request to fzf's --listen socket: the answer's body"""
    with socket.socket(socket.AF_UNIX) as s:
        s.settimeout(0.5)
        s.connect(str(path))
        raw = body.encode()
        # fzf refuses a Content-Length of 0
        length = "Content-Length: %d\r\n" % len(raw) if raw else ""
        s.sendall(("%s %s HTTP/1.1\r\nHost: localhost\r\n%sConnection: close\r\n\r\n"
                   % (method, url, length)).encode() + raw)
        got = b""
        while True:
            chunk = s.recv(65536)
            if not chunk:
                break
            got += chunk
            head, sep, rest = got.partition(b"\r\n\r\n")
            length = next((int(h.split(b":")[1]) for h in head.split(b"\r\n") if h.lower().startswith(b"content-length:")), None)
            if sep and length is not None and len(rest) >= length:
                break
    return got.partition(b"\r\n\r\n")[2].decode("utf-8", "replace")


def main(argv):
    focus = "--focus" in argv
    names = [a for a in argv if a != "--focus"]
    if len(names) > 1 or (names and names[0].startswith("-")):
        print(__doc__.strip(), file=sys.stderr)
        return 2
    if not Gtk.init_check([])[0]:
        data.fail("demo mode needs an X display")
    state, mine = os.environ.get("GALLERY_STATE"), False
    if not state:
        state = tempfile.mkdtemp(prefix="glava-demo.", dir=os.environ.get("XDG_RUNTIME_DIR"))
        os.environ["GALLERY_STATE"], mine = state, True
    try:
        Demo(names[0] if names else None, focus, Path(state)).run()
    finally:
        if mine:
            shutil.rmtree(state, ignore_errors=True)
    return 0


if __name__ == "__main__":
    sys.exit(data.run(main))

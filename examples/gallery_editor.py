#!/usr/bin/env python3
"""Edit a GLava preset with rofi menus: every setting of its module, its colors, and the window and audio settings.

  gallery_editor.py [PRESET [STYLE]]      edit the preset (a new one without a name)
  gallery_editor.py --save PRESET STYLE   ask for a name and save its edits: its own name overwrites it

A change shows at once where the preset runs, in demo mode or from the gallery's list (GALLERY_STATE); Escape goes back
a menu. Nothing is written until it is saved, and then to ~/.config/glava/gallery (see gallery_data.py): a shipped preset
is never changed, yours takes its place. The menus show what the highlighted setting does and takes, in a pane beside
the list where rofi has one (-preview-cmd), else in the setting's own menu. Prints the preset last edited.
"""
import functools
import os
import re
import shutil
import subprocess
import sys
import tempfile
import textwrap
from html import escape
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import gallery_data as data

GALLERY = str(Path(__file__).resolve().parent / "gallery.sh")
SWITCH = ("0", "1")
# the settings with a few values to choose from, checked against the shipped modules by tests/examples.bats
CHOICES = {
    "COLOR_MODE": ("HEIGHT", "SPECTRUM", "LEVEL", "CYCLE", "HUE", "DRIFT", "FLOW", "PULSE", "CHANNELS"),
    "CENTER": ("NONE", "ORB", "RIPPLES", "WAVE", "SCOPE", "MIST", "SPARKS", "MINIBARS"),
    "PARTICLE_SHAPE": ("DOT", "STREAK"), "RISE": ("OUTWARD", "INWARD"), "STYLE": ("NEEDLE", "LEDS"),
    "LAYOUT": ("AUTO", "SIDE", "STACK"), "CHANNEL": ("LEFT", "RIGHT", "MIX"),
}
SWATCHES = ("#ff3030", "#ff8030", "#ffd030", "#a0e040", "#40e060", "#20d0c0", "#30a0ff", "#4060ff", "#8050ff",
            "#e060d0", "#ff5090", "#ffffff", "#a0a0a0", "#404040")
# requests that are not a look: the module and window the gallery sets itself, and what only a module file may ask for
NOT_HERE = {"mod", "nativeonly", "settesteval", "settitle", "setfocused", "uniform", "transform", "image",
            "setprintframes", "setforcegeometry", "setforceraised", "setbufscale", "setversion", "setshaderversion",
            "setsource", "setfifoformat", "setfifochannels"}
HEX = re.compile(r"#([0-9a-fA-F]{6})([0-9a-fA-F]{2})?")
NUMBER = re.compile(r"-?(\d+\.?\d*|\.\d+)")


# rofi

@functools.lru_cache(None)
def rofi_help():
    try:
        return subprocess.run(["rofi", "-help"], capture_output=True, text=True).stdout
    except OSError:
        data.fail("the preset editor needs rofi")


THEME = """
window { width: 60em; }
mainbox { children: [ "inputbar", "message", "box-preview" ]; }
box-preview { orientation: horizontal; spacing: 1em; children: [ "listview", "preview-text" ]; }
listview { columns: 1; lines: 18; flow: vertical; }
preview-text { expand: false; width: 24em; padding: 0.5em; }
"""


class Row:
    def __init__(self, text, value=None, help_="", markup=False):
        self.text = text if markup else escape(text)
        self.value, self.help = value, help_


def menu(prompt, rows, message="", at=0, typed=False):
    """The row picked, or with typed the text typed that is no row; None when it was left. Returns (row or text, index)"""
    with tempfile.TemporaryDirectory(prefix="glava-editor.") as d:
        args = ["rofi", "-dmenu", "-i", "-markup-rows", "-p", prompt, "-format", "i s", "-selected-row", str(at)]
        if not typed:
            args.append("-no-custom")
        if message:
            args += ["-mesg", escape(message)]
        for i, row in enumerate(rows):
            Path(d, str(i)).write_text("\n".join(textwrap.fill(x, 38) for x in row.help.split("\n")) + "\n",
                                      encoding="utf-8")
        if "-preview-cmd" in rofi_help():
            args += ["-preview-cmd", "cat '%s'/{info}" % d, "-preview-delay", "60", "-theme-str", THEME]
        stdin = "".join("%s\0info\x1f%d\n" % (r.text, i) for i, r in enumerate(rows))
        out = subprocess.run(args, input=stdin, stdout=subprocess.PIPE, text=True)
    index, _, text = out.stdout.rstrip("\n").partition(" ")
    if out.returncode or not index:
        return None, at
    if int(index) >= 0:
        return rows[int(index)], int(index)
    return (text.strip() or None), at


def tell(message):
    menu("", [Row("ok")], message)


def swatch(colors):
    return "".join("<span background='#%s'>   </span>" % m.group(1) for m in map(HEX.fullmatch, colors) if m)


# what a setting takes

def plain(value):
    """A default without its --pipe bindings: `@fg:#cc3333, @fg2:(@fg:#cca0a0)` is `#cc3333, #cca0a0`"""
    value = re.sub(r"@\w+:", "", value)
    return re.sub(r"\((#[0-9a-fA-F]{6,8})\)", r"\1", value)


def kind(name, default):
    """choice, color, colors, whole, number (PX: in pixels) or text"""
    base = plain(default).strip()
    if name in CHOICES:
        return "choice"
    if name == "PALETTE":
        return "colors"
    if HEX.fullmatch(base) or re.match(r"vec4\(|palette_color\(", base) or name.endswith("COLOR"):
        return "color"
    if re.fullmatch(r"\d+", default):
        return "whole"
    if re.fullmatch(r"PX\(.*\)", base):
        return "pixels"
    if NUMBER.fullmatch(base):
        return "number"
    return "text"


TAKES = {
    "color": "a color: #rrggbb, #rrggbbaa, or GLSL: vec4(r, g, b, a) from 0 to 1, palette_color(0.0, 0.0, 0.0)",
    "colors": "one to eight colors, #rrggbb or #rrggbbaa, with commas between",
    "whole": "a whole number",
    "pixels": "a number of pixels; PX(n) grows with the window",
    "number": "a number, or a GLSL expression",
    "text": "a GLSL expression",
}


def takes(name, default):
    k = kind(name, default)
    return "one of " + ", ".join(CHOICES[name]) if k == "choice" else TAKES[k]


def suggestions(name, default, about):
    k, base = kind(name, default), plain(default).strip()
    if k == "choice":
        return list(CHOICES[name])
    if k == "color":
        return list(SWATCHES) + ["palette_color(0.0, 0.0, 0.0)"]
    if k == "whole":
        if re.search(r"percent", about):
            return ["0", "25", "50", "75", "100"]
        n = int(base)
        return list(SWITCH) if n in (0, 1) else [str(x) for x in sorted({n // 4, n // 2, n * 3 // 4, n, n * 3 // 2, n * 2})]
    if k in ("pixels", "number"):
        inner = base[3:-1] if k == "pixels" else base
        if not NUMBER.fullmatch(inner):
            return []
        n = float(inner)
        if n == 0:
            n, steps = (40, (0, .25, .5, 1, 2, 4)) if k == "pixels" else (1, (0, .25, .5, .75, 1))
        else:
            steps = (.25, .5, .75, 1, 1.5, 2, 3)
        wrap = "PX(%s)" if k == "pixels" else "%s"
        out = [wrap % ("%g" % (n * s)) for s in steps]
        return out
    return []


def as_typed(name, default, text):
    """What was typed, as a value: a bare number of pixels grows with the window, as the default does"""
    if kind(name, default) == "pixels" and NUMBER.fullmatch(text):
        return "PX(%s)" % text
    return text


def wrong(name, default, value):
    """Why the value cannot be right, None when it may be (glava has the last word)"""
    k = kind(name, default)
    if "\n" in value or not value:
        return "nothing given"
    if k == "choice" and value not in CHOICES[name]:
        return "%s takes one of %s" % (name, ", ".join(CHOICES[name]))
    if k == "whole" and not re.fullmatch(r"-?\d+", value):
        return "%s takes a whole number" % name
    if k == "colors" and len(stops(value)) > 8:
        return "at most eight colors"
    if value.startswith("#") and k == "color" and not HEX.fullmatch(value):
        return "a color is #rrggbb or #rrggbbaa"
    if value.count("(") != value.count(")"):
        return "the parentheses do not match"
    return None


def stops(palette):
    """The colors of a PALETTE: split at the commas outside parentheses"""
    out, depth = [""], 0
    for c in palette:
        depth += (c == "(") - (c == ")")
        if c == "," and not depth:
            out.append("")
        else:
            out[-1] += c
    return [x.strip() for x in out if x.strip()]


# what glava has

def glava(*args):
    try:
        return subprocess.run([os.environ.get("GLAVA") or "glava", *args], capture_output=True, text=True, timeout=10).stdout
    except (OSError, subprocess.TimeoutExpired) as e:
        data.fail("cannot ask glava: %s" % e)


@functools.lru_cache(None)
def settings(module):
    """The module's settings: (name, default, what it does)"""
    out = []
    for x in glava("--list=defines", "-m", module).splitlines():
        name, default, about = (x.split("\t") + ["", ""])[:3]
        out.append((name, re.sub(r"\s*/\*.*?\*/\s*$", "", default), about))
    return out


def shader_dir():
    """The installed shaders, None without any"""
    shaders = [os.environ.get("GLAVA_SHADERS"), data.HERE.parent / "shaders/glava", Path.home() / ".local/etc/xdg/glava",
               "/etc/xdg/glava"]
    return next((Path(s) for s in shaders if s and Path(s, "rc.glsl").is_file()), None)


@functools.lru_cache(None)
def requests():
    """The requests a preset may have: (name, arguments, choices, what it does, its value as installed)"""
    installed = {}
    d = shader_dir()
    for f in ("rc.glsl", "smooth_parameters.glsl") if d else ():
        for m in re.finditer(r"^#request (\w+) +(.+?) *$", (d / f).read_text(encoding="utf-8"), re.M):
            installed.setdefault(m.group(1), re.sub(r"\s*(/\*|//).*", "", m.group(2)))
    out = []
    for x in glava("--list=requests").splitlines():
        name, args, choices, about = (x.split("\t") + ["", "", ""])[:4]
        if name not in NOT_HERE:
            out.append((name, args, choices.split(), about, installed.get(name, "")))
    return out


class Editor:
    def __init__(self, name, style):
        self.g = data.Gallery()
        self.name, self.style = name, style

    def now(self):
        """What the preset has: its settings and its requests"""
        out = {"-D": {}, "-r": {}}
        args = self.g.args(self.name, self.style)
        for flag, value in zip(args, args[1:]):
            if flag in out:
                k, _, v = value.partition(data.SEPARATOR[flag])
                out[flag][k] = v
        return out

    @property
    def module(self):
        return self.g.preset(self.name).module

    def change(self, flag, key, value):
        """Set it (None: as installed), and show it"""
        self.change_all(flag, {key: value})

    def change_all(self, flag, values):
        """Set several, and show them together: the preview starts again once"""
        edits = data.read_edits(self.name)
        saved = {}
        args = self.g.styled(self.name, self.style)
        for f, v in zip(args, args[1:]):
            if f == flag:
                k, _, v = v.partition(data.SEPARATOR[flag])
                saved[k] = v
        for key, value in values.items():
            if value == saved.get(key):
                edits[flag].pop(key, None)  # as the preset has it already
            else:
                edits[flag][key] = value
        data.write_edits(self.name, edits)
        self.shown()

    def shown(self):
        # the demo sees the change by itself; the list's windows are told
        if os.environ.get("GALLERY_STATE"):
            subprocess.run([GALLERY, "--refresh", self.name], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL)

    # the menus

    def main(self):
        at = 0
        while True:
            now, edits = self.now(), data.read_edits(self.name)
            dirty = data.edited(self.name)
            rows = []
            if dirty:
                rows += [Row("Save", self.save, "Save the preset: over its own name, or under a new one."),
                         Row("Reset", self.reset, "Drop every change since it was last saved.")]
            colors = stops(plain(now["-D"].get("PALETTE") or dict((n, d) for n, d, _ in settings(self.module)).get("PALETTE", "")))
            if colors:
                rows.append(Row("Colors  " + swatch(colors), self.colors,
                                "The palette: its colors one by one, those of a color style, or saved as a style.", True))
            rows += [Row("Window, audio and smoothing", self.requests, "The requests of rc.glsl: size, transparency, channels, smoothing, gravity..."),
                     Row("New preset", self.new, "Start a preset of your own from a module as installed.")]
            fixed = len(rows)
            for name, default, about in settings(self.module):
                mine = now["-D"].get(name)
                value = escape(mine if mine is not None else plain(default))
                text = "%s  <span alpha='%s'>%s</span>" % (name, "100%" if mine is not None else "55%", value)
                if mine is not None:
                    text = "<b>%s</b>" % text
                if name in edits["-D"]:
                    text += "  *"
                rows.append(Row(text, (name, default, about), self.about(name, default, about, mine), True))
            row, at = menu(self.name, rows, "%s, %s%s" % (self.module, self.g.style_title(self.style),
                                                          ", edited" if dirty else ""), at)
            if row is None:
                return
            if callable(row.value):
                row.value()
                at = min(at, fixed - 1)
            else:
                # a first change adds the Save and Reset rows above
                self.value(*row.value)
                at += 2 * (data.edited(self.name) - dirty)

    @staticmethod
    def about(name, default, about, mine=None):
        out = "%s\n\n%s\n\nTakes %s.\n\nAs installed: %s" % (name, about or "(not described)", takes(name, default), plain(default))
        return out + ("\nIn this preset: %s" % mine if mine is not None else "")

    def value(self, name, default, about):
        """Pick values for a setting until it is left"""
        if kind(name, default) == "colors":
            self.colors()
            return
        at, problem = None, ""
        while True:
            mine = self.now()["-D"].get(name)
            rows, values = [], []
            for v in dict.fromkeys(([mine] if mine is not None else []) + suggestions(name, default, about)):
                mark = " (now)" if v == mine else ""
                rows.append(Row("%s%s%s" % (swatch([v]) + " " if HEX.fullmatch(v) else "", escape(v), mark), v,
                                self.about(name, default, about, mine), True))
                values.append(v)
            rows.append(Row("as installed: " + plain(default), "", self.about(name, default, about, mine)))
            if at is None:
                at = values.index(mine) if mine in values else len(rows) - 1
            row, at = menu(name, rows, problem or "%s\nTakes %s; or type one." % (about, takes(name, default)), at, True)
            if row is None:
                return
            value = row.value if isinstance(row, Row) else as_typed(name, default, row)
            problem = wrong(name, default, value) if value else ""
            if not problem:
                self.change("-D", name, value or None)
                if value and value not in values:
                    at = 0  # its row is the first now

    def palette(self):
        now = self.now()["-D"].get("PALETTE")
        default = {n: d for n, d, _ in settings(self.module)}.get("PALETTE", "")
        return stops(plain(now if now is not None else default))

    def colors(self):
        at = 0
        while True:
            have = self.palette()
            rows = [Row("%s %s" % (swatch([c]), escape(c)), ("edit", i), "Change this color, move it or take it out.", True)
                    for i, c in enumerate(have)]
            if len(have) < 8:
                rows.append(Row("Add a color", ("add", None), "Another color after the last: at most eight."))
            rows.append(Row("Save these colors as a style", ("save", None), "A color style of your own, for every preset."))
            rows.append(Row("As installed", ("reset", None), "The module's own colors."))
            first = len(rows)
            for s in sorted(self.g.styles):
                d = self.g.styles[s].defines
                rows.append(Row("%s  %s" % (swatch(stops(d.get("PALETTE", ""))), escape(self.g.styles[s].title)), ("style", s),
                                "The colors of the style %s.\n\n%s" % (s, "\n".join("%s  %s" % kv for kv in d.items())), True))
            row, at = menu("colors", rows, "How they are used: COLOR_MODE, in the preset's menu", at)
            if row is None:
                return
            what, which = row.value
            if what in ("edit", "add"):
                self.color(have, which)
            elif what == "save":
                self.save_style()
            elif what == "reset":
                self.change("-D", "PALETTE", None)
            else:
                self.change_all("-D", self.g.styles[which].defines)
            at = min(at, first + len(self.g.styles) - 1)

    def color(self, have, i):
        old = have[i] if i is not None else None
        rows = [Row("%s %s" % (swatch([c]), c), c, TAKES["color"], True) for c in SWATCHES]
        if old is not None:
            if len(have) > 1:
                rows.insert(0, Row("Take it out", ("out",)))
            if i > 0:
                rows.insert(0, Row("Move it up", ("up",)))
        problem = ""
        while True:
            row, _ = menu(old or "new color", rows, problem or "Pick a color, or type one: #rrggbb", 0, True)
            if row is None:
                return
            value = row.value if isinstance(row, Row) else row
            new = list(have)
            if value == ("out",):
                del new[i]
            elif value == ("up",):
                new[i - 1:i + 1] = [new[i], new[i - 1]]
            else:
                problem = wrong("COLOR", "#000000", value)
                if not problem and len(stops(value)) != 1:
                    problem = "one color at a time"
                if problem:
                    continue
                if i is None:
                    new.append(value)
                else:
                    new[i] = value
            self.change("-D", "PALETTE", ", ".join(new))
            return

    def save_style(self):
        rows = [Row(s, s, "Replace your style %s." % s) for s in sorted(self.g.styles)
                if self.g.styles[s].path.parent == data.config_dir() / "styles"]
        row, _ = menu("style's name", rows, "Type a name for the style", 0, True)
        if row is None:
            return
        name = row.value if isinstance(row, Row) else row
        if not data.NAME.fullmatch(name) or name == data.OWN:
            tell("A name is letters, digits and . _ + -")
            return
        now = self.now()["-D"]
        d = {k: now[k] for k in data.COLORS if k in now}
        defaults = {n: plain(v) for n, v, _ in settings(self.module)}
        for k in ("COLOR_MODE", "PALETTE"):
            d.setdefault(k, defaults.get(k, ""))
        moving = d["COLOR_MODE"] in ("CYCLE", "HUE", "DRIFT", "FLOW", "PULSE")
        data.write_file(data.config_dir() / "styles" / (name + ".style"),
                        "# title: %s\n# kind: %s\n" % (name, "dynamic" if moving else "static")
                        + "".join("-D %s=%s\n" % kv for kv in d.items()))
        self.g = data.Gallery()

    def requests(self):
        at = 0
        while True:
            now, rows = self.now()["-r"], []
            for name, args, choices, about, installed in requests():
                mine = now.get(name)
                text = "%s  <span alpha='%s'>%s</span>" % (name, "100%" if mine is not None else "55%",
                                                           escape(mine if mine is not None else installed))
                rows.append(Row("<b>%s</b>" % text if mine is not None else text, (name, args, choices, about, installed),
                                self.about_request(name, args, choices, about, installed), True))
            row, at = menu("settings", rows, "", at)
            if row is None:
                return
            self.request(*row.value)

    @staticmethod
    def about_request(name, args, choices, about, installed):
        return "%s %s\n\n%s\n\n%sAs installed: %s" % (name, args, about[:1].upper() + about[1:] + ".",
                                                     "For example " + ", ".join(choices) + ".\n\n" if choices else "",
                                                     installed or "not set")

    def request(self, name, args, choices, about, installed):
        at = 0
        while True:
            mine = self.now()["-r"].get(name)
            help_ = self.about_request(name, args, choices, about, installed)
            rows = [Row(v + (" (now)" if v == mine else ""), v, help_)
                    for v in dict.fromkeys(([mine] if mine is not None else []) + choices)]
            rows.append(Row("as installed: " + (installed or "not set"), "", help_))
            row, at = menu(name, rows, "%s\nTakes %s; or type it." % (about, args), at, True)
            if row is None:
                return
            value = row.value if isinstance(row, Row) else row
            self.change("-r", name, value or None)

    def new(self):
        rows = [Row(m, m, "The module %s, as installed." % m)
                for m in sorted({x.split("\t")[0] for x in glava("--list=modules").splitlines()} - {"test"})]
        row, _ = menu("module", rows, "The module of the new preset")
        if row is None:
            return
        name, _ = menu("name", [], "Type a name for the preset", 0, True)
        if name is None:
            return
        if not data.NAME.fullmatch(name) or name in self.g.presets:
            tell("%s is taken" % name if name in self.g.presets else "A name is letters, digits and . _ + -")
            return
        data.write_file(data.config_dir() / "presets" / (name + ".preset"),
                        "# title: %s\n# shows: your own\n-m %s\n" % (name, row.value))
        self.g = data.Gallery()
        self.name, self.style = name, data.OWN
        print(name, flush=True)  # the demo goes to it

    def reset(self):
        data.write_edits(self.name, {"-D": {}, "-r": {}})
        self.shown()

    def save(self):
        rows = [Row(self.name, self.name, "Overwrite %s." % self.name)]
        row, _ = menu("save as", rows, "Enter saves over it, or type a new name", 0, True)
        if row is None:
            return False
        name = row.value if isinstance(row, Row) else row
        if not data.NAME.fullmatch(name):
            tell("A name is letters, digits and . _ + -")
            return False
        if name != self.name and name in self.g.presets:
            sure, _ = menu("overwrite?", [Row("Keep it"), Row("Overwrite " + name, True)], "There is a preset %s" % name)
            if sure is None or not sure.value:
                return False
        own = data.bakes(self.name, self.style)
        data.save(self.g, self.name, name, self.style)
        old, self.name = self.name, name
        self.g = data.Gallery()
        if own or name != old:
            self.style = data.OWN
        print(name, flush=True)
        self.shown()
        return True


def main(argv):
    if argv[:1] == ["--save"] and len(argv) == 3:
        return 0 if Editor(*argv[1:]).save() else 1
    if len(argv) > 2 or argv[:1] and argv[0].startswith("-"):
        print(__doc__.strip(), file=sys.stderr)
        return 2
    mine = None
    if not os.environ.get("GALLERY_STATE"):
        mine = os.environ["GALLERY_STATE"] = tempfile.mkdtemp(prefix="glava-editor.")
    rofi_help()
    try:
        g = data.Gallery()
        if argv:
            name = argv[0]
            g.preset(name)
        else:
            name = "bars" if "bars" in g.presets else sorted(g.presets)[0]
        e = Editor(name, argv[1] if len(argv) > 1 else g.current_style(name))
        if not argv:
            e.new()
            if e.name == name:
                return 1
        e.main()
        print(e.name)
        if mine and data.edited(e.name):
            e.save()  # nothing else holds the edits
    finally:
        if mine:
            shutil.rmtree(mine, ignore_errors=True)
    return 0


if __name__ == "__main__":
    sys.exit(data.run(main))

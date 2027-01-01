#!/usr/bin/env python3
"""GLava's presets, color styles and ratings: the data behind examples/gallery.sh.

  gallery_data.py rows                    the gallery's list: name, TAB, the line to show (see --hidden)
  gallery_data.py args NAME [STYLE]       glava's arguments for the preset in the style, each ended by a NUL
  gallery_data.py styles NAME             the styles the preset can take: name, title, kind, rating
  gallery_data.py style NAME [+1|-1|STYLE]  the preset's current style; or move it along, or set it
  gallery_data.py rate NAME STYLE N       rate the pair 1 to 3, 0 (hide it; remove it when presets are next built), or
                                          - (no rating)
  gallery_data.py save NAME AS STYLE      the preset as edited, saved in your own presets under the name AS
  gallery_data.py reset NAME              drop its edits
  gallery_data.py report                  what the ratings say: the modules, styles and settings liked best, and the
                                          unrated pairs they predict
  gallery_data.py check                   the preset and style files that cannot be read (status 1 when there are any)
  gallery_data.py prune [--yes]           the presets in the presets directory rated 0 (with --yes, delete them)

A style (styles/NAME.style) is `# title:` and `# kind:` (static or dynamic) lines and `-D NAME=VALUE` lines that take
the place of the preset's own. `own` is the preset's own colors. A preset with a `# styles:` line takes only the
styles it names (`none`: its own colors alone), and so does one of a module of its own without the line.

Your own presets, styles and ratings are in ~/.config/glava/gallery (GLAVA_GALLERY_CONFIG): presets/NAME.preset,
styles/NAME.style and ratings.tsv (preset, style, rating, date). A preset or style there takes the place of a shipped
one with its name. The current styles, and edits not saved yet (edit.NAME), are in GALLERY_STATE, for as long as the
gallery runs.
"""
import datetime
import json
import os
import re
import shutil
import sys
import tempfile
from pathlib import Path

OWN = "own"
HERE = Path(__file__).resolve().parent


class Failure(Exception):
    """What ends a command with a message; demo mode goes on past one"""


def fail(msg):
    raise Failure(msg)


def run(main):
    """main(arguments) as the program: a Failure is its message and status 1"""
    try:
        return main(sys.argv[1:])
    except Failure as e:
        print("gallery: %s" % e, file=sys.stderr)
        return 1


warned = set()


def warn(msg):
    """Once each: demo mode reads the files again and again"""
    if msg not in warned:
        warned.add(msg)
        print("gallery: " + msg, file=sys.stderr)


def config_dir():
    d = os.environ.get("GLAVA_GALLERY_CONFIG")
    if d:
        return Path(d)
    return Path(os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config") / "glava" / "gallery"


def data_dir(kind, override):
    """The shipped presets or styles directory, None without one"""
    data = os.environ.get("XDG_DATA_HOME") or Path.home() / ".local/share"
    for d in (os.environ.get(override), HERE.parent / kind, Path(data) / "glava" / kind,
              "/usr/local/share/glava/" + kind, "/usr/share/glava/" + kind):
        if d and Path(d).is_dir():
            return Path(d).resolve()
    return None


def presets_dir():
    return data_dir("presets", "GLAVA_GALLERY_DIR") or fail("no presets directory (set GLAVA_GALLERY_DIR)")


def styles_dir():
    return data_dir("styles", "GLAVA_GALLERY_STYLES")


def module_of(args):
    found = "bars"
    for flag, value in zip(args, args[1:]):
        if flag == "-m":
            found = value
    return found


class File:
    """A preset or a style: its `# key:` headers and glava's arguments"""

    def __init__(self, path, name):
        self.path, self.name = path, name
        self.headers, self.args, self.pipe = {}, [], []
        for line in path.read_text(encoding="utf-8").splitlines():
            if line.startswith("#"):
                key, sep, value = line[1:].strip().partition(":")
                if sep:
                    self.headers.setdefault(key, value.strip())
                    if key == "pipe":
                        self.pipe.append(value.strip())
            elif line:
                # a short option splits from its value, a long one stays whole
                if line[0] == "-" and line[1:2] not in ("-", "") and line[2:3] == " ":
                    self.args += [line[:2], line[3:].lstrip(" ")]
                else:
                    self.args.append(line)

    @property
    def title(self):
        return self.headers.get("title", self.name)

    @property
    def kind(self):
        return self.headers.get("kind", "static")

    @property
    def module(self):
        return module_of(self.args)

    @property
    def defines(self):
        return {v.partition("=")[0]: v.partition("=")[2] for f, v in zip(self.args, self.args[1:]) if f == "-D"}

    def with_style(self, style):
        """The arguments with the style's defines in place of the same ones here"""
        if style is None:
            return self.args
        out, theirs, i = [], style.defines, 0
        while i < len(self.args):
            if self.args[i] == "-D" and i + 1 < len(self.args):
                if self.args[i + 1].partition("=")[0] not in theirs:
                    out += self.args[i:i + 2]
                i += 2
            else:
                out.append(self.args[i])
                i += 1
        return out + style.args


class Gallery:
    def __init__(self):
        self.presets, self.styles, self.broken = {}, {}, []
        for d in (presets_dir(), config_dir() / "presets"):
            for f in sorted(d.glob("*.preset")):
                self.load(self.presets, f, f.name[:-len(".preset")])
            for f in sorted(d.glob("*/preset")):
                self.load(self.presets, f, f.parent.name)
        for d in (styles_dir(), config_dir() / "styles"):
            for f in sorted(d.glob("*.style")) if d else ():
                self.load(self.styles, f, f.name[:-len(".style")])
        self.styles.pop(OWN, None)
        self.ratings = read_ratings()[0]

    def load(self, into, path, name):
        """One file nobody can read (a dangling link, not UTF-8) does not take the others with it"""
        try:
            into[name] = File(path, name)
        except (OSError, UnicodeDecodeError) as e:
            why = "not UTF-8 text" if isinstance(e, UnicodeDecodeError) else e.strerror
            self.broken.append((path, why))
            warn("skipping %s: %s" % (path, why))

    def preset(self, name):
        return self.presets.get(name) or fail("no preset " + name)

    def rating(self, name, style):
        return self.ratings.get((name, style), (None, ""))[0]

    def hidden(self, name):
        """Rated 0 in its own colors: the whole preset"""
        return self.rating(name, OWN) == 0

    def styles_of(self, name):
        """The styles the preset takes, its own first, then the static ones and the dynamic; those rated 0 only while the
        gallery shows the hidden presets too"""
        preset = self.preset(name)
        allowed = preset.headers.get("styles", "none" if preset.path.name == "preset" else "all")
        names = sorted(self.styles, key=lambda s: (self.styles[s].kind == "dynamic", s))
        if allowed == "none":
            names = []
        elif allowed != "all":
            names = [s for s in names if s in allowed.split()]
        return [OWN] + [s for s in names if self.rating(name, s) != 0 or hidden_shown()]

    def best_style(self, name):
        """The style rated highest, the first of equals"""
        return max(self.styles_of(name), key=lambda s: self.rating(name, s) or 0)

    def current_style(self, name):
        state = style_state(name)
        if state and state.is_file():
            style = state.read_text().strip()
            if style in self.styles_of(name):
                return style
        return self.best_style(name)

    def args(self, name, style=OWN):
        """glava's arguments for the preset in the style, with its edits"""
        return with_edits(self.styled(name, style), read_edits(name))

    def styled(self, name, style):
        if style != OWN and style not in self.styles_of(name):
            fail("%s has no style %s" % (name, style))
        return self.preset(name).with_style(None if style == OWN else self.styles[style])

    def style_title(self, style):
        return "its own colors" if style == OWN else self.styles[style].title


def hidden_shown():
    d = os.environ.get("GALLERY_STATE")
    return bool(d) and (Path(d) / "hidden").exists()


def edits_file(name):
    d = os.environ.get("GALLERY_STATE")
    return Path(d) / ("edit." + name) if d else None


def read_edits(name):
    """The changes to the preset not saved: {"-D": {NAME: value}, "-r": {request: its arguments}}, None for one taken out"""
    f = edits_file(name)
    try:
        e = json.loads(f.read_text(encoding="utf-8")) if f else {}
    except (OSError, ValueError):
        e = {}
    return {"-D": e.get("-D", {}), "-r": e.get("-r", {})}


def write_edits(name, edits):
    f = edits_file(name) or fail("no GALLERY_STATE")
    if edits["-D"] or edits["-r"]:
        write_file(f, json.dumps(edits, indent=1) + "\n")
    else:
        f.unlink(missing_ok=True)


def edited(name):
    e = read_edits(name)
    return bool(e["-D"] or e["-r"])


SEPARATOR = {"-D": "=", "-r": " "}


def with_edits(args, edits):
    out, i = [], 0
    while i < len(args):
        if args[i] in SEPARATOR and i + 1 < len(args):
            if args[i + 1].partition(SEPARATOR[args[i]])[0] not in edits[args[i]]:
                out += args[i:i + 2]
            i += 2
        else:
            out.append(args[i])
            i += 1
    for flag, sep in SEPARATOR.items():
        for k, v in edits[flag].items():
            if v is not None:
                out += [flag, k + sep + v if v else k]
    return out


def defines(args, flag="-D"):
    """What the arguments set with the flag: {name: value}, the last of each"""
    sep = SEPARATOR[flag]
    return {v.partition(sep)[0]: v.partition(sep)[2] for f, v in zip(args, args[1:]) if f == flag}


def live_changes(old, new, defaults, installed=None):
    """The lines for --pipe that turn a glava running with the old arguments into one with the new ([]: none needed), None
    when it takes a new one: something taken out whose value as installed is not known"""
    old_d, new_d, old_r, new_r = defines(old), defines(new), defines(old, "-r"), defines(new, "-r")
    new_r.update({k: (installed or {}).get(k) for k in set(old_r) - set(new_r)})
    lines = []
    for what, was, to, known in (("request", old_r, new_r, {}), ("define", old_d, new_d, defaults)):
        for k in {**was, **to}:
            value = to.get(k, known.get(k))
            if was.get(k) == to.get(k):
                continue
            if value is None:
                return None
            lines.append("#%s %s %s" % (what, k, value))
    return lines


# the settings that are a preset's colors, which a style may have
COLORS = ("COLOR_MODE", "PALETTE", "PALETTE_PERIOD", "DRIFT_STOPS", "BEAT_FLASH", "BLOOM_COLOR")
NAME = re.compile(r"[A-Za-z0-9][A-Za-z0-9_.+-]*")


def check_name(name):
    if not NAME.fullmatch(name):
        fail("a name is letters, digits and . _ + -, not %s" % name)


def arg_lines(args):
    out, i = [], 0
    while i < len(args):
        if len(args[i]) == 2 and i + 1 < len(args):
            out.append(args[i] + " " + args[i + 1])
            i += 2
        else:
            out.append(args[i])
            i += 1
    return out


def bakes(name, style):
    """Whether saving the preset in the style writes the style's colors into it: they are its own from then on"""
    return style != OWN and any(k in COLORS for k in read_edits(name)["-D"])


def save(g, name, as_name, style):
    """The preset as edited, in the user's presets; the colors of the style it is in too, when those were edited.
    Returns its file"""
    check_name(as_name)
    preset, edits = g.preset(name), read_edits(name)
    bake = bakes(name, style)
    args = with_edits(g.styled(name, style if bake else OWN), edits)
    head = [x for x in preset.path.read_text(encoding="utf-8").splitlines() if x.startswith("#")]
    if as_name != name:
        head = [x for x in head if not re.match(r"# *(title|shows):", x)]
        head = ["# title: " + as_name, "# shows: your own, from " + name] + head
    mine = config_dir() / "presets"
    if preset.path.name == "preset":  # its module goes with it
        to = mine / as_name / "preset"
        if preset.path.parent.resolve() != to.parent.resolve():
            shutil.copytree(preset.path.parent, to.parent, dirs_exist_ok=True)
    else:
        to = mine / (as_name + ".preset")
    write_file(to, "\n".join(head + arg_lines(args)) + "\n")
    # one of the other kind with this name would hide it, or be hidden by it
    other = mine / (as_name + ".preset") if to.name == "preset" else mine / as_name / "preset"
    if os.path.lexists(other):
        os.replace(other, other.with_name(other.name + ".bak"))
    edits_file(name) and edits_file(name).unlink(missing_ok=True)
    if bake and style_state(as_name):
        write_file(style_state(as_name), OWN + "\n")  # the style would cover the colors just saved
    return to


def style_state(name):
    d = os.environ.get("GALLERY_STATE")
    return Path(d) / ("style." + name) if d else None


def write_file(path, text):
    """In one step, so a reader (or a crash) never meets half a file"""
    path = path.resolve()  # a link (a dotfiles tree) stays a link
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=path.parent, prefix="." + path.name)
    with os.fdopen(fd, "w", encoding="utf-8", errors="surrogateescape") as f:
        f.write(text)
    os.chmod(tmp, 0o644)
    os.replace(tmp, path)


def ratings_file():
    return config_dir() / "ratings.tsv"


def read_ratings():
    """{(preset, style): (rating, date)}, and the lines that are not ratings (comments), which a new rating keeps"""
    out, other = {}, []
    try:
        lines = ratings_file().read_text(encoding="utf-8", errors="surrogateescape").splitlines()
    except FileNotFoundError:
        return out, other
    except OSError as e:
        fail("cannot read %s: %s" % (ratings_file(), e.strerror))
    for line in lines:
        f = line.split("\t")
        if len(f) >= 3 and f[2] in ("0", "1", "2", "3") and not line.startswith("#"):
            out[f[0], f[1]] = (int(f[2]), f[3] if len(f) > 3 else "")
        elif line:
            other.append(line)
    return out, other


def rate(g, name, style, value):
    if value not in ("0", "1", "2", "3", "-"):
        fail("a rating is 0 to 3, or - for none")
    g.preset(name)
    if style != OWN and style not in g.styles:
        fail("no style " + style)
    if value == "-":
        g.ratings.pop((name, style), None)
    else:
        g.ratings[name, style] = (int(value), datetime.date.today().isoformat())
    write_file(ratings_file(), "".join([x + "\n" for x in read_ratings()[1]] + [
        "%s\t%s\t%d\t%s\n" % (p, s, r, d) for (p, s), (r, d) in sorted(g.ratings.items())]))


def stars(rating):
    return "   " if rating is None else "x  " if rating == 0 else "★" * rating + "☆" * (3 - rating)


def running():
    """The presets with a window of the gallery's open"""
    d, out = os.environ.get("GALLERY_STATE"), set()
    for w in Path(d).glob("w*") if d else ():
        try:
            pid = (w / "pid").read_text().strip()
            if Path("/proc/%s/stat" % pid).read_text().rpartition(")")[2].split()[0] != "Z":
                out.add((w / "name").read_text().strip())
        except OSError:
            pass  # opening or closing
    return out


# a preset's name in the list has its module's color, one of the 256
MODULE_COLORS = {"bars": 75, "circle": 141, "graph": 114, "halo": 176, "radial": 214, "wave": 80, "waterfall": 117, "vu": 180}


def rows(g, hidden):
    names = [n for n in sorted(g.presets) if hidden or not g.hidden(n)]
    chosen = {n: g.current_style(n) for n in names}
    titles = {n: "" if s == OWN else g.style_title(s) for n, s in chosen.items()}
    wide, modules, looks = (max([len(x) for x in xs] + [0]) for xs in (
        names, [g.preset(n).module for n in names], titles.values()))
    on = running()
    # colors only for the list, which asks for them
    color = bool(os.environ.get("GALLERY_COLOR")) and not os.environ.get("NO_COLOR")

    def paint(code, s):
        return "\033[%sm%s\033[0m" % (code, s) if color and s.strip() else s
    for n in names:
        module, cells = g.preset(n).module, []
        cells.append(paint("38;5;114", "●" if n in on else " ") + " " + paint(
            "%s38;5;%d" % ("1;" if n in on else "", MODULE_COLORS.get(module, 110)), n.ljust(wide)))
        cells.append(paint("38;5;244", module.ljust(modules)))
        cells.append(paint("38;5;221", stars(0 if g.hidden(n) else g.rating(n, chosen[n]))))
        if looks:  # a column only while a preset has another style than its own
            cells.append(paint("38;5;176", titles[n].ljust(looks)))
        print("%s\t%s" % (n, "  ".join(cells + [g.preset(n).title + (paint("38;5;80", "  edited") if edited(n) else "")])))


def set_style(g, name, to):
    have = g.styles_of(name)
    current = g.current_style(name)
    if to in ("+1", "-1"):
        to = have[(have.index(current) + int(to)) % len(have)]
    elif to not in have:
        fail("%s has no style %s" % (name, to))
    state = style_state(name) or fail("no GALLERY_STATE")
    write_file(state, to + "\n")
    return to


def report(g):
    rated = [(p, s, r) for (p, s), (r, _) in g.ratings.items() if p in g.presets and (s == OWN or s in g.styles)]
    if not rated:
        print("No ratings yet: rate presets in the gallery with alt-1, alt-2, alt-3 (alt-0 hides one).")
        return
    overall = sum(r for _, _, r in rated) / len(rated)

    def mean(values):
        # pulled toward the overall mean by two ratings' weight, so one rating does not decide
        return (sum(values) + 2 * overall) / (len(values) + 2)

    groups = {"module": {}, "style": {}, "setting": {}}
    for p, s, r in rated:
        groups["module"].setdefault(g.presets[p].module, []).append(r)
        groups["style"].setdefault(s, []).append(r)
        mine = g.presets[p].defines if s == OWN else {k: v for k, v in g.presets[p].defines.items()
                                                    if k not in g.styles[s].defines}
        for k, v in mine.items():
            if k != "PALETTE":
                groups["setting"].setdefault("%s=%s" % (k, v), []).append(r)
    print("%d ratings, %.1f on average" % (len(rated), overall))
    score = {}
    for kind, heading in (("module", "Modules"), ("style", "Color styles"), ("setting", "Settings (rated twice or more)")):
        score[kind] = {k: mean(v) for k, v in groups[kind].items()}
        if not any(kind != "setting" or len(v) > 1 for v in groups[kind].values()):
            continue
        print("\n%s, best first:" % heading)
        for k in sorted(score[kind], key=lambda k: (-score[kind][k], k)):
            v = groups[kind][k]
            if kind != "setting" or len(v) > 1:
                print("  %.1f  %s (%d rated)" % (score[kind][k], k, len(v)))
    guesses = []
    for p in g.presets:
        if g.hidden(p):
            continue
        for s in g.styles_of(p):
            if (p, s) in g.ratings:
                continue
            parts = [score["module"].get(g.presets[p].module, overall), score["style"].get(s, overall)]
            parts += [score["setting"].get("%s=%s" % kv, overall) for kv in g.presets[p].defines.items()]
            guesses.append((-sum(parts) / len(parts), p, s))
    print("\nUnrated, and likely to be liked:")
    seen = {}
    for score_, p, s in sorted(guesses):
        seen[p] = seen.get(p, 0) + 1
        seen[s] = seen.get(s, 0) + 1
        if seen[p] > 2 or seen[s] > 3:  # a spread of presets and styles, not one of either
            continue
        shown = seen["", ""] = seen.get(("", ""), 0) + 1
        if shown > 15:
            break
        print("  %.1f  %s, %s" % (-score_, p, g.style_title(s)))
    top = sorted((-r, p, s) for p, s, r in rated if r == 3)
    if top:
        print("\nRated 3:")
        for _, p, s in top:
            print("  %s, %s" % (p, g.style_title(s)))
    gone = sorted((p, s) for p, s, r in rated if r == 0)
    if gone:
        print("\nRated 0:")
        for p, s in gone:
            print("  %s, %s" % (p, g.style_title(s)))


def prune(g, yes):
    shipped = presets_dir()
    for n in sorted(g.presets):
        f = g.presets[n].path
        if not g.hidden(n) or shipped not in f.resolve().parents:
            continue
        if f.name == "preset":
            # a directory may hold files nobody listed here: say so and leave it
            print("%s: rated 0, delete the directory yourself" % f.parent)
        elif yes:
            f.unlink()
            print("%s: deleted" % f)
        else:
            print("%s: rated 0" % f)


def main(argv):
    if not argv or argv[0] in ("-h", "--help"):
        print(__doc__.strip(), file=sys.stdout if argv else sys.stderr)
        return 0 if argv else 2
    g, cmd, rest = Gallery(), argv[0], argv[1:]
    if cmd == "rows":
        rows(g, "--hidden" in rest)
    elif cmd == "file" and len(rest) == 1:
        print(g.preset(rest[0]).path)
    elif cmd == "args" and len(rest) in (1, 2):
        sys.stdout.write("".join(a + "\0" for a in g.args(*rest)))
    elif cmd == "styles" and len(rest) == 1:
        for s in g.styles_of(rest[0]):
            r = g.rating(rest[0], s)
            print("%s\t%s\t%s\t%s" % (s, g.style_title(s), "" if s == OWN else g.styles[s].kind, "" if r is None else r))
    elif cmd == "style" and len(rest) == 1:
        print(g.current_style(rest[0]))
    elif cmd == "style" and len(rest) == 2:
        print(set_style(g, *rest))
    elif cmd == "rate" and len(rest) == 3:
        rate(g, *rest)
    elif cmd == "save" and len(rest) == 3:
        print(save(g, *rest))
    elif cmd == "reset" and len(rest) == 1:
        g.preset(rest[0])
        write_edits(rest[0], {"-D": {}, "-r": {}})
    elif cmd == "report":
        report(g)
    elif cmd == "check":
        return 1 if g.broken else 0  # loading them said which, and why
    elif cmd == "prune":
        prune(g, "--yes" in rest)
    else:
        print(__doc__.strip(), file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    try:
        sys.exit(run(main))
    except BrokenPipeError:
        # fzf closed the list early
        os.dup2(os.open(os.devnull, os.O_WRONLY), 1)

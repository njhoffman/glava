#!/usr/bin/env python3
"""The name of each preset over its window: gallery.sh starts it once for all the windows its list opens.

  gallery_label.py        until GALLERY_STATE is gone

A window is GALLERY_STATE/w*/: `label` is what to write over it, `status` what its glava said on --status-fd (the
window's id). With GALLERY_STATE/nolabels there are none. It needs python3-gi (GTK 3) and X11; without them the gallery
goes on without names.
"""
import json
import os
import signal
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import gallery_data as data
from gallery_demo import GLib, Gtk, Overlay, Xlib, escape, guarded


def window_of(status):
    """The window's id, from glava's `ready` event"""
    for line in status.splitlines():
        try:
            e = json.loads(line)
        except ValueError:
            continue
        if e.get("event") == "ready":
            return int(e["window"], 16)
    return None


class Labels:
    def __init__(self, state):
        self.state, self.xlib, self.shown = state, Xlib(), {}

    @guarded
    def tick(self):
        if not self.state.is_dir():
            Gtk.main_quit()
            return False
        slots = {} if (self.state / "nolabels").exists() else {w.name: w for w in self.state.glob("w*")}
        for name in set(self.shown) - set(slots):
            self.shown.pop(name).destroy()
        for name, w in slots.items():
            try:
                text, window = (w / "label").read_text(), window_of((w / "status").read_text())
            except OSError:
                continue  # just opened, or just closed
            if window is None:
                continue
            o = self.shown.get(name) or self.shown.setdefault(name, Overlay(self.xlib))
            title, _, style = text.strip().partition("\n")
            o.show_text("top-right", "<b>%s</b>" % escape(title)
                        + ("\n<span alpha='80%%'>%s</span>" % escape(style) if style else ""))
            o.follow(window)
        return True


def main(argv):
    if argv:
        print(__doc__.strip(), file=sys.stdout if argv[0] in ("-h", "--help") else sys.stderr)
        return 0 if argv[0] in ("-h", "--help") else 2
    state = Path(os.environ.get("GALLERY_STATE") or data.fail("no GALLERY_STATE"))
    signal.signal(signal.SIGINT, signal.SIG_DFL)
    signal.signal(signal.SIGTERM, signal.SIG_DFL)
    labels = Labels(state)
    GLib.timeout_add(100, labels.tick)
    Gtk.main()
    return 0


if __name__ == "__main__":
    sys.exit(data.run(main))

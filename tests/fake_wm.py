"""Pose as an EWMH window manager named argv[1] on $DISPLAY until stdin closes.

With argv[2], a window id, _NET_SUPPORTING_WM_CHECK names that window instead: one that does
not exist imitates a WM that crashed and left its property behind.

Sets _NET_SUPPORTING_WM_CHECK on the root window (pointing at the root window
itself) and _NET_WM_NAME there, which is what glava reads to pick env_<WM>.glsl.
The connection stays open, since Xvfb resets the root window's properties when
its last client leaves. Prints "ready" once the properties are set.
"""
import ctypes
import sys

x = ctypes.CDLL("libX11.so.6")
x.XOpenDisplay.restype = ctypes.c_void_p
x.XOpenDisplay.argtypes = [ctypes.c_char_p]
x.XDefaultRootWindow.restype = ctypes.c_ulong
x.XDefaultRootWindow.argtypes = [ctypes.c_void_p]
x.XInternAtom.restype = ctypes.c_ulong
x.XInternAtom.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_int]
x.XChangeProperty.argtypes = [ctypes.c_void_p, ctypes.c_ulong, ctypes.c_ulong, ctypes.c_ulong,
                              ctypes.c_int, ctypes.c_int, ctypes.c_void_p, ctypes.c_int]
x.XSync.argtypes = [ctypes.c_void_p, ctypes.c_int]

XA_WINDOW = 33
PROP_MODE_REPLACE = 0

d = x.XOpenDisplay(None)
if not d:
    sys.exit("fake_wm: cannot open the display")
root = x.XDefaultRootWindow(d)
check = x.XInternAtom(d, b"_NET_SUPPORTING_WM_CHECK", 0)
name_atom = x.XInternAtom(d, b"_NET_WM_NAME", 0)
utf8 = x.XInternAtom(d, b"UTF8_STRING", 0)
check_window = int(sys.argv[2], 0) if len(sys.argv) > 2 else root
window = (ctypes.c_ulong * 1)(check_window)  # format 32 data is passed as longs
x.XChangeProperty(d, root, check, XA_WINDOW, 32, PROP_MODE_REPLACE, window, 1)
name = sys.argv[1].encode()
x.XChangeProperty(d, root, name_atom, utf8, 8, PROP_MODE_REPLACE, name, len(name))
x.XSync(d, 0)
print("ready", flush=True)
sys.stdin.read()

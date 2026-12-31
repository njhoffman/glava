/* X11 specific code and features */

#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <stdbool.h>
#include <string.h>
#include <limits.h>
#include <errno.h>
#include <time.h>
#include <fcntl.h>
#include <unistd.h>

#include <sys/ipc.h>
#include <sys/shm.h>
#include <sys/mman.h>
#include <sys/types.h>
#include <sys/stat.h>

#include <X11/Xlib.h>
#include <X11/Xutil.h>
#include <X11/Xatom.h>
#include <X11/extensions/XShm.h>
#include <X11/extensions/Xrandr.h>

#include "glad.h"

#define GLAVA_RDX11
#include "render.h"
#include "xwin.h"
#include "ximage.h"

/* BMP Image header */
struct __attribute__((packed)) bmp_header {
    uint16_t header;
    uint32_t size;
    uint16_t reserved0, reserved1;
    uint32_t offset;
    /* BITMAPINFOHEADER */
    uint32_t header_size, width, height;
    uint16_t planes, bits_per_pixel;
    uint32_t compression, image_size, hres, vres, colors, colors_used;
};

#define BMP_HEADER_MAGIC 0x4D42
#define BMP_BITFIELDS 3

void xwin_assign_icon_bmp(struct gl_wcb* wcb, void* impl, const char* path) {
    int fd = open(path, O_RDONLY);
    if (fd == -1) {
        fprintf(stderr, "failed to load icon '%s': %s\n", path, strerror(errno));
        return;
    }
    Display* d = wcb->get_x11_display();
    Window w = wcb->get_x11_window(impl);
    struct stat st;
    void* map = MAP_FAILED;
    size_t map_sz = 0;
    if (fstat(fd, &st) == -1) {
        fprintf(stderr, "failed to load icon '%s': %s\n", path, strerror(errno));
        goto done;
    }
    if (st.st_size < (off_t) sizeof(struct bmp_header)) {
        fprintf(stderr, "failed to load icon '%s': too short for a BMP header.\n", path);
        goto done;
    }
    map_sz = (size_t) st.st_size;
    map = mmap(NULL, map_sz, PROT_READ, MAP_PRIVATE, fd, 0);
    if (map == MAP_FAILED) {
        fprintf(stderr, "failed to load icon '%s': %s\n", path, strerror(errno));
        goto done;
    }
    const struct bmp_header* header = map;
    if (header->header != BMP_HEADER_MAGIC) {
        fprintf(stderr, "failed to load icon '%s': invalid BMP header.\n", path);
        goto done;
    }
    if (header->bits_per_pixel != 32) {
        fprintf(stderr, "failed to load icon '%s': wrong bit depth (%d).\n",
                path, (int) header->bits_per_pixel);
        goto done;
    }
    if (header->planes != 1 || header->compression != BMP_BITFIELDS) {
        fprintf(stderr, "failed to load icon '%s': invalid BMP format, requires RGBA bitfields.\n", path);
        goto done;
    }
    /* the pixels must lie inside the file (an icon is small: the bound keeps the products from overflowing) */
    if (header->width == 0 || header->height == 0 || header->width > 4096 || header->height > 4096
        || header->offset > map_sz
        || (size_t) header->width * header->height * 4 > map_sz - header->offset) {
        fprintf(stderr, "failed to load icon '%s': the image size does not match the file.\n", path);
        goto done;
    }
    
    /* Obtain image data pointer from offset */
    const char* data = (const char*) (((const uint8_t*) header) + header->offset);
    
    /* Assign icon using the older WMHints. Most window managers don't actually use this. */
    XWMHints* set = XGetWMHints(d, w); /* keep the window's own (whether it takes the keyboard) */
    XWMHints hints = set ? *set : (XWMHints) { 0 };
    if (set) XFree(set);
    hints.flags |= IconPixmapHint;
    hints.icon_pixmap = XCreateBitmapFromData(d, w, data, header->width, header->height);
    XSetWMHints(d, w, &hints);
    
    /* To assign the icon property we need to convert the image data to `unsigned long`, which
       can be 64-bits and padded depending on the architecture. Additionally we need to flip the
       Y-axis due to how BMP data is stored. */
    size_t sz = (size_t) header->width * header->height;
    size_t asz = sz + 2;
    unsigned long* off = malloc(asz * sizeof(unsigned long));
    for (size_t x = 0; x < header->width; ++x) {
        for (size_t y = 0; y < header->height; ++y) {
            off[x + (((header->height - 1) - y) * header->width) + 2]
                = ((const uint32_t*) data)[x + (y * header->width)];
        }
    }
    /* The first two elements represent the icon dimensions */
    off[0] = header->width;
    off[1] = header->height;
    XChangeProperty(d, w, XInternAtom(d, "_NET_WM_ICON", false),
                    XA_CARDINAL, 32, PropModeReplace, (const unsigned char*) off, asz);
    free(off);
done:
    if (map != MAP_FAILED) munmap(map, map_sz);
    close(fd);
}

/* Note: currently unused */
Window* __attribute__ ((unused)) xwin_get_desktop_layer(struct gl_wcb* wcb) {
    static Window desktop;
    static bool searched = false;
    if (!searched) {
        Display* d = wcb->get_x11_display();
        Atom class = XInternAtom(d, "WM_CLASS", false);
        desktop = DefaultRootWindow(d);
        Window _ignored, * children;
        unsigned int nret;
        XQueryTree(d, desktop, &_ignored, &_ignored, &children, &nret);
        if (children) {
            for (unsigned int t = 0; t < nret; ++t) {
                char* name;
                XFetchName(d, children[t], &name);
                if (name) {
                    /* Mutter-based window managers */
                    if (!strcmp(name, "mutter guard window")) {
                        printf("Reparenting to mutter guard window instead of root window\n");
                        desktop = children[t];
                        t = nret; /* break after */
                    }
                    XFree(name);
                }
                unsigned long bytes;
                XTextProperty text = {};
                char** list;
                int list_sz;
                /* Get WM_CLASS property */
                if (Success == XGetWindowProperty(d, children[t], class, 0, 512, false, AnyPropertyType,
                                                  &text.encoding, &text.format, &text.nitems, &bytes,
                                                  &text.value)) {
                    /* decode string array */
                    if (Success == XmbTextPropertyToTextList(d, &text, &list, &list_sz)) {
                        if (list_sz >= 1 && !strcmp(list[0], "plasmashell")) {
                            desktop = children[t];
                            t = nret;
                        }
                        XFreeStringList(list);
                    }
                    XFree(text.value);
                }
            }
            XFree(children);
        }
        searched = true;
    }
    return &desktop;
}

/* Wait for an EWMH window manager (glava may autostart before it), at most
   GLAVA_WM_WAIT seconds (default 5; 0 skips the wait). Without a limit glava
   hung forever where there is none: Xvfb, a bare X session, a non-EWMH WM. */
/* The wait's connection stays open until the window backend has its own (xwin_end_wm_wait): a server that resets
   when its last client disconnects (Xvfb, a bare Xorg) would otherwise be resetting when the backend connects */
static Display* wm_wait_display = NULL;

void xwin_hold_display(void) {
    if (!wm_wait_display)
        wm_wait_display = XOpenDisplay(NULL);
}

void xwin_end_wm_wait(void) {
    if (wm_wait_display) {
        XCloseDisplay(wm_wait_display);
        wm_wait_display = NULL;
    }
}

void xwin_wait_for_wm(void) {
    /* only before the first window: by a reload the WM is up, or none is coming */
    static bool done = false;
    if (done) return;
    done = true;
    double limit = 5;
    const char* env = getenv("GLAVA_WM_WAIT");
    if (env && *env) {
        char* end;
        double v = strtod(env, &end);
        if (*end == '\0' && v >= 0) limit = v;
    }
    if (limit == 0) return;

    Display* d = XOpenDisplay(NULL);
    if (!d) return; /* the window backend reports the missing display */

    Atom check = None;
    bool exists = false;
    struct timespec tv = { .tv_sec = 0, .tv_nsec = 50 * 1000000 };
    double waited = 0;

    while (true) {
        if (check == None) {
            check = XInternAtom(d, "_NET_SUPPORTING_WM_CHECK", true);
        }
        if (check) {
            int num_prop, idx;
            Atom* props = XListProperties(d, DefaultRootWindow(d), &num_prop);
            for (idx = 0; idx < num_prop; ++idx) {
                if (props[idx] == check) {
                    exists = true;
                    break;
                }
            }
            if (props) XFree(props);
        }
        if (exists || waited >= limit || glava_terminate_pending()) break;
        nanosleep(&tv, NULL);
        waited += 0.05;
    }

    if (!exists && !glava_terminate_pending())
        fprintf(stderr, "no EWMH window manager after %gs, continuing without one "
                "(GLAVA_WM_WAIT sets the wait)\n", limit);

    if (wm_wait_display) /* held across a reload; d keeps the server up now */
        XCloseDisplay(wm_wait_display);
    wm_wait_display = d;
}

/* X errors from a request on a window that may be gone: counted instead of ending the process */
static int trapped_errors = 0;
static int trap_handler(Display* d, XErrorEvent* e) { (void) d; (void) e; ++trapped_errors; return 0; }

bool xwin_compositing(struct gl_wcb* wcb) {
    Display* d = wcb->get_x11_display();
    if (!d) return true; /* unknown: assume one, so nothing changes */
    char name[32];
    snprintf(name, sizeof(name), "_NET_WM_CM_S%d", DefaultScreen(d));
    return XGetSelectionOwner(d, XInternAtom(d, name, false)) != None;
}

bool xwin_has_root_pixmap(struct gl_wcb* wcb) {
    Display* d = wcb->get_x11_display();
    if (!d) return false;
    Atom act_type;
    int act_format;
    unsigned long nitems, bytes_after;
    unsigned char* data = NULL;
    bool has = XGetWindowProperty(d, DefaultRootWindow(d), XInternAtom(d, "_XROOTPMAP_ID", false), 0, 1, false,
                                  XA_PIXMAP, &act_type, &act_format, &nitems, &bytes_after, &data) == Success
        && data && nitems == 1 && *(Pixmap*) data != None;
    if (data) XFree(data);
    return has;
}

const char* xwin_detect_wm(struct gl_wcb* wcb) {
    Display* d = wcb->get_x11_display();
    Atom check = XInternAtom(d, "_NET_SUPPORTING_WM_CHECK", false);
    Atom name = XInternAtom(d, "_NET_WM_NAME", false);
    Atom type = XInternAtom(d, "UTF8_STRING", false);
    union {
        Atom a;
        int i;
        long unsigned int lui;
    } ignored;
    
    unsigned long nitems = 0;
    unsigned char* wm_name = NULL;
    Window* wm_check;
    if (Success != XGetWindowProperty(d, DefaultRootWindow(d), check, 0, 1024, false, XA_WINDOW,
                                      &ignored.a, &ignored.i, &nitems, &ignored.lui, (unsigned char**) &wm_check)) {
        return NULL;
    }
    
    /* the property outlives a WM that crashed or was replaced: its window may be gone (BadWindow) */
    bool got = false;
    if (nitems > 0) {
        XSync(d, false);
        trapped_errors = 0;
        int (*old)(Display*, XErrorEvent*) = XSetErrorHandler(trap_handler);
        got = Success == XGetWindowProperty(d, *wm_check, name, 0, 1024, false, type,
                                            &ignored.a, &ignored.i, &nitems, &ignored.lui, &wm_name);
        XSync(d, false);
        XSetErrorHandler(old);
        if (trapped_errors) {
            if (got && wm_name) XFree(wm_name);
            got = false;
            wm_name = NULL;
        }
    }
    if (got) {
        if (nitems > 0) {
            static const char* wm_name_store = NULL;
            if (wm_name_store) XFree((unsigned char*) wm_name_store);
            wm_name_store = (const char*) wm_name;
        } else {
            XFree(wm_name);
            wm_name = NULL;
        }
    }
    
    XFree(wm_check);
    
    return (const char*) wm_name;
    
}


/* The X window id once the window is viewable (mapped, and its parents too), else 0 */
static int monitor_cmp(const void* a, const void* b) {
    const struct xwin_monitor* m = a, * n = b;
    if (m->x != n->x) return m->x < n->x ? -1 : 1;
    if (m->y != n->y) return m->y < n->y ? -1 : 1;
    return strcmp(m->name, n->name);
}

int xwin_monitors(struct gl_wcb* wcb, void* display, struct xwin_monitor* out, int max) {
    Display* d = display ? display : (wcb ? wcb->get_x11_display() : NULL);
    bool opened = false;
    if (!d && !wcb && (d = XOpenDisplay(NULL)))
        opened = true;
    int ev, er, major = 0, minor = 0, n = 0;
    XRRMonitorInfo* info = NULL;
    if (d && XRRQueryExtension(d, &ev, &er) && XRRQueryVersion(d, &major, &minor)
        && (major > 1 || (major == 1 && minor >= 5)))
        info = XRRGetMonitors(d, DefaultRootWindow(d), True, &n);
    if (!info) {
        if (opened) XCloseDisplay(d);
        return 0;
    }
    int kept = 0;
    for (int t = 0; t < n && kept < max; ++t) {
        struct xwin_monitor* m = &out[kept++];
        char* name = info[t].name != None ? XGetAtomName(d, info[t].name) : NULL;
        snprintf(m->name, sizeof(m->name), "%s", name ? name : "");
        if (name) XFree(name);
        m->x       = info[t].x;
        m->y       = info[t].y;
        m->w       = info[t].width;
        m->h       = info[t].height;
        m->primary = info[t].primary;
    }
    XRRFreeMonitors(info);
    qsort(out, (size_t) kept, sizeof(*out), monitor_cmp);
    if (opened) XCloseDisplay(d);
    return kept;
}

bool xwin_screen_size(struct gl_wcb* wcb, int* w, int* h) {
    Display* d = wcb->get_x11_display();
    XWindowAttributes a;
    /* asked of the server: DisplayWidth() keeps the size the connection started with */
    if (!d || !XGetWindowAttributes(d, DefaultRootWindow(d), &a))
        return false;
    *w = a.width;
    *h = a.height;
    return true;
}

bool xwin_desktop_covered(struct gl_wcb* wcb, void* impl) {
    Display* d = wcb->get_x11_display();
    Window   self = d ? wcb->get_x11_window(impl) : 0;
    if (!self)
        return false;
    Atom stacking = XInternAtom(d, "_NET_CLIENT_LIST_STACKING", True), type = XInternAtom(d, "_NET_WM_WINDOW_TYPE", True),
        desktop = XInternAtom(d, "_NET_WM_WINDOW_TYPE_DESKTOP", True), actual;
    if (stacking == None || type == None || desktop == None)
        return false;
    int fmt;
    unsigned long n = 0, after;
    unsigned char* data = NULL;
    if (XGetWindowProperty(d, DefaultRootWindow(d), stacking, 0, 4096, False, XA_WINDOW, &actual, &fmt, &n, &after,
                           &data) != Success || !data)
        return false;
    Window* list = (Window*) data;
    bool covered = false, above = false;
    /* a window in the list can be gone by the time its type is read (BadWindow) */
    XSync(d, False);
    int (*old_handler)(Display*, XErrorEvent*) = XSetErrorHandler(trap_handler);
    for (unsigned long t = 0; t < n && !covered; ++t) {
        if (list[t] == self) { above = true; continue; }
        if (!above) continue;
        unsigned char* tdata = NULL;
        unsigned long tn = 0;
        if (XGetWindowProperty(d, list[t], type, 0, 16, False, XA_ATOM, &actual, &fmt, &tn, &after, &tdata) == Success
            && tdata) {
            for (unsigned long i = 0; i < tn; ++i)
                if (((Atom*) tdata)[i] == desktop) covered = true;
            XFree(tdata);
        }
    }
    XSync(d, False);
    XSetErrorHandler(old_handler);
    XFree(data);
    return covered;
}

bool xwin_find_monitor(const struct xwin_monitor* m, int n, const char* spec, struct xwin_monitor* out) {
    if (n <= 0) return false;
    if (!strcmp(spec, "primary")) {
        for (int t = 0; t < n; ++t)
            if (m[t].primary) { *out = m[t]; return true; }
        *out = m[0];
        return true;
    }
    for (int t = 0; t < n; ++t)
        if (!strcmp(m[t].name, spec)) { *out = m[t]; return true; }
    char* end;
    long i = strtol(spec, &end, 10);
    if (end != spec && *end == '\0' && i >= 0 && i < n) {
        *out = m[i];
        return true;
    }
    return false;
}

unsigned long xwin_viewable_geometry(struct gl_wcb* wcb, void* impl, int* x, int* y, int* w, int* h) {
    Display* d = wcb->get_x11_display();
    Window   win = wcb->get_x11_window(impl), child;
    XWindowAttributes a;
    if (!d || !win || !XGetWindowAttributes(d, win, &a) || a.map_state != IsViewable)
        return 0;
    /* the position on the root window: a reparenting window manager puts the window in its frame */
    if (!XTranslateCoordinates(d, win, a.root, 0, 0, x, y, &child)) {
        *x = a.x;
        *y = a.y;
    }
    *w = a.width;
    *h = a.height;
    return (unsigned long) win;
}

/* The child of the root window that holds w: w itself, or the frame its window manager put it in; 0 when w is gone */
static Window root_child(Display* d, Window w) {
    for (;;) {
        Window root, parent, *children = NULL;
        unsigned int n;
        if (!XQueryTree(d, w, &root, &parent, &children, &n)) return 0;
        if (children) XFree(children);
        if (!parent || parent == root) return w;
        w = parent;
    }
}

/* Whether `over` is above `win` and reaches over the whole of it. The caller traps X errors */
static bool window_covers(Display* d, Window over, Window win) {
    XWindowAttributes a, b;
    int ax, ay, bx, by;
    Window child, root, parent, *children = NULL;
    unsigned int n;
    if (!win || !XGetWindowAttributes(d, over, &a) || !XGetWindowAttributes(d, win, &b)
        || a.map_state != IsViewable || a.root != b.root
        || !XTranslateCoordinates(d, over, a.root, 0, 0, &ax, &ay, &child)
        || !XTranslateCoordinates(d, win,  b.root, 0, 0, &bx, &by, &child))
        return false;
    if (ax > bx || ay > by || ax + a.width < bx + b.width || ay + a.height < by + b.height)
        return false;
    /* GLava can be the upper one: an overlay the window manager keeps above, or leaves alone */
    Window over_top = root_child(d, over), win_top = root_child(d, win);
    if (!over_top || !win_top || !XQueryTree(d, a.root, &root, &parent, &children, &n)) return false;
    bool below = false, covers = false;
    for (unsigned int t = 0; t < n; ++t) { /* bottom to top */
        if (children[t] == win_top) below = true;
        else if (children[t] == over_top) covers = below;
    }
    if (children) XFree(children);
    return covers;
}

bool xwin_should_render(struct gl_wcb* wcb, void* impl, bool covered) {
    bool ret = true, should_close = false;
    Display* d = wcb->get_x11_display();
    if (!d) {
        d = XOpenDisplay(0);
        if (!d) return true; /* nothing to ask: draw */
        should_close = true;
    }
    
    Atom prop       = XInternAtom(d, "_NET_ACTIVE_WINDOW", true);
    Atom fullscreen = XInternAtom(d, "_NET_WM_STATE_FULLSCREEN", true);
    
    Atom actual_type;
    int actual_format, t;
    unsigned long nitems, bytes_after;
    unsigned char* data = NULL;
    
    /* the active window can be gone by the time it is read (BadWindow): ignore errors from these reads only,
       and put the handler back for everything else */
    XSync(d, false);
    int (*old_handler)(Display*, XErrorEvent*) = XSetErrorHandler(trap_handler);
          
    if (Success != XGetWindowProperty(d, DefaultRootWindow(d), prop, 0, 1, false, AnyPropertyType,
                                      &actual_type, &actual_format, &nitems, &bytes_after, &data)) {
        goto close; /* if an error occurs here, the WM probably isn't EWMH compliant */
    }
    
    if (!nitems)
        goto close;
    
    Window active = ((Window*) data)[0];

    prop = XInternAtom(d, "_NET_WM_STATE", true);

    if (data) {
        XFree(data);
        data = NULL;
    }

    if (Success != XGetWindowProperty(d, active, prop, 0, LONG_MAX, false, AnyPropertyType,
                                      &actual_type, &actual_format, &nitems, &bytes_after, &data)) {
        goto close; /* some WMs are a little slow on creating _NET_WM_STATE, so errors may occur here */
    }
    for (t = 0; t < nitems; ++t) {
        if (fullscreen == ((Atom*) data)[t]) {
            ret = false;
        }
    }
    if (!ret && covered)
        ret = !window_covers(d, active, wcb->get_x11_window(impl));
close:
    if (data)
        XFree(data);
    XSync(d, false); /* deliver this check's errors to the trap before restoring */
    XSetErrorHandler(old_handler);
    if (should_close)
        XCloseDisplay(d);
    return ret;
}

/* Create string copy on stack with upcase chars */
#define S_UPPER(in, out) char out[strlen(in) + 1];                  \
    do {                                                            \
        for (size_t t = 0; t < sizeof(out) / sizeof(char); ++t) {   \
            char c = in[t];                                         \
            switch (c) {                                            \
                case 'a' ... 'z': c -= 'a' - 'A';                   \
                default:          out[t] = c;                       \
            }                                                       \
        }                                                           \
    } while (0)

static void xwin_changeatom(struct gl_wcb* wcb, void* impl, const char* type,
                            const char* atom, const char* fmt, int mode) {
    Window w = wcb->get_x11_window(impl);
    Display* d = wcb->get_x11_display();
    Atom wtype = XInternAtom(d, atom, false);
    char buf[256];
    snprintf(buf, sizeof(buf), fmt, type);
    Atom desk = XInternAtom(d, buf, false);
    XChangeProperty(d, w, wtype, XA_ATOM, 32, mode, (unsigned char*) &desk, 1);
}

static bool name_in(const char* const* names, const char* name) {
    for (; *names; ++names)
        if (!strcasecmp(*names, name)) return true;
    return false;
}

/* Whether setxwintype has a use for `type`: a window type of the EWMH standard (more than the ones GLava documents),
   or `!` (unmanaged, `!+` and `!-` with a stacking) */
bool xwin_known_type(const char* type) {
    static const char* const names[] = {
        "desktop", "dock", "toolbar", "menu", "utility", "splash", "dialog", "normal", "dropdown_menu", "popup_menu",
        "tooltip", "notification", "combo", "dnd", NULL
    };
    return type[0] == '!' || name_in(names, type);
}

/* The same for addxwinstate: the EWMH standard's states and GLava's `pinned` */
bool xwin_known_state(const char* state) {
    static const char* const names[] = {
        "modal", "sticky", "maximized_vert", "maximized_horz", "shaded", "skip_taskbar", "skip_pager", "hidden",
        "fullscreen", "above", "below", "demands_attention", "focused", "pinned", NULL
    };
    return name_in(names, state);
}

/* Set window types defined by the EWMH standard, possible values:
   -> "desktop", "dock", "toolbar", "menu", "utility", "splash", "dialog", "normal" */
bool xwin_settype(struct gl_wcb* wcb, void* impl, const char* rtype) {
    S_UPPER(rtype, type);
    if (type[0] != '!') {
        xwin_changeatom(wcb, impl, type, "_NET_WM_WINDOW_TYPE",
                        "_NET_WM_WINDOW_TYPE_%s", PropModeReplace);
    }
    return !strcmp(type, "DESKTOP");
}

void xwin_addstate(struct gl_wcb* wcb, void* impl, const char* rstate) {
    S_UPPER(rstate, state);
    if (strcmp(state, "PINNED"))
        xwin_changeatom(wcb, impl, state, "_NET_WM_STATE", "_NET_WM_STATE_%s", PropModeAppend);
    else
        xwin_setdesktop(wcb, impl, XWIN_ALL_DESKTOPS);
}

void xwin_setdesktop(struct gl_wcb* wcb, void* impl, unsigned long desktop) {
    Window w = wcb->get_x11_window(impl);
    Display* d = wcb->get_x11_display();
    Atom wtype = XInternAtom(d, "_NET_WM_DESKTOP", false);
    XChangeProperty(d, w, wtype, XA_CARDINAL, 32, PropModeReplace, (unsigned char*) &desktop, 1);
}

/* The root's wallpaper pixmap (_XROOTPMAP_ID), or the root itself when there is none or the property names a pixmap
   that is gone (left by a wallpaper setter that exited): copying from a stale pixmap is BadDrawable, an X error */
static Drawable get_drawable(Display* d, Window w) {
    Drawable p;
    Atom act_type;
    int act_format;
    unsigned long nitems, bytes_after;
    unsigned char *data = NULL;
    Atom id;

    id = XInternAtom(d, "_XROOTPMAP_ID", False);
    
    if (XGetWindowProperty(d, w, id, 0, 1, False, XA_PIXMAP,
                           &act_type, &act_format, &nitems, &bytes_after,
                           &data) == Success && data) {
        p = *((Pixmap *) data);
        XFree(data);
        Window       groot;
        int          gx, gy;
        unsigned int gw, gh, gb, gd;
        XSync(d, false);
        trapped_errors = 0;
        int (*old)(Display*, XErrorEvent*) = XSetErrorHandler(trap_handler);
        Status alive = XGetGeometry(d, p, &groot, &gx, &gy, &gw, &gh, &gb, &gd);
        XSync(d, false);
        XSetErrorHandler(old);
        if (!alive || trapped_errors)
            p = w;
    } else {
        p = w;
    }

    return p;
}

unsigned int xwin_copyglbg(struct glava_renderer* rd, unsigned int tex) {
    GLuint texture = (GLuint) tex;
    if (!texture)
        glGenTextures(1, &texture);
    glBindTexture(GL_TEXTURE_2D, texture);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_NEAREST);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_NEAREST);
    
    int x, y, w, h;
    rd_get_wcb(rd)->get_fbsize(rd_get_impl_window(rd), &w, &h);
    rd_get_wcb(rd)->get_pos(rd_get_impl_window(rd), &x, &y);
    Display* d = rd_get_wcb(rd)->get_x11_display();
    Drawable src = get_drawable(d, DefaultRootWindow(d));
    bool use_shm = XShmQueryExtension(d);

    /* Only the part of the window over the root can be copied: asking for pixels outside it is BadMatch,
       which ends the process. The rest of the texture stays black. */
    int cx = x, cy = y, cw = w, ch = h;
    {
        Window groot;
        int gx, gy;
        unsigned int gw, gh, gb, gd;
        if (XGetGeometry(d, src, &groot, &gx, &gy, &gw, &gh, &gb, &gd)) {
            if (cx < 0) { cw += cx; cx = 0; }
            if (cy < 0) { ch += cy; cy = 0; }
            if (cx + cw > (int) gw) cw = (int) gw - cx;
            if (cy + ch > (int) gh) ch = (int) gh - cy;
        }
    }
    {
        /* allocate the texture zeroed (black); the copied part is uploaded into it below */
        void* zero = calloc((size_t) w * (size_t) h, 4);
        glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA, w, h, 0, GL_RGBA, GL_UNSIGNED_BYTE, zero);
        free(zero);
    }
    if (cw <= 0 || ch <= 0)
        return texture; /* entirely off the root */
    
    /* Obtain section of root pixmap */
    
    XShmSegmentInfo shminfo;
    Visual* visual = DefaultVisual(d, DefaultScreen(d));
    XVisualInfo match = { .visualid = XVisualIDFromVisual(visual) };
    int nret;
    XVisualInfo* info = XGetVisualInfo(d, VisualIDMask, &match, &nret);
    XImage* image = NULL;
    if (use_shm) {
        image = XShmCreateImage(d, visual, info->depth, ZPixmap, NULL,
                                &shminfo, (unsigned int) cw, (unsigned int) ch);
        shminfo.shmid = image ? shmget(IPC_PRIVATE, image->bytes_per_line * image->height, IPC_CREAT | 0600) : -1;
        shminfo.shmaddr = shminfo.shmid == -1 ? (char*) -1 : shmat(shminfo.shmid, 0, 0);
        if (shminfo.shmaddr == (char*) -1) {
            /* no shared memory after all: the plain request below */
            if (shminfo.shmid != -1) shmctl(shminfo.shmid, IPC_RMID, NULL);
            if (image) XDestroyImage(image);
            image   = NULL;
            use_shm = false;
        } else {
            image->data = shminfo.shmaddr;
            shminfo.readOnly = false;
            /* The server can refuse the segment though it has the extension (BadAccess: forwarded over SSH, or in
               another IPC namespace, as Xvfb in a container), and Xlib's default handler would end glava: trap it,
               and take the plain request below instead */
            XSync(d, false);
            trapped_errors = 0;
            int (*old)(Display*, XErrorEvent*) = XSetErrorHandler(trap_handler);
            XShmAttach(d, &shminfo);
            XSync(d, false);
            if (!trapped_errors) {
                XShmGetImage(d, src, image, cx, cy, AllPlanes);
                XSync(d, false);
            }
            if (trapped_errors) {
                XShmDetach(d, &shminfo); /* an error of its own when the attach failed: trapped too */
                XSync(d, false);
                shmdt(shminfo.shmaddr);
                shmctl(shminfo.shmid, IPC_RMID, NULL);
                XDestroyImage(image);
                image   = NULL;
                use_shm = false;
            }
            XSetErrorHandler(old);
        }
    }
    if (!use_shm) {
        /* trapped as well: the root's pixmap can go (a wallpaper change) between get_drawable and here */
        XSync(d, false);
        trapped_errors = 0;
        int (*old)(Display*, XErrorEvent*) = XSetErrorHandler(trap_handler);
        image = XGetImage(d, src, cx, cy, (unsigned int) cw, (unsigned int) ch,
                          AllPlanes, ZPixmap);
        XSync(d, false);
        XSetErrorHandler(old);
        if (trapped_errors && image) {
            XDestroyImage(image);
            image = NULL;
        }
    }

    /* Try to convert pixel bit depth to OpenGL storage format. The following formats\
       will need intermediate conversion before OpenGL can accept the data:
       
       - 8-bit pixel formats (retro displays, low-bandwidth virtual displays)
       - 36-bit pixel formats (rare deep color displays) */

    if (image) {
        bool invalid = false, aligned = false;
        GLenum type = 0;
        switch (image->bits_per_pixel) {
            case 16:
                switch (image->depth) {
                    case 12: type = GL_UNSIGNED_SHORT_4_4_4_4; break; /* 12-bit (rare)    */
                    case 15: type = GL_UNSIGNED_SHORT_5_5_5_1; break; /* 15-bit, hi-color */
                    case 16:                                          /* 16-bit, hi-color */
                        type    = GL_UNSIGNED_SHORT_5_6_5;
                        aligned = true;
                        break;
                }
                break;
            case 32:
                switch (image->depth) {
                    case 24:                                           /* 24-bit, true color */
                    case 32: type = GL_UNSIGNED_BYTE;           break; /* 32-bit (an ARGB root)  */
                    case 30: type = GL_UNSIGNED_INT_10_10_10_2; break; /* 30-bit, deep color */
                }
                break;
            case 64: 
                if (image->depth == 48) /* 48-bit deep color */
                    type = GL_UNSIGNED_SHORT;
                else goto invalid;
                break;
                /* >64-bit formats */
            case 128:
                if (image->depth == 96)
                    type = GL_UNSIGNED_INT;
                else goto invalid;
                break;
            default:
            invalid: invalid = true;
        }
    
        uint8_t* buf;
        if (invalid) {
            /* no OpenGL type for this format (8 bits a pixel, 24 packed): convert it here. A TrueColor or
               DirectColor visual through its masks; any other through its colormap, read in one request */
            buf = malloc((size_t) cw * (size_t) ch * 4);
            uint8_t (*cmap)[3] = NULL;
            size_t   cmap_n    = 0;
            if (info && info->class != TrueColor && info->class != DirectColor && info->colormap_size > 0) {
                cmap_n = (size_t) info->colormap_size;
                XColor* colors = calloc(cmap_n, sizeof(XColor));
                cmap = calloc(cmap_n, sizeof(*cmap));
                if (colors && cmap) {
                    for (size_t i = 0; i < cmap_n; ++i) colors[i].pixel = i;
                    XQueryColors(d, DefaultColormap(d, DefaultScreen(d)), colors, (int) cmap_n);
                    for (size_t i = 0; i < cmap_n; ++i) {
                        cmap[i][0] = (uint8_t) (colors[i].red   >> 8);
                        cmap[i][1] = (uint8_t) (colors[i].green >> 8);
                        cmap[i][2] = (uint8_t) (colors[i].blue  >> 8);
                    }
                } else {
                    free(cmap);
                    cmap   = NULL;
                    cmap_n = 0;
                }
                free(colors);
            }
            if (buf) {
                ximage_to_rgba(image, info ? info->red_mask : 0, info ? info->green_mask : 0,
                               info ? info->blue_mask : 0, (const uint8_t (*)[3]) cmap, cmap_n, buf);
                glPixelStorei(GL_UNPACK_ALIGNMENT, 1);
                glTexSubImage2D(GL_TEXTURE_2D, 0, cx - x, cy - y, cw, ch, GL_RGBA, GL_UNSIGNED_BYTE, buf);
                glPixelStorei(GL_UNPACK_ALIGNMENT, 4);
            }
            free(cmap);
            free(buf);
        } else {
            /* Use image data directly. The alpha value is garbage/unassigned data, but
               we need to read it because X11 keeps pixel data aligned */
            buf = (uint8_t*) image->data;
            /* Data could be 2, 4, or 8 byte aligned, the RGBA format and type (depth)
               already ensures reads will be properly aligned across scanlines */
            glPixelStorei(GL_UNPACK_ALIGNMENT, 1);
            GLenum format = image->bitmap_bit_order == LSBFirst ?
                (!aligned ? GL_BGRA : GL_BGR) :
                (!aligned ? GL_RGBA : GL_RGB);
            /* X rows run top down, as the texture's rows do: the copied part's offset is its offset in the window */
            glTexSubImage2D(GL_TEXTURE_2D, 0, cx - x, cy - y, cw, ch, format, type, buf);
            glPixelStorei(GL_UNPACK_ALIGNMENT, 4); /* restore default */
        }
    }
    if (use_shm) {
        XShmDetach(d, &shminfo);
        shmdt(shminfo.shmaddr);
        shmctl(shminfo.shmid, IPC_RMID, NULL);
    }

    if (image) XDestroyImage(image);
    XFree(info);
    
    return texture;
}

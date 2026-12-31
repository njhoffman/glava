
#define XWIN_ALL_DESKTOPS 0xFFFFFFFF

#ifndef XWIN_H
#define XWIN_H

#include <stdbool.h>
#include "render.h"

typedef unsigned long int Window;

void xwin_assign_icon_bmp(struct gl_wcb* wcb, void* impl, const char* path);
/* setfullscreencheck's values */
enum { FULLSCREEN_IGNORE, FULLSCREEN_ANY, FULLSCREEN_COVERED };
/* false while a fullscreen window is focused; with `covered`, only while it lies over the whole of GLava's window */
bool xwin_should_render(struct gl_wcb* wcb, void* impl, bool covered);
/* The window's id once it is viewable (0 before), with its position on the root window and its size */
unsigned long xwin_viewable_geometry(struct gl_wcb* wcb, void* impl, int* x, int* y, int* w, int* h);
void xwin_wait_for_wm(void);
/* true once glava_terminate was called before the renderer existed (glava.c); the WM wait stops */
bool glava_terminate_pending(void);
void xwin_end_wm_wait(void);
/* Keep an X connection open until the next window backend has its own (xwin_end_wm_wait): across a
   reload, which closes the old one first */
void xwin_hold_display(void);
bool xwin_settype(struct gl_wcb* wcb, void* impl, const char* type);
bool xwin_known_type(const char* type);
bool xwin_known_state(const char* state);
void xwin_setdesktop(struct gl_wcb* wcb, void* impl, unsigned long desktop);
void xwin_addstate(struct gl_wcb* wcb, void* impl, const char* state);
unsigned int xwin_copyglbg(struct glava_renderer* rd, unsigned int texture);
Window* xwin_get_desktop_layer(struct gl_wcb* wcb);
const char* xwin_detect_wm(struct gl_wcb* wcb);
/* Whether a compositing manager runs on the default screen (it owns the _NET_WM_CM_S<screen> selection) */
bool xwin_compositing(struct gl_wcb* wcb);
/* Whether the root window names a wallpaper pixmap (_XROOTPMAP_ID), which setopacity "xroot" copies */
bool xwin_has_root_pixmap(struct gl_wcb* wcb);

/* A monitor (an XRandR 1.5 monitor: an output, or several joined): its name and its rectangle on the screen */
struct xwin_monitor {
    char name[64];
    int x, y, w, h;
    bool primary;
};
/* The active monitors of the default screen, left to right (then top to bottom), up to max; returns how many
   found (0 without RandR 1.5). display is a Display*, or NULL for the window backend's (or, without a
   backend, a connection of its own for the call) */
int xwin_monitors(struct gl_wcb* wcb, void* display, struct xwin_monitor* out, int max);
/* The default screen's size, as it is now (it changes when monitors are added or resized) */
bool xwin_screen_size(struct gl_wcb* wcb, int* w, int* h);
/* Whether another _NET_WM_WINDOW_TYPE_DESKTOP window is stacked above the window (a desktop shell such as
   plasmashell mapped after it): KWin stacks desktop windows in the order they appear */
bool xwin_desktop_covered(struct gl_wcb* wcb, void* impl);
/* The monitor `spec` names: an output name, "primary" (the first monitor without one) or an index from 0
   (left to right). false when there is none */
bool xwin_find_monitor(const struct xwin_monitor* m, int n, const char* spec, struct xwin_monitor* out);

#endif

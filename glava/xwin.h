
#define XWIN_ALL_DESKTOPS 0xFFFFFFFF

#ifndef XWIN_H
#define XWIN_H

#include <stdbool.h>
#include "render.h"

typedef unsigned long int Window;

void xwin_assign_icon_bmp(struct gl_wcb* wcb, void* impl, const char* path);
bool xwin_should_render(struct gl_wcb* wcb, void* impl);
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
void xwin_setdesktop(struct gl_wcb* wcb, void* impl, unsigned long desktop);
void xwin_addstate(struct gl_wcb* wcb, void* impl, const char* state);
unsigned int xwin_copyglbg(struct glava_renderer* rd, unsigned int texture);
Window* xwin_get_desktop_layer(struct gl_wcb* wcb);
const char* xwin_detect_wm(struct gl_wcb* wcb);
/* Whether a compositing manager runs on the default screen (it owns the _NET_WM_CM_S<screen> selection) */
bool xwin_compositing(struct gl_wcb* wcb);
/* Whether the root window names a wallpaper pixmap (_XROOTPMAP_ID), which setopacity "xroot" copies */
bool xwin_has_root_pixmap(struct gl_wcb* wcb);

#endif

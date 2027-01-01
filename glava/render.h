
#ifndef RENDER_H
#define RENDER_H

#include <stdbool.h>
#include <stdint.h>
#include <pthread.h>
#include "glava.h"

typedef struct glava_renderer {
    volatile bool alive;
    volatile bool reload_request; /* a --pipe `#reload`: end the loop (alive false) and reload */
    char    reload_id[65];        /* the last `#reload ID`'s, for the status event that answers it; "" for none */
    bool    mirror_input;
    size_t  bufsize_request, rate_request, samplesize_request;
    int     fifo_format_request, fifo_channels_request; /* setfifoformat (FIFO_*, fifo.h), setfifochannels */
    int     latency_request; /* setlatency: capture fragment in ms, 0 for the read size */
    unsigned int rate_used;  /* the rate the audio arrives at, when the backend chose another (0: rate_request) */
    float   idle_delay; /* seconds of silent input before rendering pauses; 0 never pauses */
    float   autogain;   /* setautogain: the peak level the captured audio is scaled to follow; 0 off */
    float   autogain_attack, autogain_release; /* seconds the gain takes to fall (louder input) and to rise */
    float   autogain_applied; /* the gain setautogain applied to the buffers rd_update gets (1 when off) */
    bool    idle;       /* set by the main loop: input silent for idle_delay, redraw only when needed */
    int     channel_request; /* setchannel: which captured channel both sides show */
    char*   audio_source_request;
    struct gl_data* gl;
} glava_renderer;

extern const struct {
    const char* n;
    int i;
} bind_types[];
extern bool glad_instantiated;

#define CHANNEL_BOTH  0
#define CHANNEL_LEFT  1
#define CHANNEL_RIGHT 2
#define CHANNEL_MONO  3

#define STDIN_TYPE_NONE  0
#define STDIN_TYPE_INT   1
#define STDIN_TYPE_FLOAT 2
#define STDIN_TYPE_BOOL  3
#define STDIN_TYPE_VEC2  4
#define STDIN_TYPE_VEC3  5
#define STDIN_TYPE_VEC4  6

#define PIPE_DEFAULT "_"
/* The name a binding's uniforms take in GLSL (_IN_name, _SET_name). The default binding's would be _IN__, and
   OpenGL reserves names with "__" (NVIDIA refuses them; Mesa accepts them): it is _IN_0, a name no binding can have */
#define PIPE_IDENT(name) (strcmp((name), PIPE_DEFAULT) ? (name) : "0")
/* --pipe binding that sets the background (clear) color, as setbg, instead of a shader value */
#define PIPE_BACKGROUND "background"

struct rd_bind {
    const char* name;
    const char* stype;
    int type;
};

#ifdef GLAVA_DEBUG
bool rd_get_test_mode   (struct glava_renderer*);
bool rd_test_evaluate   (struct glava_renderer*);
#endif

struct glsl_define;
struct glava_renderer* rd_new            (const char**    paths,        const char* entry,
                                    const char**    requests,     const char* force_backend,
                                    struct rd_bind* bindings,     int         stdin_type,
                                    bool            auto_desktop, bool        verbose,
                                    bool            test_mode,    bool        check,
                                    struct glsl_define* defines,  struct glava_renderer* reuse);
/* rd_new with `reuse`, the running renderer, keeps its window and GL context when the new configuration would
   create the same window (backend, opacity, type, states, title, GL version, hints; the geometry may differ):
   reuse gives the window up, and rd_destroy(reuse) then frees only its GL objects. NULL, with nothing changed,
   when the window would differ: destroy reuse and call rd_new without it. */
/* --check: the number of shaders that failed to compile in rd_new */
int              rd_check_failures (struct glava_renderer*);
bool             rd_update         (struct glava_renderer*, float* lb, float* rb,
                                    size_t bsz, bool modified);
void             rd_destroy        (struct glava_renderer*);
/* A reload keeps the --pipe values and the `time` clock: save them before rd_destroy, give them to the new
   renderer (the values: same bindings) after rd_new. rd_restore_pipe frees the saved values; NULL is ignored. */
struct rd_pipe_state;
/* Requests sent as --pipe commands (`#request NAME ARGS`). They outlive the renderer: glava.c gives them to
   every rd_new after the -r requests, so a reload keeps them, as if they had been given with -r. One per
   request name, the last; each is the request's text without `#request` ("setgeometry 0 0 200 150"). */
struct rd_overrides {
    char** requests;
    size_t requests_sz;
    /* `#define NAME VALUE` commands, for the next reload: they replace the -D value of NAME, or add one.
       `#undef NAME` drops one */
    char** define_names;
    char** define_values;
    size_t defines_sz;
};
/* Where the renderer records the commands it applies; NULL (the default) applies them without keeping them.
   `applied` also gets the requests applied live, so it holds what the running renderer has: glava.c rolls the
   overrides back to it when a soft reload fails. */
void rd_set_overrides(struct glava_renderer*, struct rd_overrides*, struct rd_overrides* applied);
/* Whether a soft reload from this renderer (rd_new with it as reuse) failed to compile, and it still has its
   window; reading it clears it */
bool rd_reload_failed(struct glava_renderer*);
/* The settings given a word their module does not know, a line each, NULL-terminated; NULL for none */
const char* const* rd_unknown_words(struct glava_renderer*);

struct rd_pipe_state* rd_save_pipe (struct glava_renderer*);
void             rd_restore_pipe   (struct glava_renderer*, struct rd_pipe_state*);
void             rd_keep_motion    (struct glava_renderer* next, const struct glava_renderer* last);
void             rd_time           (struct glava_renderer*);
void*            rd_get_impl_window(struct glava_renderer*);
struct gl_wcb*   rd_get_wcb        (struct glava_renderer*);

/* gl_wcb - OpenGL Window Creation Backend interface */
struct gl_wcb {
    const char* name;
    void     (*init)           (void);
    void*    (*create_and_bind)(const char* name, const char* class,
                                const char* type, const char** states,
                                size_t states_sz,
                                int w, int h,
                                int x, int y,
                                int version_major, int version_minor,
                                bool clickthrough, bool offscreen);
    bool     (*should_close)   (void* ptr);
    bool     (*should_render)  (void* ptr);
    bool     (*bg_changed)     (void* ptr); /* the desktop background changed since the last call */
    bool     (*damaged)        (void* ptr); /* the window needs a redraw (exposed) since the last call */
    void     (*swap_buffers)   (void* ptr);
    void     (*raise)          (void* ptr);
    void     (*destroy)        (void* ptr);
    void     (*terminate)      (void);
    void     (*get_pos)        (void* ptr, int* x, int* y);
    bool     (*get_cursor)     (void* ptr, int* x, int* y); /* from the window's top left; false: on another screen */
    void     (*get_fbsize)     (void* ptr, int* w, int* h);
    void     (*set_geometry)   (void* ptr, int x, int y, int w, int h);
    void     (*set_placed)     (bool placed);  /* the user chose the position: the window manager should keep it */
    void     (*set_swap)       (int interval);
    void     (*set_floating)   (bool floating);
    void     (*set_decorated)  (bool decorated);
    void     (*set_focused)    (bool focused);
    void     (*set_maximized)  (bool maximized);
    void     (*set_transparent)(bool transparent);
    double   (*get_time)       (void* ptr);
    void     (*set_time)       (void* ptr, double time);
    void     (*set_visible)    (void* ptr, bool visible);
    void     (*set_title)      (void* ptr, const char* title);
    const char* (*get_environment) (void);
    #ifdef GLAVA_RDX11
    Display* (*get_x11_display)(void);
    Window   (*get_x11_window) (void* ptr);
    #else /* define placeholders to ensure equal struct size */
    void* _X11_DISPLAY_PLACEHOLDER;
    void* _X11_WINDOW_PLACEHOLDER;
    #endif
};

#define WCB_FUNC(F)                                 \
    .F = (typeof(((struct gl_wcb*) NULL)->F)) &F

#define WCB_ATTACH(B, N)                        \
    struct gl_wcb N = {                         \
        .name = B,                              \
        WCB_FUNC(init),                         \
        WCB_FUNC(create_and_bind),              \
        WCB_FUNC(should_close),                 \
        WCB_FUNC(should_render),                \
        WCB_FUNC(bg_changed),                   \
        WCB_FUNC(damaged),                      \
        WCB_FUNC(swap_buffers),                 \
        WCB_FUNC(raise),                        \
        WCB_FUNC(destroy),                      \
        WCB_FUNC(terminate),                    \
        WCB_FUNC(set_swap),                     \
        WCB_FUNC(get_pos),                      \
        WCB_FUNC(get_cursor),                   \
        WCB_FUNC(get_fbsize),                   \
        WCB_FUNC(set_geometry),                 \
        WCB_FUNC(set_placed),                   \
        WCB_FUNC(set_floating),                 \
        WCB_FUNC(set_decorated),                \
        WCB_FUNC(set_focused),                  \
        WCB_FUNC(set_maximized),                \
        WCB_FUNC(set_transparent),              \
        WCB_FUNC(set_time),                     \
        WCB_FUNC(get_time),                     \
        WCB_FUNC(set_visible),                  \
        WCB_FUNC(set_title),                    \
        WCB_FUNC(get_environment),              \
        WCB_FUNC(get_x11_display),              \
        WCB_FUNC(get_x11_window)                \
    }

#endif /* RENDER_H */

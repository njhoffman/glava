#include <stdlib.h>
#include <string.h>
#include <unistd.h> /* optind */
#include <setjmp.h>
#include <wordexp.h>
#include <obs/obs-module.h>
#include <obs/obs.h>
#include <obs/util/threading.h>
#include <obs/util/platform.h>

#include "../glava/glava.h"
#include "options.h"
#include <X11/Xlib.h>

#pragma GCC visibility push(default)
OBS_DECLARE_MODULE();
#pragma GCC visibility pop

static glava_handle handle;

/* GLava keeps its state for the process (the renderer handle, the audio thread, the abort hooks below), so it
   runs one source at a time: a second would take the first one's state */
static int instances = 0;

/* To access OBS's GL context and internal texture handles we need to define internal 
   OBS structures such that we can access these members. This is not API-stable, but
   these structure layouts rarely change. */

/* OBS INTERNAL DEFS */

typedef struct __GLXcontextRec* GLXContext;
typedef XID GLXPixmap;
typedef XID GLXDrawable;
typedef XID GLXPbuffer;

struct gl_platform_internal {
    Display *display;
    GLXContext context;
    GLXPbuffer pbuffer;
};

struct gs_device_internal {
    struct gl_platform_internal* plat;
    /* trailing members present */
};


struct gs_subsystem_internal {
    void*                      module;
    struct gs_device_internal* device;
    /* trailing members present */
};

struct gs_texture {
    struct gs_device_internal* device;
    int                        type;
    int                        format;
    int                        gl_format;
    int                        gl_target;
    int                        gl_internal_format;
    int                        gl_type;
    unsigned int               texture;
    uint32_t                   levels;
    bool                       is_dynamic;
    bool                       is_render_target;
    bool                       is_dummy;
    bool                       gen_mipmaps;
    void*                      cur_sampler;
    void*                      fbo;
};

struct gs_texture_2d_internal {
    struct gs_texture    base;
    uint32_t             width;
    uint32_t             height;
    /* trailing members present */
};

/* END OBS INTERNAL DEFS */

struct mod_state {
    obs_source_t* source;
    pthread_t     thread;
    bool          initialized;
    volatile bool stopped;     /* GLava ended on its own (an error, a refused option): nothing to terminate */
    gs_texture_t* gs_tex;
    unsigned int  old_tex;
    struct {
        char* opts;
        int w, h;
    } cfg;
};

static const char* get_name(void* _) {
    UNUSED_PARAMETER(_);
    return "GLava Direct Source";
}

static obs_properties_t* get_properties(void* _) {
    UNUSED_PARAMETER(_);

    obs_properties_t* props = obs_properties_create();
    // (obs_properties_t *props, const char *name, const char *description, int min, int max, int step)
    obs_properties_add_int (props, "width",   "Output width",  1, 65535, 1);
    obs_properties_add_int (props, "height",  "Output height", 1, 65535, 1);
    obs_properties_add_text(props, "options", "GLava options", OBS_TEXT_DEFAULT);

    return props;
}

static uint32_t get_width(void* data) {
    struct mod_state* s = (struct mod_state*) data;
    return (uint32_t) s->cfg.w;
}

static uint32_t get_height(void* data) {
    struct mod_state* s = (struct mod_state*) data;
    return (uint32_t) s->cfg.h;
}

/* GLava ends the process on an error (glava_abort) and after --help and the like (glava_return): inside OBS that
   would close OBS. On GLava's thread these return to work_thread instead, which ends the source. */
static jmp_buf          work_return;
static volatile bool    work_return_set = false;
static pthread_t        work_tid;
static void (*builtin_abort)(void);
static void (*builtin_return)(void);

__attribute__((noreturn)) static void plugin_abort(void) {
    if (work_return_set && pthread_equal(pthread_self(), work_tid)) {
        work_return_set = false;
        glava_stop_audio(); /* it writes into glava_entry's frame, which the longjmp leaves */
        longjmp(work_return, 1);
    }
    blog(LOG_ERROR, "GLava: a fatal error outside the source's thread (the audio input): OBS exits");
    builtin_abort();
    __builtin_unreachable();
}
__attribute__((noreturn)) static void plugin_return(void) {
    if (work_return_set && pthread_equal(pthread_self(), work_tid)) {
        work_return_set = false;
        glava_stop_audio();
        longjmp(work_return, 2);
    }
    builtin_return();
    __builtin_unreachable();
}

static void* work_thread(void* data) {
    struct mod_state* s = (struct mod_state*) data;
    wordexp_t we = { 0 };
    const char* opts = s->cfg.opts ? s->cfg.opts : "";
    /* WRDE_NOCMD: quotes and escapes work, $(...) and backquotes are refused, not run */
    int werr = wordexp(opts, &we, WRDE_NOCMD | WRDE_UNDEF);
    if (werr) {
        blog(LOG_ERROR, "GLava options: cannot split \"%s\" (%s)", opts,
             werr == WRDE_CMDSUB ? "command substitution is refused" :
             werr == WRDE_BADCHAR ? "an unquoted |, &, ;, <, >, (, ), { or }" :
             werr == WRDE_BADVAL ? "an undefined variable" :
             werr == WRDE_SYNTAX ? "unbalanced quotes" : "out of memory");
        if (werr == WRDE_NOSPACE) wordfree(&we);
        s->stopped = true;
        return NULL;
    }
    char why_not[256];
    if (!obs_options_allowed(we.we_wordv, we.we_wordc, why_not, sizeof(why_not))) {
        blog(LOG_ERROR, "GLava options: %s", why_not);
        wordfree(&we);
        s->stopped = true;
        return NULL;
    }
    char** argv = calloc(we.we_wordc + 2, sizeof(char*));
    if (!argv) {
        wordfree(&we);
        s->stopped = true;
        return NULL;
    }
    static char name[] = "glava";
    argv[0] = name;
    for (size_t t = 0; t < we.we_wordc; ++t) argv[t + 1] = we.we_wordv[t];

    /* getopt reads argv up to its NULL end; it keeps state between runs, so start it over */
    optind   = 0;
    work_tid = pthread_self();
    int why  = setjmp(work_return);
    if (why == 0) {
        work_return_set = true;
        glava_entry((int) we.we_wordc + 1, argv, &handle);
        work_return_set = false;
    } else {
        /* the renderer GLava was building is abandoned (leaked): its state is unknown */
        blog(LOG_ERROR, "GLava stopped: %s (see the messages above)",
             why == 1 ? "an error in its options or configuration" : "an option that only prints");
        __atomic_store_n(&handle, NULL, __ATOMIC_SEQ_CST);
        s->stopped = true;
    }
    free(argv);
    wordfree(&we);
    return NULL;
}

static void glava_join(void* data) {
    struct mod_state* s = (struct mod_state*) data;

    /* only a GLava that started: with none, glava_terminate would leave a terminate pending, which the next
       start's first frame takes */
    if (s->initialized) {
        if (!s->stopped)
            glava_terminate(&handle);
        if (pthread_join(s->thread, NULL)) {
            blog(LOG_ERROR, "Failed to join GLava thread");
            return;
        }
    }

    s->initialized = false;
    
    if (s->gs_tex != NULL) {
        obs_enter_graphics();
        /* restore old GL texture */
        ((struct gs_texture_2d_internal*) s->gs_tex)->base.texture = s->old_tex;
        gs_texture_destroy(s->gs_tex);
        s->gs_tex = NULL; /* inside the graphics section: video_render, which holds it, never sees a freed one */
        obs_leave_graphics();
    }
}

static void glava_start(void* data) {
    struct mod_state* s = (struct mod_state*) data;

    if (s->initialized) {
        blog(LOG_ERROR, "Already initialized GLava thread");
        return;
    }
    
    s->stopped = false;
    if (pthread_create(&s->thread, NULL, work_thread, s) != 0) {
        blog(LOG_ERROR, "Failed to create GLava thread");
        return;
    }
    
    s->initialized = true;
    
    /* Obtain GLava's texture handle */
    blog(LOG_INFO, "Waiting for GLava GL texture...");
    if (!glava_wait_until(&handle, &s->stopped)) {
        blog(LOG_ERROR, "GLava did not start: the source stays empty until its options change");
        return;
    }
    unsigned int g_tex = glava_tex(handle);
    glava_sizereq(handle, 0, 0, s->cfg.w, s->cfg.h);
    obs_enter_graphics();
    /* Create a new high-level texture object */
    s->gs_tex = gs_texture_create(s->cfg.w, s->cfg.h, GS_RGBA, 1, NULL, GS_DYNAMIC);
    /* Re-assign the internal GL texture for the object */
    s->old_tex = ((struct gs_texture_2d_internal*) s->gs_tex)->base.texture;
    ((struct gs_texture_2d_internal*) s->gs_tex)->base.texture = g_tex;
    obs_leave_graphics();
    blog(LOG_INFO, "GLava texture assigned");
}

static void destroy(void* data) {
    struct mod_state* s = (struct mod_state*) data;
    if (s) {
        glava_join(s);
        free(s->cfg.opts);
        bfree(s);
        __atomic_sub_fetch(&instances, 1, __ATOMIC_SEQ_CST);
    }
}

static void get_defaults(obs_data_t* settings) {
    obs_data_set_default_int(settings, "width",  512);
    obs_data_set_default_int(settings, "height", 256);
}

static void update(void* data, obs_data_t* settings) {
    struct mod_state* s = (struct mod_state*) data;

    /* a 0 size makes an empty texture: the source would never show */
    s->cfg.w = (int) obs_data_get_int(settings, "width");
    s->cfg.h = (int) obs_data_get_int(settings, "height");
    if (s->cfg.w < 1) s->cfg.w = 1;
    if (s->cfg.h < 1) s->cfg.h = 1;
    const char* opts = obs_data_get_string(settings, "options");
    bool opts_changed = s->cfg.opts == NULL || strcmp(opts, s->cfg.opts);
    if (s->cfg.opts != NULL) {
        free(s->cfg.opts);
    }
    s->cfg.opts = strdup(opts);

    if (opts_changed) {
        blog(LOG_INFO, "Updating GLava state");
        glava_join(s);
        glava_start(s);
    } else if (s->gs_tex != NULL && !s->stopped) { /* NULL: GLava did not start; stopped: it ended */
        glava_sizereq(handle, 0, 0, s->cfg.w, s->cfg.h);
        obs_enter_graphics(); /* video_render reads the size */
        ((struct gs_texture_2d_internal*) s->gs_tex)->width  = s->cfg.w;
        ((struct gs_texture_2d_internal*) s->gs_tex)->height = s->cfg.h;
        obs_leave_graphics();
    }
}

static void video_render(void* data, gs_effect_t* effect) {
    struct mod_state* s = (struct mod_state*) data;
    if (s->gs_tex == NULL)
        return;

    effect = obs_get_base_effect(OBS_EFFECT_DEFAULT);

    gs_eparam_t* img = gs_effect_get_param_by_name(effect, "image");
    gs_effect_set_texture(img, s->gs_tex);
    while (gs_effect_loop(effect, "Draw"))
        obs_source_draw(s->gs_tex, 0, 0, 0, 0, true);
}

static void* create(obs_data_t* settings, obs_source_t* source) {
    
    blog(LOG_INFO, "Initializing GLava OBS Plugin...");
    
    if (__atomic_fetch_add(&instances, 1, __ATOMIC_SEQ_CST) > 0) {
        __atomic_sub_fetch(&instances, 1, __ATOMIC_SEQ_CST);
        blog(LOG_ERROR, "GLava: one GLava source at a time (GLava's state is the process's): "
             "remove the other GLava source first");
        return NULL;
    }
    
    struct mod_state* s = bzalloc(sizeof(struct mod_state));
    s->source      = source;
    s->cfg         = (typeof(s->cfg)) { .w = 512, .h = 256, .opts = NULL };
    s->gs_tex      = NULL;
    s->initialized = false;
    
    struct obs_video_info ovi;
    if (!obs_get_video_info(&ovi)) {
        blog(LOG_ERROR, "Failed to obtain `obs_video_info`");
        bfree(s);
        __atomic_sub_fetch(&instances, 1, __ATOMIC_SEQ_CST);
        return NULL;
    }
    
    if (strncmp(ovi.graphics_module, "libobs-opengl", 13) != 0) {
        blog(LOG_ERROR, "No GLX rendering context present");
        bfree(s);
        __atomic_sub_fetch(&instances, 1, __ATOMIC_SEQ_CST);
        return NULL;
    }
    
    obs_enter_graphics();
    struct gs_subsystem_internal* sub = (struct gs_subsystem_internal*) gs_get_context();
    glava_assign_external_ctx(sub->device->plat->context);
    obs_leave_graphics();
    
    update(s, settings);
    return s;
}

static struct obs_source_info glava_src = {
    .id             = "glava",
    .type           = OBS_SOURCE_TYPE_INPUT,
    .output_flags   = OBS_SOURCE_VIDEO | OBS_SOURCE_CUSTOM_DRAW | OBS_SOURCE_DO_NOT_DUPLICATE,
    .get_name       = get_name,
    .create         = create,
    .destroy        = destroy,
    .update         = update,
    .video_render   = video_render,
    .get_width      = get_width,
    .get_height     = get_height,
    .get_properties = get_properties,
    .get_defaults   = get_defaults
};

__attribute__((visibility("default"))) bool obs_module_load(void) {
    /* GLava's exits end the source, not OBS (plugin_abort) */
    builtin_abort  = glava_abort;
    builtin_return = glava_return;
    glava_abort    = plugin_abort;
    glava_return   = plugin_return;
    obs_register_source(&glava_src);
    return true;
}

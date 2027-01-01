#include <stdlib.h>
#include <ctype.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdbool.h>
#include <string.h>
#include <errno.h>
#include <dirent.h>
#include <math.h>
#include <time.h>
#include <pthread.h>
#include <limits.h>

#include <sys/ioctl.h>
#include <sys/mman.h>
#include <sys/types.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <unistd.h>

#include "glad.h"

#include "render.h"
#include "xwin.h"
#include "glsl_ext.h"
#include "status.h"
#include "watch.h"
#include "glsl_version.h"
#include "glsl_words.h"
#include "cli_info.h"
#include "bands.h"
#include "fifo.h"

typeof(bind_types) bind_types = {
    [STDIN_TYPE_NONE]  = { .n = "NONE",  .i = STDIN_TYPE_NONE  },
    [STDIN_TYPE_INT]   = { .n = "int",   .i = STDIN_TYPE_INT   },
    [STDIN_TYPE_FLOAT] = { .n = "float", .i = STDIN_TYPE_FLOAT },
    [STDIN_TYPE_BOOL]  = { .n = "bool",  .i = STDIN_TYPE_BOOL  },
    [STDIN_TYPE_VEC2]  = { .n = "vec2",  .i = STDIN_TYPE_VEC2  },
    [STDIN_TYPE_VEC3]  = { .n = "vec3",  .i = STDIN_TYPE_VEC3  },
    [STDIN_TYPE_VEC4]  = { .n = "vec4",  .i = STDIN_TYPE_VEC4  },
    {}
};

/* The following macros are some black magic that allow the use of
   by-reference C closures in both Clang and GCC. Their behaviour
   differs slightly so please read up on both nested GCC functions
   and Clang blocks if you are going to use these. */

#if defined(__clang__)
#define MUTABLE __block
#define INLINE(t, x) MUTABLE __auto_type x = ^t
#else
#define MUTABLE
#define INLINE(t, x) t x
#endif

#if defined(__clang__)
static void* block_storage;
#define RHANDLER(name, args, ...)                                       \
    ({ block_storage = ^(const char* name, void** args) __VA_ARGS__; \
        (typeof(^(const char* name, void** args) __VA_ARGS__)) block_storage; })
#define CLOSURE(ret, ...) ({ block_storage = ^ret __VA_ARGS__; \
            (typeof(^ret __VA_ARGS__)) block_storage; })
#elif defined(__GNUC__) || defined(__GNUG__)
#define RHANDLER(name, args, ...)                                       \
    ({ void _handler(const char* name, void** args) __VA_ARGS__ _handler; })
#define CLOSURE(ret, ...) ({ ret _handler __VA_ARGS__; _handler; })
#else
#error "no nested function/block syntax available"
#endif

#define TWOPI 6.28318530718
#define PI 3.14159265359
#define swap(a, b) do { __auto_type tmp = a; a = b; b = tmp; } while (0)

#define IB_START_LEFT 0
#define IB_END_LEFT 1
#define IB_START_RIGHT 2
#define IB_END_RIGHT 3
#define IB_WORK_LEFT 4
#define IB_WORK_RIGHT 5

/* Only a single vertex shader is needed, since all rendering
   is done in the fragment shader over a fullscreen quad */
#define VERTEX_SHADER_SRC                                               \
    "layout(location = 0) in vec3 pos; void main() { gl_Position = vec4(pos.x, pos.y, 0.0F, 1.0F); }"

/* Should be defined from meson */
#ifndef GLAVA_RESOURCE_PATH
#define GLAVA_RESOURCE_PATH "../resources/"
#endif

bool glad_instantiated = false;
struct gl_wcb* wcbs[2] = {};
static size_t wcbs_idx = 0;

static inline void register_wcb(struct gl_wcb* wcb) { wcbs[wcbs_idx++] = wcb; }

#define DECL_WCB(N)                             \
    do {                                        \
        extern struct gl_wcb N;                 \
        register_wcb(&N);                       \
    } while (0)

/* GLSL bind source */
 
struct gl_bind_src {
    const char* name;
    int type;
    int src_type;
};

/* Function that can be applied to uniform binds */

struct gl_transform {
    const char* name;
    int type;
    void (*apply)(struct gl_data*, void**, void* data);
    bool opt; /* true if the transform is a post-FFT transformation */
};

/* Data for sampler1D */

struct gl_sampler_data {
    float* buf;
    size_t sz;
};

/* Per-bind data containing the framebuffer and 1D texture to render
   for smoothing or averaging output */

struct sm_fb {
    GLuint fbo, tex;
};

/* Per-bind data containing the framebuffer and textures gravity output.
   There are multiple output framebuffers for GLSL frame averaging */
struct gr_fb {
    struct sm_fb* out;
    size_t out_sz;
    size_t out_idx;
};

/* GLSL uniform bind */

struct gl_bind {
    const char* name;
    GLuint uniform;
    int type;
    int src_type;
    void (**transformations)(struct gl_data*, void**, void* data);
    size_t t_sz;
    struct sm_fb sm, av, gr_store;
    struct gr_fb gr;
    bool optimize_fft;
    bool drawn;        /* its textures hold the newest audio ... */
    bool interpolated; /* ... or a step towards it, which the next frame moves on from */
    size_t t_base; /* its transforms' first slot in gl_data's t_data */
};

/* GL screen framebuffer object */

struct gl_sfbo {
    GLuint fbo, tex, shader, stdin_uniform;
    bool indirect, nativeonly;
    bool keeps_last;           /* the stage reads its own last frame (`#request uniform "last"`) */
    GLuint last_fbo, last_tex; /* that frame, for a stage that keeps it */
    bool draws_half;           /* the stage is drawn at half the size first (`#request uniform "half"`) */
    GLuint half_fbo, half_tex; /* that picture, half_w x half_h */
    int half_w, half_h;
    GLint half_uniform;        /* _HALF_PASS: true while it is drawn */
    const char* name;
    struct gl_bind* binds;
    GLint rate_uniform; /* _audio_rate (util/smooth.glsl), -1 when the stage does not use it */
    GLuint* pipe_uniforms;
    GLuint* pipe_set_uniforms; /* _SET_name: true once the binding has a value (until then its default applies) */
    size_t binds_sz;
};

/* Image textures for image load/store (GL 4.2): window-sized, shared by every stage of the module, zeroed when
   made and when the window is resized. A `#request image NAME FORMAT` gets a unit glava picks (set on the uniform
   NAME in each stage); a `layout(binding = N, FORMAT) uniform ...image2D` declaration gets unit N. */
struct image_format {
    const char* name;
    GLenum internal, format, type;
    size_t texel; /* bytes */
};
static const struct image_format image_formats[] = {
    { "rgba32f",  GL_RGBA32F,  GL_RGBA,         GL_FLOAT,         16 },
    { "rgba16f",  GL_RGBA16F,  GL_RGBA,         GL_FLOAT,         16 },
    { "rg32f",    GL_RG32F,    GL_RG,           GL_FLOAT,         8  },
    { "rg16f",    GL_RG16F,    GL_RG,           GL_FLOAT,         8  },
    { "r32f",     GL_R32F,     GL_RED,          GL_FLOAT,         4  },
    { "r16f",     GL_R16F,     GL_RED,          GL_FLOAT,         4  },
    { "rgba8",    GL_RGBA8,    GL_RGBA,         GL_UNSIGNED_BYTE, 4  },
    { "r8",       GL_R8,       GL_RED,          GL_UNSIGNED_BYTE, 1  },
    { "rgba32ui", GL_RGBA32UI, GL_RGBA_INTEGER, GL_UNSIGNED_INT,  16 },
    { "rg32ui",   GL_RG32UI,   GL_RG_INTEGER,   GL_UNSIGNED_INT,  8  },
    { "r32ui",    GL_R32UI,    GL_RED_INTEGER,  GL_UNSIGNED_INT,  4  },
    { "rgba8ui",  GL_RGBA8UI,  GL_RGBA_INTEGER, GL_UNSIGNED_BYTE, 4  },
    { "rgba32i",  GL_RGBA32I,  GL_RGBA_INTEGER, GL_INT,           16 },
    { "rg32i",    GL_RG32I,    GL_RG_INTEGER,   GL_INT,           8  },
    { "r32i",     GL_R32I,     GL_RED_INTEGER,  GL_INT,           4  },
    { "rgba8i",   GL_RGBA8I,   GL_RGBA_INTEGER, GL_BYTE,          4  },
};
#define IMAGE_FORMATS "rgba32f rgba16f rg32f rg16f r32f r16f rgba8 r8 rgba32ui rg32ui r32ui rgba8ui rgba32i rg32i " \
                      "r32i rgba8i"

struct gl_image {
    char* name;  /* the uniform a #request image names; NULL for one a layout(binding) declares */
    int   unit;  /* the image unit; -1 until rd_new picks one (#request image) */
    const struct image_format* fmt;
    GLuint tex;
    int   w, h;
};

/* data for screen-space overlay (quad) */

struct overlay_data {
    GLuint vbuf, vao;
};

struct gl_data {
    struct gl_sfbo* stages;
    struct overlay_data overlay;
    GLuint audio_tex_r, audio_tex_l, bg_tex, sm_prog, av_prog, gr_prog, p_prog;
    size_t stages_sz, bufscale, avg_frames;
    float* scaled;      /* setbufscale's averaged left then right buffers, scaled_sz floats each (on the heap: */
    size_t scaled_sz;   /* up to 2 MiB each, too much for the stack of a thread inside another program) */
    size_t scaled_n;    /* the samples a channel the scaled buffers hold now (0: not built) */
    void* w;
    struct gl_wcb* wcb;
    int lww, lwh, lwx, lwy; /* last window dimensions */
    int rate;               /* framerate */
    double tcounter;
    double upkeep_last;   /* window_upkeep's last run, seconds on the monotonic clock (0: never) */
    float time, timecycle, cycles; /* cycles: how many times time has wrapped */
    double time_start; /* monotonic seconds at the first frame, 0 before it */
    bool wants_bands;  /* a stage binds bass, mid, high or beat */
    GLuint wave_tex[2]; /* the wave_l and wave_r uniforms (0: no linked stage reads one) */
    bool wave_ready;    /* wave_tex holds samples */
    bool background_piped; /* clear_color came from --pipe=background (kept across reloads) */
    struct rd_overrides* applied; /* the overrides the running renderer has: its own, and live requests since */
    const char** paths;    /* the shader search path rd_new was given (the caller's, it outlives the renderer) */
    bool reload_failed;    /* a soft reload from this renderer failed to compile: it keeps running (rd_reload_failed) */
    double bands_last; /* monotonic seconds at the last band update, 0 before it */
    struct bands bands;
    int fcounter, ucounter, kcounter;
    bool print_fps, avg_window, interpolate, interpolate_glsl, force_geometry,
        force_raised, copy_desktop, smooth_pass, premultiply_alpha,
        clickthrough, mirror_input, accel_fft;
    int check_fullscreen; /* FULLSCREEN_* (xwin.h) */
    void** t_data;
    size_t t_count;
    struct gl_bind* audio_owner[2]; /* the binding whose transforms audio_l and audio_r get, in every stage (audio_owners) */
    float gravity_step, target_spu, fr, ur, smooth_distance, smooth_ratio,
        smooth_factor, fft_scale, fft_cutoff;
    struct {
        float r, g, b, a;
    } clear_color;
    float* interpolate_buf[6];
    int geometry[4];   /* the window's position and size on the screen, as last placed */
    /* setgeometry as given: pixels or percentages (of the monitor's or the screen's width for X and WIDTH,
       height for Y and HEIGHT), from the monitor's corner when setmonitor names one */
    struct geom_value { float v; bool pct; } geometry_spec[4];
    bool placed;            /* the user chose the geometry: it is not the one rc.glsl ships */
    char* monitor;          /* setmonitor: an output name, "primary" or an index; NULL for the whole screen */
    bool verbose;           /* -v: report where the window goes */
    bool desktop_type;      /* setxwintype "desktop": kept above a desktop shell's own desktop window */
    bool monitor_missing;   /* it was not found: warned once, until it is back */
    int stdin_type;
    struct rd_bind* binds;
    struct glsl_define* defines; /* --define overrides, NULL-terminated, or NULL */
    char** unknown_words; /* the warnings of unknown_word, NULL-terminated, or NULL */
    char** pinned;               /* names of the set* requests given with -r, NULL-terminated, or NULL */
    struct rd_overrides* overrides; /* where --pipe commands are kept across reloads (glava.c's), or NULL */
    struct request_spec { const char* name; const char* fmt; }* request_specs; /* rd_new's requests, for --pipe */
    char* wincfg;      /* the window-defining settings it was made with (rd_new's reuse compares them) */
    size_t wincfg_len;
    bool wincfg_done;  /* the window exists: requests no longer shape it */
    bool wait_compositor; /* "xroot" stands in for "native" until a compositor starts (compositor_started) */
    struct timespec compositor_checked;
    bool given_away;   /* the window and context went to the next renderer (a soft reload) */
    bool idle_hide;     /* setidlehide: while idle show only the background color */
    int  ref_height;    /* setreference: the window height module sizes are written for; 0 for pixels */
    bool idle_cleared;  /* the window shows the cleared frame */
    bool audio_new;     /* audio came since the last frame drawn (not every update is: idle, hidden) */
    bool bg_stale;      /* the wallpaper changed since bg_tex was copied */
    int  idle_geom[4];  /* the window's size and position when it was cleared */
    /* the newest --pipe value per binding (the last slot is STDIN), uploaded to every stage */
    struct pipe_value {
        bool dirty;
        int  type;
        union {
            bool  b;
            int   i;
            float f[4];
        } v;
    }* pipe_values;
    size_t pipe_values_sz;
    GLuint bg_prog, bg_utex, bg_screen;
    bool bg_setup;
    GLint sm_urate;
    GLuint sm_utex, sm_usz, sm_uw,
        gr_utex, gr_udiff,
        p_utex;
    GLuint* av_utex;
    bool test_mode;
    int  check_failures; /* --check or a soft reload: shaders that failed to compile (-1: abort instead) */
    struct gl_sfbo off_sfbo;
    struct gl_image* images; /* image load/store textures (#request image, layout(binding) declarations) */
    /* window() for the FFT and the average's weights for the sizes in use, computed once rather than a cos() per sample per frame;
       doubles, so the products are what the macros gave */
    double* fft_window;  size_t fft_window_sz;
    double* avg_weights; size_t avg_weights_sz;
    size_t images_sz;
    #ifdef GLAVA_DEBUG
    struct {
        float r, g, b, a;
    } test_eval_color;
    bool debug_verbose;
    bool assigned_debug_cb;
    #endif
};

/* A shader failed to compile (the error is printed): abort, or count it for --check */
static void shader_failed(struct gl_data* gl) {
    if (gl->check_failures < 0)
        glava_config_abort();
    ++gl->check_failures;
}

int rd_check_failures(struct glava_renderer* r) { return r->gl->check_failures; }

static const struct image_format* image_format_named(const char* name, size_t len) {
    for (size_t t = 0; t < sizeof(image_formats) / sizeof(*image_formats); ++t)
        if (strlen(image_formats[t].name) == len && !strncmp(image_formats[t].name, name, len))
            return &image_formats[t];
    return NULL;
}

/* `#request image NAME FORMAT` (name set) or a layout(binding = unit, FORMAT) declaration (name NULL): one image
   per name, and per declared unit; the same one again must have the same format */
static void image_add(struct gl_data* gl, const char* name, int unit, const struct image_format* fmt,
                      const char* where) {
    for (size_t t = 0; t < gl->images_sz; ++t) {
        struct gl_image* im = &gl->images[t];
        bool same = name ? (im->name && !strcmp(im->name, name)) : (!im->name && im->unit == unit);
        if (!same) continue;
        if (im->fmt != fmt) {
            if (name)
                status_config_error("%s: #request image %s %s: already requested as %s", where, name,
                                    fmt->name, im->fmt->name);
            else
                status_config_error("%s: image unit %d declared as %s, and elsewhere as %s", where, unit,
                                    fmt->name, im->fmt->name);
            glava_config_abort();
        }
        return;
    }
    gl->images = realloc(gl->images, sizeof(*gl->images) * (gl->images_sz + 1));
    gl->images[gl->images_sz++] = (struct gl_image) {
        .name = name ? strdup(name) : NULL, .unit = unit, .fmt = fmt
    };
}

/* Find `layout(binding = N, FORMAT) ... uniform ... [iu]image2D NAME;` declarations in a stage's source (comments
   skipped), so a module written for an image unit runs without a request. `version` is the GLSL version the
   stage compiles with: image load/store needs 420. */
static void images_scan(struct gl_data* gl, const char* src, size_t len, int version, const char* path) {
    size_t i = 0;
    while (i < len) {
        if (src[i] == '/' && i + 1 < len && src[i + 1] == '/') {
            while (i < len && src[i] != '\n') ++i;
            continue;
        }
        if (src[i] == '/' && i + 1 < len && src[i + 1] == '*') {
            for (i += 2; i + 1 < len && !(src[i] == '*' && src[i + 1] == '/'); ++i);
            i += 2;
            continue;
        }
        bool word_start = i == 0 || !(isalnum((unsigned char) src[i - 1]) || src[i - 1] == '_');
        if (!word_start || len - i < 6 || strncmp(src + i, "layout", 6)
            || (i + 6 < len && (isalnum((unsigned char) src[i + 6]) || src[i + 6] == '_'))) {
            ++i;
            continue;
        }
        size_t j = i + 6;
        while (j < len && isspace((unsigned char) src[j])) ++j;
        if (j >= len || src[j] != '(') { i = j; continue; }
        size_t open = ++j;
        while (j < len && src[j] != ')') ++j;
        if (j >= len) return;
        size_t close = j;
        /* the layout's items: binding = N, and a format */
        int unit = -1;
        const struct image_format* fmt = NULL;
        for (size_t k = open; k < close; ) {
            while (k < close && (isspace((unsigned char) src[k]) || src[k] == ',')) ++k;
            size_t w = k;
            while (k < close && (isalnum((unsigned char) src[k]) || src[k] == '_')) ++k;
            size_t wl = k - w;
            if (wl == 7 && !strncmp(src + w, "binding", 7)) {
                while (k < close && (isspace((unsigned char) src[k]) || src[k] == '=')) ++k;
                unit = (int) strtol(src + k, NULL, 10);
            } else if (wl && image_format_named(src + w, wl)) {
                fmt = image_format_named(src + w, wl);
            }
            while (k < close && src[k] != ',') ++k;
        }
        /* the declaration after it, to its `;` */
        bool is_uniform = false, is_image = false;
        for (j = close + 1; j < len && src[j] != ';' && src[j] != '{' && src[j] != '('; ) {
            while (j < len && isspace((unsigned char) src[j])) ++j;
            size_t w = j;
            while (j < len && (isalnum((unsigned char) src[j]) || src[j] == '_')) ++j;
            size_t wl = j - w;
            if (!wl) { if (j < len && src[j] != ';' && src[j] != '{' && src[j] != '(') ++j; continue; }
            if (wl == 7 && !strncmp(src + w, "uniform", 7)) is_uniform = true;
            if ((wl == 7 && !strncmp(src + w, "image2D", 7))
                || (wl == 8 && (!strncmp(src + w, "iimage2D", 8) || !strncmp(src + w, "uimage2D", 8))))
                is_image = true;
        }
        i = j;
        if (!is_uniform || !is_image || unit < 0 || !fmt)
            continue; /* not an image, or one a #request image gives its unit */
        if (version < 420)
            fprintf(stderr, "%s: image load/store needs GLSL 4.20 and OpenGL 4.2: set `#request setversion 4 2` "
                    "and `#request setshaderversion 420` (or later) in rc.glsl\n", path);
        image_add(gl, NULL, unit, fmt, path);
    }
}

/* Make (or remake, for a new size) every image, zeroed, and bind it to its unit */
static void images_resize(struct gl_data* gl, int w, int h) {
    glPixelStorei(GL_UNPACK_ALIGNMENT, 1);
    for (size_t t = 0; t < gl->images_sz; ++t) {
        struct gl_image* im = &gl->images[t];
        if (im->tex && im->w == w && im->h == h) continue;
        if (im->tex) glDeleteTextures(1, &im->tex);
        void* zero = calloc((size_t) w * (size_t) h, im->fmt->texel);
        glGenTextures(1, &im->tex);
        glBindTexture(GL_TEXTURE_2D, im->tex);
        glTexStorage2D(GL_TEXTURE_2D, 1, im->fmt->internal, w, h);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_NEAREST);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_NEAREST);
        glTexSubImage2D(GL_TEXTURE_2D, 0, 0, 0, w, h, im->fmt->format, im->fmt->type, zero);
        free(zero);
        im->w = w;
        im->h = h;
    }
    glPixelStorei(GL_UNPACK_ALIGNMENT, 4);
    glBindTexture(GL_TEXTURE_2D, 0);
}

/* Bind every image to its unit: once a frame, since a soft reload's renderer shares the context */
static void images_bind(struct gl_data* gl) {
    for (size_t t = 0; t < gl->images_sz; ++t) {
        struct gl_image* im = &gl->images[t];
        glBindImageTexture((GLuint) im->unit, im->tex, 0, GL_FALSE, 0, GL_READ_WRITE, im->fmt->internal);
    }
}

/* Once every stage is compiled: give each #request image a free unit (from the top, below the units layout
   declarations take), set its uniform in each stage, and make the images */
static void images_setup(struct gl_data* gl, struct gl_sfbo* stages, size_t stages_sz, int w, int h) {
    if (!GLAD_GL_VERSION_4_2) {
        status_config_error("This module uses image textures (image load/store), which need OpenGL 4.2: "
                            "set `#request setversion 4 2` and `#request setshaderversion 420` (or later)");
        glava_config_abort();
    }
    GLint max = 0;
    glGetIntegerv(GL_MAX_IMAGE_UNITS, &max);
    for (size_t t = 0; t < gl->images_sz; ++t) {
        struct gl_image* im = &gl->images[t];
        if (im->unit >= max) {
            status_config_error("image unit %d is out of range: this GL has %d (0 to %d)", im->unit, max, max - 1);
            glava_config_abort();
        }
    }
    for (size_t t = 0; t < gl->images_sz; ++t) {
        struct gl_image* im = &gl->images[t];
        if (im->unit >= 0) continue;
        for (int u = max - 1; u >= 0 && im->unit < 0; --u) {
            bool taken = false;
            for (size_t o = 0; o < gl->images_sz; ++o)
                taken |= gl->images[o].unit == u;
            if (!taken) im->unit = u;
        }
        if (im->unit < 0) {
            status_config_error("#request image %s: all %d image units are taken", im->name, max);
            glava_config_abort();
        }
        for (size_t s = 0; s < stages_sz; ++s) {
            if (!stages[s].shader) continue;
            GLint loc = glGetUniformLocation(stages[s].shader, im->name);
            if (loc < 0) continue;
            glUseProgram(stages[s].shader);
            glUniform1i(loc, im->unit);
        }
    }
    glUseProgram(0);
    images_resize(gl, w, h);
    images_bind(gl);
}

const char* const* rd_unknown_words(struct glava_renderer* r) {
    return (const char* const*) r->gl->unknown_words;
}

static void free_words(struct gl_data* gl) {
    for (size_t t = 0; gl->unknown_words && gl->unknown_words[t]; ++t)
        free(gl->unknown_words[t]);
    free(gl->unknown_words);
    gl->unknown_words = NULL;
}

/* A module setting whose value is a word nothing defines (glsl_words.h): warn, once however many stages test it */
static void unknown_word(void* data, const char* name, const char* word, const char* meant) {
    struct gl_data* gl = data;
    char say[256];
    size_t n = 0;
    snprintf(say, sizeof(say), "setting %s: unknown word %s, which acts as 0%s%s%s", name, word,
             meant ? " (did you mean " : "", meant ? meant : "", meant ? "?)" : "");
    for (; gl->unknown_words && gl->unknown_words[n]; ++n)
        if (!strcmp(gl->unknown_words[n], say))
            return;
    gl->unknown_words = realloc(gl->unknown_words, (n + 2) * sizeof(char*));
    gl->unknown_words[n]     = strdup(say);
    gl->unknown_words[n + 1] = NULL;
    fprintf(stderr, "WARNING: %s; `glava --list=defines -m MODULE` lists the settings and their words\n", say);
}

bool rd_reload_failed(struct glava_renderer* r) {
    bool failed = r->gl->reload_failed;
    r->gl->reload_failed = false;
    return failed;
}

bool rd_get_test_mode(struct glava_renderer* r) {
    struct gl_data* gl = r->gl;
    return gl->test_mode;
}

/* load shader file */
/* The location at the start of a line of a GLSL compiler's log: Mesa writes `0:12(5): error: ...`, NVIDIA
   `0(12) : error C1008: ...` (source string, line). Sets `*src` and `*ln` (-1 and 0 when there is none) and returns
   where the message starts, past the location. */
static size_t glsl_log_location(const char* s, size_t n, int* src, int* ln) {
    size_t i = 0, start;
    *src = -1;
    *ln  = 0;
    #define digits(v) for (v = 0, start = i; i < n && s[i] >= '0' && s[i] <= '9'; ++i) v = v * 10 + (s[i] - '0')
    int a, b, c;
    digits(a);
    if (i == start) return 0;
    if (i < n && s[i] == ':') {        /* Mesa: src:line(col): */
        ++i;
        digits(b);
        if (i == start) return 0;
        if (i < n && s[i] == '(') { ++i; digits(c); if (i < n && s[i] == ')') ++i; }
    } else if (i < n && s[i] == '(') { /* NVIDIA: src(line) : */
        ++i;
        digits(b);
        if (i == start || i >= n || s[i] != ')') return 0;
        ++i;
    } else return 0;
    #undef digits
    (void) c;
    while (i < n && s[i] == ' ') ++i;
    if (i < n && s[i] == ':') ++i;
    while (i < n && s[i] == ' ') ++i;
    *src = a;
    *ln  = b;
    return i;
}

static GLuint shaderload(const char*             rpath,
                         GLenum                  type,
                         const char*             shader,
                         const char*             config,
                         const char*             defaults,
                         struct request_handler* handlers,
                         int                     shader_version,
                         bool                    raw,
                         bool*                   skipped,
                         struct gl_data*         gl) {

    size_t s_len = strlen(shader);

    /* Path buffer for error message mapping */
    char path[raw ? 2 : strlen(rpath) + s_len + 2];
    if (raw) {
        path[0] = '*';
        path[1] = '\0';
    }
    int fd = -1;
    if (!raw) {
        snprintf(path, sizeof(path) / sizeof(char), "%s/%s", shader, rpath);
        watch_note(path);
        fd = open(path, O_RDONLY);
        if (fd == -1) {
            fprintf(stderr, "failed to load shader '%s': %s\n", path, strerror(errno));
            return 0;
        }
    }
    
    size_t map_len = 0;
    const GLchar* map = raw ? shader : ext_map_file(fd, &map_len);
    if (!raw) {
        int err = errno;
        close(fd); /* the mapping stays valid */
        if (!map) {
            fprintf(stderr, "failed to load shader '%s': %s\n", path, strerror(err));
            return 0;
        }
    }
    
    GLint max_uniforms;
    glGetIntegerv(GL_MAX_FRAGMENT_UNIFORM_COMPONENTS, &max_uniforms);

    char* bind_header = malloc(1);
    bind_header[0] = '\0';
    size_t bh_idx = 0;

    /* _SET_name selects between the piped value and the binding's default (glsl_ext.c) */
    const char* fmt = "uniform %s _IN_%s;\nuniform bool _SET_%s;\n";

    /* Construct pipe binding header (containing uniforms) */
    for (struct rd_bind* bd = gl->binds; bd->name != NULL; ++bd) {
        const char* id = PIPE_IDENT(bd->name);
        size_t inc = snprintf(NULL, 0, fmt, bd->stype, id, id);
        bind_header = realloc(bind_header, bh_idx + inc + 1);
        snprintf(bind_header + bh_idx, inc + 1, fmt, bd->stype, id, id);
        bh_idx += inc;
    }
    
    /* Append to header entries with a #define for each `#expand` control */
    MUTABLE char* efmt_header = malloc(1);
    MUTABLE size_t efmt_idx = 0;
    INLINE(void, append_efmt)(const char* n, size_t v) {
        size_t inc = snprintf(NULL, 0, "#define %s %d\n", n, (int) v);
        efmt_header = realloc(efmt_header, efmt_idx + inc + 1);
        snprintf(efmt_header + efmt_idx, inc + 1, "#define %s %d\n", n, (int) v);
        efmt_idx += inc;
    };
    
    /* Create `#expand` header entry, using the above closure */
    #define EBIND(n, v)                                                 \
        ({                                                              \
            struct glsl_ext_efunc ret =                                 \
                { .name = n, .call = CLOSURE(size_t, (void) { return v; })}; \
            append_efmt(n, v);                                          \
            ret;                                                        \
        })
    
    struct glsl_ext_efunc efuncs[] = {
        EBIND("_AVG_FRAMES",         gl->avg_frames               ),
        EBIND("_AVG_WINDOW",         (int) gl->avg_window         ),
        EBIND("_USE_ALPHA",          1                            ),
        EBIND("_PREMULTIPLY_ALPHA",  gl->premultiply_alpha ? 1 : 0),
        EBIND("_CHANNELS",           gl->mirror_input ? 1 : 2     ),
        EBIND("_UNIFORM_LIMIT",      (int) max_uniforms           ),
        EBIND("_PRE_SMOOTHED_AUDIO", gl->smooth_pass ? 1 : 0      ),
        { .name = NULL }
    };
    #undef EBIND

    size_t pad = bh_idx + efmt_idx;
    
    struct glsl_ext ext = {
        .source     = raw ? NULL : map,
        .source_len = raw ? 0 : map_len,
        .cd         = shader,
        .cfd        = config,
        .dd         = defaults,
        .handlers   = handlers,
        .processed  = (char*) (raw ? shader : NULL),
        .p_len      = raw ? s_len : 0,
        .binds      = gl->binds,
        .efuncs     = efuncs,
        .defines    = gl->defines,
        .pinned     = (const char* const*) gl->pinned,
        .path       = raw ? NULL : path
    };

    /* If this is raw input, skip processing. A configuration error in it during a soft reload: free the headers,
       what `ext` holds and the mapping, then pass the jump on */
    if (!raw) {
        jmp_buf recover;
        jmp_buf* outer = glava_config_recover_get();
        if (outer) {
            if (setjmp(recover)) {
                ext_free(&ext);
                free(bind_header);
                free(efmt_header);
                ext_unmap_file(map, map_len);
                glava_config_rethrow(outer);
            }
            glava_config_recover(&recover);
        }
        ext_process(&ext, rpath);
        if (outer)
            glava_config_recover(outer);
    }

    /* A module may declare its own #version (upstream #261). The header below has to come first, so the
       module's line is blanked and the header uses the higher version, with the module's profile. */
    char profile[16] = "";
    int version = (int) shader_version;
    if (!raw) {
        int own = glsl_take_version(ext.processed, ext.p_len, profile, sizeof(profile));
        if (own > version) version = own;
        if (type == GL_FRAGMENT_SHADER)
            images_scan(gl, ext.processed, ext.p_len, version, path);
    }

    /* Format GLSL header with defines, pipe bindings, and expand constants. */
    static const GLchar* header_fmt =
        "#version %d%s%s\n"
        "#define _SMOOTH_FACTOR %.6f\n"
        "#define USE_STDIN %d\n"
        "#if USE_STDIN == 1\n"
        "uniform %s STDIN;\n"
        "#endif\n" "%s\n" "%s" "%s";

    /* PX(v): a size in pixels for a window `setreference` tall, scaled to this window's height
       (the `screen` uniform where it is used); without a reference, plain pixels */
    char px[96];
    if (gl->ref_height > 0)
        snprintf(px, sizeof(px), "#define PX(v) (float(v) * float(screen.y) / %d.0)\n", gl->ref_height);
    else
        snprintf(px, sizeof(px), "#define PX(v) (float(v))\n");
    
    size_t blen = strlen(header_fmt) + 32 + sizeof(profile) + sizeof(px) + pad;
    GLchar* buf = malloc((blen * sizeof(GLchar)) + ext.p_len);
    int written = snprintf(buf, blen, header_fmt, version, profile[0] ? " " : "", profile,
                           (double) gl->smooth_factor, gl->stdin_type != STDIN_TYPE_NONE,
                           bind_types[gl->stdin_type].n, bind_header, efmt_header, px);
    free(bind_header);
    free(efmt_header);
    if (written < 0) {
        fprintf(stderr, "snprintf() encoding error while prepending header to shader '%s'\n", path);
        return 0;
    }
    memcpy(buf + written, ext.processed, ext.p_len);
    if (!raw) {
        ext_unmap_file(map, map_len);
        glsl_unknown_words(buf, written + ext.p_len, unknown_word, gl);
    }
    
    /* errors left by earlier calls (a --check run goes on past a failed program) are not this shader's */
    while (glGetError() != GL_NO_ERROR);
    GLuint s = glCreateShader(type);
    GLint sl = (GLint) (ext.p_len + written);
    glShaderSource(s, 1, (const GLchar* const*) &buf, &sl);
    switch (glGetError()) {
        case GL_INVALID_VALUE:
            fprintf(stderr, "invalid value while loading shader source\n");
            glava_abort();
            return 0;
        case GL_INVALID_OPERATION:
            fprintf(stderr, "invalid operation while loading shader source\n");
            glava_abort();
            return 0;
        default: {}
    }
    glCompileShader(s);
    GLint ret, ilen;
    glGetShaderiv(s, GL_COMPILE_STATUS, &ret);
    if (ret == GL_FALSE) {
        glGetShaderiv(s, GL_INFO_LOG_LENGTH, &ilen);
        if (ilen) {
            GLchar* ebuf = malloc(sizeof(GLchar) * ilen);
            GLsizei got = 0;
            glGetShaderInfoLog(s, ilen, &got, ebuf);
            ilen = got; /* without the terminating NUL, which would be printed with the last line */
            
            /* check for `#error __disablestage` and flag `*skipped` accordingly */
            if (skipped != NULL) {
                bool last = false;
                static const char skip_keyword[] = "__disablestage";
                size_t sksz = sizeof(skip_keyword) - 1;
                for(size_t t = 0; t < (size_t) ilen; ++t) {
                    if (ebuf[t] == '_') {
                        if (last && !strncmp(ebuf + t - 1, skip_keyword, sksz)) {
                            *skipped = true;
                            goto free_ebuf;
                        } else last = true;
                    } else last = false;
                }
            }
            
            fprintf(stderr, "Shader compilation failed for '%s':\n", path);
            int ln_start = 0, col_start = 0;
            for (int i = 0; i < ilen; ++i) {
                switch (ebuf[i]) {
                    newline:
                    case '\n': {
                        int ret = -1, sz = (i - ln_start) + 1;
                        char fmt[]  = { '%', '0' + (sz > 9 ? 9 : sz), 'd', '\0' };
                        if (ext.ss_lookup && ext.ss_len && sscanf(ebuf + ln_start, fmt, &ret) > 0
                            && ret >= 0 && (size_t) ret < *ext.ss_len) { /* a shader's own #line can name any */
                            fprintf(stderr, "\"%s\":", ext.ss_lookup[ret]);
                        }
                        if (status_enabled() && i > ln_start) { /* the line as an error event */
                            int src, eln;
                            size_t len = (size_t) (i - ln_start) + (ebuf[i] != '\n');
                            size_t m = glsl_log_location(ebuf + ln_start, len, &src, &eln);
                            const char* file = path;
                            if (src >= 0 && ext.ss_lookup && ext.ss_len && (size_t) src < *ext.ss_len)
                                file = ss_path(ext.ss_lookup[src]);
                            status_error("shader", file, eln, "%.*s", (int) (len - m), ebuf + ln_start + m);
                        }
                        sz -= col_start - ln_start;
                        if (sz > 0)
                            fwrite(ebuf + col_start, sizeof(GLchar), sz, stderr);
                        ln_start = i + 1;
                        col_start = ln_start;
                        break;
                    }
                    case ':':
                        if (col_start <= ln_start)
                            col_start = i + 1;
                    default:
                        if (i == ilen - 1) goto newline;
                        break;
                        
                }
            }
            #ifdef GLAVA_DEBUG
            if (gl->debug_verbose) {
                fprintf(stderr, "Processed shader source for '%s':\n", path);
                fwrite(buf, sizeof(GLchar), sl, stderr);
            }
            #endif
            
        free_ebuf:
            free(ebuf);
        } else {
            fprintf(stderr, "Shader compilation failed for '%s', but no info was available\n", path);
        }
        /* Failed or disabled (`#error __disablestage`): release what the stage loaded, like a success does */
        glDeleteShader(s);
        s = 0;
    }
    
    if (!raw) ext_free(&ext);
    free(buf); /* fd was closed after mapping the file */
    return s;
}

/* link shaders */
/* `name`, for errors: the stage's file, or what the program is for */
#define shaderlink(name, ...) shaderlink_f(name, (GLuint[]) {__VA_ARGS__, 0})
static GLuint shaderlink_f(const char* name, GLuint* arr) {
    GLuint f, p;
    int i = 0;

    if ((p = glCreateProgram()) == 0) {
        fprintf(stderr, "failed to create program\n");
        glava_abort();
    }
    
    while ((f = arr[i++]) != 0) {
        glAttachShader(p, f);
        switch (glGetError()) {
            case GL_INVALID_VALUE:
                fprintf(stderr, "tried to pass invalid value to glAttachShader\n");
                return 0;
            case GL_INVALID_OPERATION:
                fprintf(stderr, "shader is already attached, or argument types "
                        "were invalid when calling glAttachShader\n");
                return 0;
            default: {}
        }
    }
    glLinkProgram(p);
    /* the program keeps its shaders: deleting it (a soft reload) frees them too */
    for (i = 0; arr[i] != 0; ++i)
        glDeleteShader(arr[i]);
    GLint ret, ilen;
    glGetProgramiv(p, GL_LINK_STATUS, &ret);
    if (ret == GL_FALSE) {
        glGetProgramiv(p, GL_INFO_LOG_LENGTH, &ilen);
        if (ilen) {
            GLchar buf[ilen];
            glGetProgramInfoLog(p, ilen, NULL, buf);
            fprintf(stderr, "Shader linking failed for '%s':\n", name);
            fwrite(buf, sizeof(GLchar), ilen - 1, stderr);
            status_error("shader", name, 0, "linking failed: %.*s", (int) ilen - 1, buf);
            glDeleteProgram(p);
            return 0;
        } else {
            fprintf(stderr, "Shader linking failed for '%s', but no info was available\n", name);
            status_error("shader", name, 0, "linking failed");
            glDeleteProgram(p);
            return 0;
        }
    }
    return p;
}

/* load shaders */
#define shaderbuild(gl, shader_path, c, d, r, v, s, ...)                \
    shaderbuild_f(gl, shader_path, c, d, r, v, s, (const char*[]) {__VA_ARGS__, 0})
static GLuint shaderbuild_f(struct gl_data* gl,
                            const char* shader_path,
                            const char* config, const char* defaults,
                            struct request_handler* handlers,
                            int shader_version,
                            bool* skipped,
                            const char** arr) {
    if (skipped) *skipped = false;
    const char* str;
    int i = 0, sz = 0, t;
    while ((str = arr[i++]) != NULL) ++sz;
    GLuint shaders[sz + 2];
    shaders[sz + 1] = 0;
    for (i = 0; i < sz; ++i) {
        const char* path = arr[i];
        size_t len = strlen(path);
        for (t = len - 2; t >= 0; --t) {
            if (path[t] == '.') {
                if (!strcmp(path + t + 1, "frag") || !strcmp(path + t + 1, "glsl")) {
                    if (!(shaders[i] = shaderload(path, GL_FRAGMENT_SHADER,
                                                  shader_path, config, defaults, handlers,
                                                  shader_version, false, skipped, gl))) {
                        return 0;
                    }
                } else if (!strcmp(path + t + 1, "vert")) {
                    fprintf(stderr, "shaderbuild(): vertex shaders not allowed: %s\n", path);
                    abort();
                } else {
                    fprintf(stderr, "shaderbuild(): invalid file extension: %s\n", path);
                    abort();
                }
                break;
            }
        }
    }
    /* load builtin vertex shader */
    shaders[sz] = shaderload(NULL, GL_VERTEX_SHADER, VERTEX_SHADER_SRC,
                             NULL, NULL, handlers, shader_version, true, NULL, gl);
    fflush(stdout);
    char name[strlen(shader_path) + strlen(arr[0]) + 2]; /* the path shaderload opened */
    snprintf(name, sizeof(name), "%s/%s", shader_path, arr[0]);
    return shaderlink_f(name, shaders);
}

static GLuint create_1d_tex() {
    GLuint tex;
    glGenTextures(1, &tex);
    glBindTexture(GL_TEXTURE_1D, tex);
    glTexParameteri(GL_TEXTURE_1D, GL_TEXTURE_MIN_FILTER, GL_NEAREST);
    glTexParameteri(GL_TEXTURE_1D, GL_TEXTURE_MAG_FILTER, GL_NEAREST);
    glTexParameteri(GL_TEXTURE_1D, GL_TEXTURE_WRAP_S, GL_REPEAT);
    glTexParameteri(GL_TEXTURE_1D, GL_TEXTURE_WRAP_T, GL_REPEAT);
    return tex;
}

static void update_1d_tex(GLuint tex, size_t w, float* data) {
    glBindTexture(GL_TEXTURE_1D, tex);
    glTexImage1D(GL_TEXTURE_1D, 0, GL_R16, w, 0, GL_RED, GL_FLOAT, data);
}

#define BIND_VEC2 0
#define BIND_VEC3 1
#define BIND_VEC4 2
#define BIND_IVEC2 3
#define BIND_IVEC3 4
#define BIND_IVEC4 5
#define BIND_INT 6
#define BIND_FLOAT 7
#define BIND_SAMPLER1D 8
#define BIND_SAMPLER2D 9

/* setup screen framebuffer object and its texture */

static void setup_sfbo(struct gl_sfbo* s, int w, int h) {
    bool made = s->indirect;
    s->indirect = true;
    /* `last`: a second framebuffer, and the two change places every frame */
    for (int t = 0; t < (s->keeps_last ? 2 : 1); ++t) {
        GLuint* tex = t ? &s->last_tex : &s->tex, * fbo = t ? &s->last_fbo : &s->fbo;
        if (!made) {
            glGenTextures(1, tex);
            glGenFramebuffers(1, fbo);
        }
        /* bind texture and setup space */
        glBindTexture(GL_TEXTURE_2D, *tex);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_NEAREST);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_NEAREST);
        glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA8, w, h, 0, GL_BGRA, GL_UNSIGNED_BYTE, NULL);

        /* setup and bind framebuffer to texture */
        glBindFramebuffer(GL_FRAMEBUFFER, *fbo);
        glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, *tex, 0);
        switch (glCheckFramebufferStatus(GL_FRAMEBUFFER)) {
            case GL_FRAMEBUFFER_COMPLETE: break;
            default:
                fprintf(stderr, "error in framebuffer state\n");
                glava_abort();
        }
        if (s->keeps_last) { /* the first frame reads it before anything was drawn */
            static const GLfloat zero[4] = { 0 };
            glClearBufferfv(GL_COLOR, 0, zero);
        }
    }
    glBindFramebuffer(GL_FRAMEBUFFER, 0);
}

/* The half-size picture of a stage that draws one: also the last stage's, which has no framebuffer otherwise. Made, or
   sized again, when the window's size is not what it was made for */
static void setup_half(struct gl_sfbo* s, int w, int h) {
    w = (w + 1) / 2;
    h = (h + 1) / 2;
    if (s->half_fbo && s->half_w == w && s->half_h == h)
        return;
    bool made = s->half_fbo != 0;
    s->half_w = w;
    s->half_h = h;
    if (!made) {
        glGenTextures(1, &s->half_tex);
        glGenFramebuffers(1, &s->half_fbo);
    }
    glBindTexture(GL_TEXTURE_2D, s->half_tex);
    /* read at twice its size: between its pixels, and not past its edges */
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
    /* a dim glow in 8 bits has steps one can see once it is stretched and scaled */
    glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA16F, w, h, 0, GL_RGBA, GL_FLOAT, NULL);
    if (!made) {
        glBindFramebuffer(GL_FRAMEBUFFER, s->half_fbo);
        glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, s->half_tex, 0);
        if (glCheckFramebufferStatus(GL_FRAMEBUFFER) != GL_FRAMEBUFFER_COMPLETE) {
            fprintf(stderr, "error in framebuffer state\n");
            glava_abort();
        }
        glBindFramebuffer(GL_FRAMEBUFFER, 0);
    }
}

static void overlay(struct overlay_data* d) {
    GLfloat buf[18];
    buf[0] = -1.0f; buf[1] = -1.0f; buf[2] = 0.0f;
    buf[3] =  1.0f; buf[4] = -1.0f; buf[5] = 0.0f;
    buf[6] = -1.0f; buf[7] =  1.0f; buf[8] = 0.0f;
    
    buf[9]  =  1.0f; buf[10] =  1.0f; buf[11] = 0.0f;
    buf[12] =  1.0f; buf[13] = -1.0f; buf[14] = 0.0f;
    buf[15] = -1.0f; buf[16] =  1.0f; buf[17] = 0.0f;
    
    glGenBuffers(1, &d->vbuf);
    glBindBuffer(GL_ARRAY_BUFFER, d->vbuf);
    glBufferData(GL_ARRAY_BUFFER, sizeof(GLfloat) * 18, buf, GL_STATIC_DRAW);
    
    glGenVertexArrays(1, &d->vao);
    glBindVertexArray(d->vao);
    
    glEnableVertexAttribArray(0);
    glBindBuffer(GL_ARRAY_BUFFER, d->vbuf);
    glVertexAttribPointer(0, 3, GL_FLOAT, GL_FALSE, 0, (void*) 0);
    glDisableVertexAttribArray(0);

    glBindVertexArray(0);
}

/* The background (setbg, --pipe=background) as the clear color. With native transparency the window's pixels are
   premultiplied, and the last stage is drawn over it (see the stage loop), so it is premultiplied too */
static void apply_clear_color(struct gl_data* gl) {
    float a = gl->clear_color.a, m = gl->premultiply_alpha ? a : 1.0F;
    glClearColor(gl->clear_color.r * m, gl->clear_color.g * m, gl->clear_color.b * m, a);
}

static void drawoverlay(const struct overlay_data* d) {
    glBindVertexArray(d->vao);
    glEnableVertexAttribArray(0);
    glDrawArrays(GL_TRIANGLES, 0, 6);
    glDisableVertexAttribArray(0);
    glBindVertexArray(0);
}

#define TRANSFORM_NONE 0
#define TRANSFORM_FFT 1
#define TRANSFORM_WINDOW 2

#ifdef GLAD_DEBUG

struct err_msg {
    GLenum code;
    const char* msg;
    const char* cname;
};

#define CODE(c) .code = c, .cname = #c

static const struct err_msg err_lookup[] = {
    { CODE(GL_INVALID_ENUM),      .msg = "Invalid enum parameter"    },
    { CODE(GL_INVALID_VALUE),     .msg = "Invalid value parameter"   },
    { CODE(GL_INVALID_OPERATION), .msg = "Invalid operation"         },
    { CODE(GL_STACK_OVERFLOW),    .msg = "Stack overflow"            },
    { CODE(GL_STACK_UNDERFLOW),   .msg = "Stack underflow"           },
    { CODE(GL_OUT_OF_MEMORY),     .msg = "Out of memory"             },
    { CODE(GL_INVALID_FRAMEBUFFER_OPERATION), .msg = "Out of memory" },
    #ifdef GL_CONTEXT_LOSS
    { CODE(GL_CONTEXT_LOSS), .msg = "Context loss (graphics device or driver reset?)" }
    #endif
};

#undef CODE

static void glad_debugcb(const char* name, void *funcptr, int len_args, ...) {
    GLenum err = glad_glGetError();

    if (err != GL_NO_ERROR) {
        const char* cname = "?", * msg = "Unknown error code";
        for (size_t t = 0; t < sizeof(err_lookup) / sizeof(struct err_msg); ++t) {
            if (err_lookup[t].code == err) {
                cname = err_lookup[t].cname;
                msg   = err_lookup[t].msg;
                break;
            }
        }
        fprintf(stderr, "glGetError(): %d (%s) in %s: '%s'\n",
                (int) err, cname, name, msg);
        abort();
    }
}
#endif

#define SHADER_EXT_VERT "vert"
#define SHADER_EXT_FRAG "frag"
    
static struct gl_bind_src bind_sources[] = {
    #define SRC_PREV 0
    { .name = "prev", .type = BIND_SAMPLER2D, .src_type = SRC_PREV },
    #define SRC_AUDIO_L 1
    { .name = "audio_l", .type = BIND_SAMPLER1D, .src_type = SRC_AUDIO_L },
    #define SRC_AUDIO_R 2
    { .name = "audio_r", .type = BIND_SAMPLER1D, .src_type = SRC_AUDIO_R },
    #define SRC_AUDIO_SZ 3
    { .name = "audio_sz", .type = BIND_INT, .src_type = SRC_AUDIO_SZ },
    #define SRC_SCREEN 4
    { .name = "screen", .type = BIND_IVEC2, .src_type = SRC_SCREEN },
    #define SRC_TIME 5
    { .name = "time", .type = BIND_FLOAT, .src_type = SRC_TIME },
    /* band levels 0-1 and the beat onset (bands.c) */
    #define SRC_BASS 6
    { .name = "bass", .type = BIND_FLOAT, .src_type = SRC_BASS },
    #define SRC_MID 7
    { .name = "mid",  .type = BIND_FLOAT, .src_type = SRC_MID  },
    #define SRC_HIGH 8
    { .name = "high", .type = BIND_FLOAT, .src_type = SRC_HIGH },
    #define SRC_BEAT 9
    { .name = "beat", .type = BIND_FLOAT, .src_type = SRC_BEAT },
    /* time's wraps so far, and its wrap length: with them, a period that does not divide timecycle runs on smoothly */
    #define SRC_CYCLES 10
    { .name = "cycles",    .type = BIND_FLOAT, .src_type = SRC_CYCLES    },
    #define SRC_TIMECYCLE 11
    { .name = "timecycle", .type = BIND_FLOAT, .src_type = SRC_TIMECYCLE },
    /* each channel's VU level and held peak, dBFS (bands.c) */
    #define SRC_VU_L 12
    { .name = "vu_l",   .type = BIND_FLOAT, .src_type = SRC_VU_L   },
    #define SRC_VU_R 13
    { .name = "vu_r",   .type = BIND_FLOAT, .src_type = SRC_VU_R   },
    #define SRC_PEAK_L 14
    { .name = "peak_l", .type = BIND_FLOAT, .src_type = SRC_PEAK_L },
    #define SRC_PEAK_R 15
    { .name = "peak_r", .type = BIND_FLOAT, .src_type = SRC_PEAK_R },
    /* each channel's newest samples, untransformed (audio_l and audio_r hold one transform a frame, shared by all) */
    #define SRC_WAVE_L 16
    { .name = "wave_l", .type = BIND_SAMPLER1D, .src_type = SRC_WAVE_L },
    #define SRC_WAVE_R 17
    { .name = "wave_r", .type = BIND_SAMPLER1D, .src_type = SRC_WAVE_R },
    /* the pointer, in the window's pixels as gl_FragCoord has them; (-1, -1) while it is outside the window */
    #define SRC_CURSOR 18
    { .name = "cursor", .type = BIND_VEC2, .src_type = SRC_CURSOR },
    /* what the same stage drew in the frame before */
    #define SRC_LAST 19
    { .name = "last", .type = BIND_SAMPLER2D, .src_type = SRC_LAST },
    /* what the same stage drew just before, at half the window's width and height, with `uniform bool _HALF_PASS` true */
    #define SRC_HALF 20
    { .name = "half", .type = BIND_SAMPLER2D, .src_type = SRC_HALF }
};

#define window(t, sz) (0.53836 - (0.46164 * cos(TWOPI * (double) t  / (double) sz)))
#define window_shallow(t, sz) (0.7 - (0.3 * cos(TWOPI * (double) t / (double) sz)))
#define ALLOC_ONCE(u, udata, sz)                \
    if (*udata == NULL) {                       \
        u = calloc(sz, sizeof(typeof(*u)));     \
        *udata = u;                             \
    } else u = (typeof(u)) *udata;

/* type generic clamp/min/max, like in GLSL */

#define clamp(v, min, max)                      \
    ({                                          \
        __auto_type _v = v;                     \
        if (_v < min) _v = min;                 \
        else if (_v > max) _v = max;            \
        _v;                                     \
    })

#define min(a0, b0)                             \
    ({                                          \
        __auto_type _a = a0;                    \
        __auto_type _b = b0;                    \
        _a < _b ? _a : _b;                      \
    })

#define max(a0, b0)                             \
    ({                                          \
        __auto_type _a = a0;                    \
        __auto_type _b = b0;                    \
        _a > _b ? _a : _b;                      \
    })

#define E 2.7182818284590452353

void transform_smooth(struct gl_data* d, void** _, void* data) {
    struct gl_sampler_data* s = (struct gl_sampler_data*) data;
    float* b = s->buf;
    size_t
        sz  = s->sz,
        asz = (size_t) ceil(s->sz / d->smooth_ratio);
    for (int t = 0; t < asz; ++t) {
        float
            db  = log(t), /* buffer index on log scale */
            avg = 0;      /* adj value averages (weighted) */
        /* Calculate real indexes for sampling at this position, since the
           distance is specified in scalar values */
        int smin = (int) floor(powf(E, max(db - d->smooth_distance, 0)));
        int smax = min((int) ceil(powf(E, db + d->smooth_distance)), (int) sz - 1);
        int count = 0;
        for (int s = smin; s <= smax; ++s) {
            if (b[s]) {
                avg += b[s] /* / abs(powf(10, db + (t - s))) */;
                count++;
            }
        }
        if (count) /* else nothing to average (index 0): keep the value instead of 0/0 */
            b[t] = avg / count;
    }
}

void transform_gravity(struct gl_data* d, void** udata, void* data) {
    struct gl_sampler_data* s = (struct gl_sampler_data*) data;
    float* b = s->buf;
    size_t sz = s->sz, t;
    
    float* applied;
    ALLOC_ONCE(applied, udata, sz);
    
    float g = d->gravity_step * (1.0F / d->ur);
    
    for (t = 0; t < sz; ++t) {
        if (b[t] >= applied[t]) {
            applied[t] = b[t] - g;
        } else applied[t] -= g;
        b[t] = applied[t];
    }
}

void transform_average(struct gl_data* d, void** udata, void* data) {
    
    struct gl_sampler_data* s = (struct gl_sampler_data*) data;
    float* b = s->buf;
    size_t sz = s->sz, t, f;
    size_t tsz = sz * d->avg_frames;
    
    float* bufs;
    ALLOC_ONCE(bufs, udata, tsz);

    memmove(bufs, &bufs[sz], (tsz - sz) * sizeof(float));
    memcpy(&bufs[tsz - sz], b, sz * sizeof(float));
    
    /* The same weights and height as util/average_pass.frag, which does this on the GPU */
    if (d->avg_weights_sz != d->avg_frames) {
        double sum = 0.0;
        size_t last = d->avg_frames - 1;
        d->avg_weights = realloc(d->avg_weights, d->avg_frames * sizeof(double));
        for (f = 0; f < d->avg_frames; ++f) {
            d->avg_weights[f] = !d->avg_window || d->avg_frames < 3 ? 1.0
                : (d->avg_frames == 3 ? window_shallow(f, last) : window(f, last));
            sum += d->avg_weights[f];
        }
        for (f = 0; f < d->avg_frames; ++f)
            d->avg_weights[f] *= 0.53836 / sum;
        d->avg_weights_sz = d->avg_frames;
    }
    for (t = 0; t < sz; ++t) {
        float v = 0.0F;
        for (f = 0; f < d->avg_frames; ++f)
            v += d->avg_weights[f] * bufs[(f * sz) + t];
        b[t] = v;
    }
}

void transform_wrange(struct gl_data* d, void** _, void* data) {
    struct gl_sampler_data* s = (struct gl_sampler_data*) data;
    float* b = s->buf;
    size_t sz = s->sz, t;
    for (t = 0; t < sz; ++t) {
        b[t] += 1.0F;
        b[t] /= 2.0F;
    }
}

void transform_fft(struct gl_data* d, void** _, void* in) {
    struct gl_sampler_data* s = (struct gl_sampler_data*) in;
    float* data = s->buf;
    /* The algorithm needs a power of two (it writes past the buffer otherwise): of another setbufsize, or one
       setbufscale made so, transform the newest samples that are one, and stretch the result to the whole buffer */
    size_t sz = 1;
    while (sz <= s->sz / 2) sz *= 2;
    if (sz != s->sz) memmove(data, data + (s->sz - sz), sz * sizeof(float));
    unsigned long nn = (unsigned long) (sz / 2);
    
    unsigned long n, mmax, m, j, istep, i;
    float wtemp, wr, wpr, wpi, wi, theta;
    float tempr, tempi;
    
    /* apply window */
    if (d->fft_window_sz != sz) {
        d->fft_window = realloc(d->fft_window, sz * sizeof(double));
        for (i = 0; i < sz; ++i)
            d->fft_window[i] = window(i, sz - 1);
        d->fft_window_sz = sz;
    }
    for (i = 0; i < sz; ++i) {
        data[i] *= d->fft_window[i];
    }
    
    /* reverse-binary reindexing */
    n = nn << 1;
    j = 1;
    for (i = 1; i < n; i += 2) {
        if (j > i) {
            swap(data[j-1], data[i-1]);
            swap(data[j], data[i]);
        }
        m = nn;
        while (m >= 2 && j > m) {
            j -= m;
            m >>= 1;
        }
        j += m;
    };
    
    /* here begins the Danielson-Lanczos section */
    mmax = 2;
    while (n > mmax) {
        istep = mmax << 1;
        theta = -(2 * M_PI / mmax);
        wtemp = sin(0.5 * theta);
        wpr = -2.0 * wtemp * wtemp;
        wpi = sin(theta);
        wr = 1.0;
        wi = 0.0;
        for (m = 1; m < mmax; m += 2) {
            for (i = m; i <= n; i += istep) {
                j= i + mmax;
                tempr = wr * data[j-1] - wi * data[j];
                tempi = wr * data[j]   + wi * data[j-1];
 
                data[j-1] = data[i-1] - tempr;
                data[j]   = data[i]   - tempi;
                data[i-1] += tempr;
                data[i]   += tempi;
            }
            wtemp = wr;
            wr += wr * wpr - wi * wpi;
            wi += wi * wpr + wtemp * wpi;
        }
        mmax = istep;
    }
    
    /* The samples went in as nn complex numbers (even ones real, odd ones imaginary), which folds the spectrum: a
       frequency f also stands at half the sample rate - f. Separate the even and odd samples' spectra and put them
       together as the nn frequencies of the 2 * nn real samples. 1/sqrt(2) keeps the low end at the height it had. */
    const double half = 0.5 * M_SQRT1_2, step_r = cos(M_PI / (double) nn), step_i = -sin(M_PI / (double) nn);
    double tw_r = step_r, tw_i = step_i; /* e^(-i pi k / nn) */
    if (nn > 0) {
        data[0] = (float) ((data[0] + data[1]) * M_SQRT1_2);
        data[1] = 0.0F;
    }
    for (unsigned long k = 1; k <= nn / 2; ++k) {
        float* a = &data[2 * k], * b = &data[2 * (nn - k)];
        double even_r = half * (a[0] + b[0]), even_i = half * (a[1] - b[1]),
            odd_r = half * (a[1] + b[1]), odd_i = half * (b[0] - a[0]),
            r = tw_r * odd_r - tw_i * odd_i, im = tw_r * odd_i + tw_i * odd_r;
        a[0] = (float) (even_r + r);
        a[1] = (float) (even_i + im);
        b[0] = (float) (even_r - r);
        b[1] = (float) (im - even_i);
        double next = tw_r * step_r - tw_i * step_i;
        tw_i = tw_r * step_i + tw_i * step_r;
        tw_r = next;
    }

    if (sz != s->sz)
        for (n = s->sz; n-- > 0;) data[n] = data[n * sz / s->sz]; /* from the top: each is read before it is written */

    /* abs and log scale */
    for (n = 0; n < s->sz; ++n) {
        if (data[n] < 0.0F) data[n] = -data[n];
        data[n] = log(data[n] + 1) / 3;
        data[n] *= max((((float) n / (float) s->sz) * d->fft_scale) + (1.0F - d->fft_cutoff), 1.0F);
    }
}

static struct gl_transform transform_functions[] = {
    { .name = "window",  .type = BIND_SAMPLER1D, .apply = NULL             },
    { .name = "fft",     .type = BIND_SAMPLER1D, .apply = transform_fft    },
    { .name = "wrange",  .type = BIND_SAMPLER1D, .apply = transform_wrange },
    { .name = "avg",     .type = BIND_SAMPLER1D, .apply = NULL             },
    { .name = "gravity", .type = BIND_SAMPLER1D, .apply = NULL             },
    { .name = "smooth",  .type = BIND_SAMPLER1D, .apply = transform_smooth }
};

static struct gl_bind_src* lookup_bind_src(const char* str) {
    for (size_t t = 0; t < sizeof(bind_sources) / sizeof(struct gl_bind_src); ++t) {
        if (!strcmp(bind_sources[t].name, str)) {
            return &bind_sources[t];
        }
    }
    return NULL;
}

/* Append a line to the window-defining settings, until the window exists */
/* A number argument of a request without limits of its own: nan and inf are none (a shader draws nothing with one) */
static float finite_arg(const char* request, const void* arg) {
    float v = *(const float*) arg;
    if (!isfinite(v)) {
        status_config_error("request '%s' expects a number, got '%g'", request, (double) v);
        glava_config_abort();
    }
    return v;
}

/* setgeometry's arguments: each a whole number of pixels, or a percentage (`50%`, `12.5%`); the width and height
   above 0. false with the reason in err */
static bool geometry_parse(const char* const v[4], struct geom_value out[4], char* err, size_t err_sz) {
    static const char* what[4] = { "X", "Y", "WIDTH", "HEIGHT" };
    struct geom_value g[4];
    for (int t = 0; t < 4; ++t) {
        char* end;
        errno = 0;
        const char* pct = strchr(v[t], '%');
        if (pct) {
            float f = strtof(v[t], &end);
            if (end == v[t] || end != pct || pct[1] != '\0' || !isfinite(f) || fabsf(f) > 10000.0F) {
                snprintf(err, err_sz, "%s is not a percentage: '%s'", what[t], v[t]);
                return false;
            }
            g[t] = (struct geom_value) { f, true };
        } else {
            long l = parse_long(v[t], &end);
            if (end == v[t] || *end != '\0' || errno == ERANGE || l < -1000000 || l > 1000000) {
                snprintf(err, err_sz, "%s is not a number of pixels or a percentage: '%s'", what[t], v[t]);
                return false;
            }
            g[t] = (struct geom_value) { (float) l, false };
        }
        if (t >= 2 && !(g[t].v > 0.0F)) {
            snprintf(err, err_sz, "%s must be above 0, got '%s'", what[t], v[t]);
            return false;
        }
    }
    memcpy(out, g, sizeof(g));
    return true;
}

/* Whether setgeometry has the values rc.glsl ships, which say nothing about where the user wants the window */
static bool geometry_shipped(const struct geom_value g[4]) {
    static const float shipped[4] = { 0.0F, 0.0F, 800.0F, 600.0F };
    for (int t = 0; t < 4; ++t)
        if (g[t].pct || g[t].v != shipped[t]) return false;
    return true;
}

/* setmonitor's argument: NULL ("none", or empty) for the whole screen */
static char* monitor_spec(const char* v) {
    return !v[0] || !strcmp(v, "none") ? NULL : strdup(v);
}

/* Whether the placement depends on the monitors (a monitor named, or a percentage): checked again each second */
static bool geometry_dynamic(const struct gl_data* gl) {
    if (gl->monitor) return true;
    for (int t = 0; t < 4; ++t)
        if (gl->geometry_spec[t].pct) return true;
    return false;
}

/* The window's position and size from setgeometry and setmonitor, as the monitors are now. With use_monitor
   false, or without a monitor named, relative to the whole screen. false when the monitor is not there (warned
   once until it is back) or the screen cannot be measured */
static bool geometry_resolve(struct gl_data* gl, bool use_monitor, int out[4]) {
    int ox = 0, oy = 0, w = 0, h = 0;
    if (use_monitor && gl->monitor) {
        struct xwin_monitor m[32], found;
        int n = xwin_monitors(gl->wcb, NULL, m, 32);
        if (!xwin_find_monitor(m, n, gl->monitor, &found)) {
            if (!gl->monitor_missing) {
                char names[256] = "";
                size_t len = 0;
                for (int t = 0; t < n && len < sizeof(names); ++t)
                    len += (size_t) snprintf(names + len, sizeof(names) - len, "%s%s", t ? ", " : "", m[t].name);
                fprintf(stderr, "Warning: setmonitor: no monitor \"%s\" (%s%s)\n", gl->monitor,
                        n ? "monitors: " : "no RandR 1.5 monitors", names);
                status_event("monitor", "ss", "state", "missing", "name", gl->monitor);
            }
            gl->monitor_missing = true;
            return false;
        }
        if (gl->monitor_missing) {
            if (gl->verbose) printf("Monitor \"%s\" is back\n", gl->monitor);
            status_event("monitor", "ss", "state", "present", "name", gl->monitor);
        }
        gl->monitor_missing = false;
        ox = found.x; oy = found.y; w = found.w; h = found.h;
    } else if (geometry_dynamic(gl) && !xwin_screen_size(gl->wcb, &w, &h)) {
        return false;
    }
    for (int t = 0; t < 4; ++t) {
        const struct geom_value* g = &gl->geometry_spec[t];
        float base = (float) (t % 2 == 0 ? w : h);
        long v = g->pct ? lroundf(g->v * base / 100.0F) : (long) g->v;
        if (t < 2) v += t == 0 ? ox : oy;
        else if (v < 1) v = 1;
        out[t] = (int) v;
    }
    return true;
}

static void wincfg_addf(struct gl_data* gl, const char* fmt, ...) {
    if (gl->wincfg_done) return;
    va_list ap;
    va_start(ap, fmt);
    int n = vsnprintf(NULL, 0, fmt, ap);
    va_end(ap);
    if (n < 0) return;
    gl->wincfg = realloc(gl->wincfg, gl->wincfg_len + (size_t) n + 2);
    va_start(ap, fmt);
    vsnprintf(gl->wincfg + gl->wincfg_len, (size_t) n + 1, fmt, ap);
    va_end(ap);
    gl->wincfg_len += (size_t) n;
    gl->wincfg[gl->wincfg_len++] = '\n';
    gl->wincfg[gl->wincfg_len]   = '\0';
}

/* setxwintype or addxwinstate with a word that is no EWMH type or state, which window managers ignore: an error for
   --check, else a warning, since the window works without it */
static void unknown_window_word(const char* request, const char* word, bool check) {
    if (check) {
        status_config_error("%s: unknown value '%s' (glava help %s lists them)", request, word, request);
        glava_config_abort();
    }
    fprintf(stderr, "Warning: %s: unknown value '%s' (glava help %s lists them)\n", request, word, request);
}

/* The transforms change a channel's buffer in place, so they run once a frame however many stages bind it: with the
   most of them any binding asks for (the first such, in stage order). Each binding's transform state is its own. */
static void audio_owners(struct gl_data* gl) {
    size_t base = 0;
    for (size_t s = 0; s < gl->stages_sz; ++s) {
        for (size_t b = 0; b < gl->stages[s].binds_sz; ++b) {
            struct gl_bind* bind = &gl->stages[s].binds[b];
            bind->t_base = base;
            for (size_t t = 0; t < bind->t_sz; ++t)
                base += bind->transformations[t] == transform_fft ? 3 : 1; /* fft implies gravity and average */
            if (bind->src_type != SRC_AUDIO_L && bind->src_type != SRC_AUDIO_R)
                continue;
            struct gl_bind** owner = &gl->audio_owner[bind->src_type == SRC_AUDIO_R];
            if (!*owner || bind->t_sz > (*owner)->t_sz)
                *owner = bind;
        }
    }
    for (size_t s = 0; s < gl->stages_sz; ++s) {
        for (size_t b = 0; b < gl->stages[s].binds_sz; ++b) {
            struct gl_bind* bind = &gl->stages[s].binds[b];
            if (bind->src_type != SRC_AUDIO_L && bind->src_type != SRC_AUDIO_R)
                continue;
            struct gl_bind* owner = gl->audio_owner[bind->src_type == SRC_AUDIO_R];
            if (bind->t_sz && (bind->t_sz != owner->t_sz
                               || memcmp(bind->transformations, owner->transformations,
                                         bind->t_sz * sizeof(*bind->transformations))))
                fprintf(stderr, "WARNING: stage %zu's \"%s\" asks for other transforms than another stage's binding of "
                        "the same channel: all of them get the longer list\n", s + 1, bind->name);
        }
    }
}

/* A soft reload failed after `r` took the window from `reuse`'s renderer: the window goes back, where it was, `r` is
   destroyed (its GL objects only), and glava.c keeps the running renderer (rd_reload_failed) */
static void give_window_back(struct glava_renderer* r, struct gl_data* rg) {
    struct gl_data* gl = r->gl;
    rg->w          = gl->w;
    rg->given_away = false;
    gl->w          = NULL;
    gl->given_away = true; /* rd_destroy deletes its GL objects only */
    if (memcmp(gl->geometry, rg->geometry, sizeof(gl->geometry)))
        rg->wcb->set_geometry(rg->w, rg->geometry[0], rg->geometry[1], rg->geometry[2], rg->geometry[3]);
    rd_destroy(r);
    apply_clear_color(rg);
    rg->reload_failed = true;
}

/* setfullscreencheck's argument as FULLSCREEN_*, -1 for anything else */
static int fullscreen_mode(const char* s) {
    bool on;
    if (!strcmp(s, "covered")) return FULLSCREEN_COVERED;
    if (!ext_parse_bool(s, &on)) return -1;
    return on ? FULLSCREEN_ANY : FULLSCREEN_IGNORE;
}

struct glava_renderer* rd_new(const char**    paths,        const char* entry,
                              const char**    requests,     const char* force_backend,
                              struct rd_bind* bindings,     int         stdin_type,
                              bool            auto_desktop, bool        verbose,
                              bool            test_mode,    bool        check,
                              struct glsl_define* defines,  struct glava_renderer* reuse) {
    
    if (!check && !reuse) /* --check opens no visible window; a reused one is up */
        xwin_wait_for_wm();
    
    MUTABLE glava_renderer* r = malloc(sizeof(struct glava_renderer));
    *r = (struct glava_renderer) {
        .alive                = true,
        .mirror_input         = false,
        .gl                   = malloc(sizeof(struct gl_data)),
        .bufsize_request      = 8192,
        .idle_delay           = 3.0F,
        .autogain             = 0.0F,
        .autogain_attack      = 0.1F,
        .autogain_release     = 4.0F,
        .autogain_applied     = 1.0F,
        .idle                 = false,
        .channel_request      = CHANNEL_BOTH,
        .rate_request         = 22000,
        .samplesize_request   = 1024,
        .latency_request      = 0,
        .fifo_format_request   = FIFO_S16,
        .fifo_channels_request = 2,
        .audio_source_request = NULL
    };

    MUTABLE struct gl_data* gl = r->gl;
    *gl = (struct gl_data) {
        .w                 = NULL,
        .wcb               = NULL,
        .stages            = NULL,
        .rate              = 0,
        .tcounter          = 0.0,
        .fcounter          = 0,
        .ucounter          = 0,
        .kcounter          = 0,
        .time              = 0.0F,
        .timecycle         = 60.0F,
        .fr                = 1.0F,
        .ur                = 1.0F,
        .print_fps         = false,
        .bufscale          = 1,
        .avg_frames        = 6,
        .avg_window        = true,
        .gravity_step      = 4.2,
        .interpolate       = true,
        .interpolate_glsl  = false,
        .force_geometry    = false,
        .force_raised      = false,
        .smooth_factor     = 0.025,
        .smooth_distance   = 0.01,
        .smooth_ratio      = 4,
        .bg_tex            = 0,
        .sm_prog           = 0,
        .av_prog           = 0,
        .gr_prog           = 0,
        .p_prog            = 0,
        .copy_desktop      = true,
        .premultiply_alpha = true,
        .mirror_input      = false,
        .accel_fft         = true,
        .check_fullscreen  = FULLSCREEN_IGNORE,
        .smooth_pass       = true,
        .fft_scale         = 10.2F,
        .fft_cutoff        = 0.3F,
        .geometry          = { 0, 0, 500, 400 },
        .geometry_spec     = { { 0, false }, { 0, false }, { 500, false }, { 400, false } },
        .clear_color       = { 0.0F, 0.0F, 0.0F, 0.0F },
        .interpolate_buf   = { [0] = NULL },
        .clickthrough      = false,
        .stdin_type        = stdin_type,
        .binds             = bindings,
        .defines           = defines,
        .idle_hide         = false,
        .ref_height        = 0,
        .idle_cleared      = false,
        .audio_new         = false,
        .bg_stale          = false,
        .bg_setup          = false,
        .test_mode         = test_mode,
        .check_failures    = check || reuse ? 0 : -1, /* a soft reload falls back to the running renderer */
        .off_sfbo          = {
            .name       = "test",
            .shader     = 0,
            .indirect   = false,
            .nativeonly = false,
            .binds      = NULL,
            .binds_sz   = 0
        },
        .verbose           = verbose,
        #ifdef GLAVA_DEBUG
        .test_eval_color   = { 0.0F, 0.0F, 0.0F, 0.0F },
        .debug_verbose     = verbose,
        .assigned_debug_cb = false,
        #endif
    };
    bands_reset(&gl->bands);
    gl->paths = paths;
    for (gl->pipe_values_sz = 1; bindings && bindings[gl->pipe_values_sz - 1].name; ++gl->pipe_values_sz);
    gl->pipe_values = calloc(gl->pipe_values_sz, sizeof(struct pipe_value));

    bool forced = force_backend != NULL;
    const char* backend = force_backend;

    /* Window creation backend interfaces */

    if (wcbs_idx == 0) {
        #ifdef GLAVA_GLFW
        DECL_WCB(wcb_glfw);
        #endif
        #ifdef GLAVA_GLX
        DECL_WCB(wcb_glx);
        #endif
    }
    
    #ifdef GLAVA_GLFW
    if (!forced) backend = "glfw";
    #endif
    
    #ifdef GLAVA_GLX
    if (!forced && getenv("DISPLAY")) {
        backend = "glx";
    }
    #endif
    
    if (!backend) {
        fprintf(stderr, "No backend available for the active windowing system\n");
        status_error("config", NULL, 0, "No backend available for the active windowing system");
        if (wcbs_idx == 0) {
            fprintf(stderr, "None have been compiled into this build.\n");
        } else {
            fprintf(stderr, "Available backends:\n");
            for (size_t t = 0; t < wcbs_idx; ++t) {
                fprintf(stderr, "\t\"%s\"\n", wcbs[t]->name);
            }
        }
        glava_abort();
    }
    
    if (verbose) printf("Using backend: '%s'\n", backend);
    
    for (size_t t = 0; t < wcbs_idx; ++t) {
        if (wcbs[t]->name && !strcmp(wcbs[t]->name, backend)) {
            gl->wcb = wcbs[t];
            break;
        }
    };

    if (!gl->wcb) {
        status_config_error("Invalid window creation backend selected: '%s'", backend);
        glava_config_abort();
    }
    
    #ifdef GLAD_DEBUG
    if (verbose) printf("Assigning debug callback\n");
    if (!gl->assigned_debug_cb) {
        glad_set_post_callback(glad_debugcb);
        gl->assigned_debug_cb = true;
    }
    #endif
    
    if (!reuse) /* a reused window's backend is open (its display) */
        gl->wcb->init();
    xwin_end_wm_wait();

    MUTABLE int
        shader_version        = 330,
        context_version_major = 3,
        context_version_minor = 3;
    MUTABLE const char* module = NULL;
    const char* wintitle_default = "GLava";
    MUTABLE char* xwintype = NULL, * wintitle = (char*) wintitle_default;
    MUTABLE char** xwinstates = malloc(1);
    MUTABLE size_t xwinstates_sz = 0;
    /* read by the handlers, so MUTABLE: a clang block sees a plain variable as it was when the block was made */
    MUTABLE bool loading_module = true, loading_smooth_pass = false, loading_presets = false,
        loading_args = false; /* the -r requests and --pipe's, after the files */
    MUTABLE struct gl_sfbo* current = NULL;
    MUTABLE size_t t_count = 0;

    /* rd_new's own allocations before it has a window: freed when a soft reload gives up */
    #define FREE_UNPLACED()                                                 \
        do {                                                                \
            for (size_t _t = 0; _t < xwinstates_sz; ++_t)                   \
                free(xwinstates[_t]);                                       \
            free(xwinstates);                                               \
            if (xwintype) free(xwintype);                                   \
            if (wintitle && wintitle != wintitle_default) free(wintitle);   \
            free((void*) module);                                           \
            if (gl->pinned) {                                               \
                for (char** _p = gl->pinned; *_p != NULL; ++_p)             \
                    free(*_p);                                              \
                free(gl->pinned);                                           \
            }                                                               \
            free(gl->wincfg);                                               \
            free(gl->monitor);                                              \
            free_words(gl);                                                 \
            free(gl->request_specs);                                        \
            free(gl->pipe_values);                                          \
            free(gl);                                                       \
            if (r->audio_source_request) free(r->audio_source_request);     \
            free(r);                                                        \
        } while (0)

    /* A soft reload's configuration error (a preprocessor error, a request its handler refuses) fails the reload as
       a shader that does not compile does, instead of ending GLava: glava_config_abort comes back here. What the
       half-made renderer allocated for its stages and the preprocessor is not all freed */
    jmp_buf recover;
    static volatile bool took_window; /* static: setjmp's caller reads it after longjmp */
    took_window = false;
    /* rc.glsl (or a preset) while it is read: a configuration error in it jumps past its ext_unmap_file */
    static const char* volatile entry_map;
    static volatile size_t entry_map_len;
    entry_map = NULL;
    if (reuse && !check) {
        if (setjmp(recover)) {
            status_set_request(NULL, 0);
            if (entry_map) ext_unmap_file(entry_map, entry_map_len);
            entry_map = NULL;
            fprintf(stderr, "Reload failed: the configuration has an error; the running shaders stay\n");
            if (took_window) {
                give_window_back(r, reuse->gl);
            } else {
                FREE_UNPLACED();
                reuse->gl->reload_failed = true;
            }
            return NULL;
        }
        glava_config_recover(&recover);
    }
    
    #define WINDOW_HINT(request)                                        \
        { .name = "set" #request, .fmt = "b",                           \
                .handler = RHANDLER(name, args, {                       \
                        wincfg_addf(gl, "set" #request " %d", (int) *(bool*) args[0]); \
                        gl->wcb->set_##request(*(bool*) args[0]); }) }
    
    struct request_handler handlers[] = {
        { .name = "setopacity", .fmt = "s",
          .handler = RHANDLER(name, args, {
                  bool native_opacity = !strcmp("native", (char*) args[0]);
                  wincfg_addf(gl, "setopacity %s", (char*) args[0]);
                    
                  gl->premultiply_alpha = native_opacity;

                  gl->wcb->set_transparent(native_opacity);

                  if (!strcmp("xroot", (char*) args[0]))
                      gl->copy_desktop = true;
                  else
                      gl->copy_desktop = false;

                  if (!gl->copy_desktop && !native_opacity && strcmp("none", (char*) args[0])) {
                      status_config_error("Invalid opacity option: '%s'", (char*) args[0]);
                      glava_config_abort();
                  }
              })
        },
        { .name = "setchannel", .fmt = "s",
          .handler = RHANDLER(name, args, {
                  static const char* names[] = {
                      [CHANNEL_BOTH] = "both", [CHANNEL_LEFT] = "left",
                      [CHANNEL_RIGHT] = "right", [CHANNEL_MONO] = "mono" };
                  int c;
                  for (c = 0; c < 4 && strcmp(names[c], (char*) args[0]); ++c);
                  if (c == 4) {
                      status_config_error("Invalid channel: '%s' (left, right, mono or both)", (char*) args[0]);
                      glava_config_abort();
                  }
                  r->channel_request = c;
              })
        },
        { .name = "setmirror", .fmt = "b",
          .handler = RHANDLER(name, args, {
                  r->mirror_input  = *(bool*) args[0];
                  gl->mirror_input = *(bool*) args[0];
              })
        },
        { .name = "setfullscreencheck", .fmt = "s",
          .handler = RHANDLER(name, args, {
                  int mode = fullscreen_mode((char*) args[0]);
                  if (mode < 0) {
                      status_config_error("Invalid setfullscreencheck value: '%s' (true, false or covered)",
                                          (char*) args[0]);
                      glava_config_abort();
                  }
                  gl->check_fullscreen = mode;
              })
        },
        { .name = "setbg", .fmt = "s",
          .handler = RHANDLER(name, args, {
                  float* results[] = {
                      &gl->clear_color.r,
                      &gl->clear_color.g,
                      &gl->clear_color.b,
                      &gl->clear_color.a
                  };
                  const char* hex = (const char*) args[0];
                  if (!ext_parse_color((char*) (hex[0] == '#' ? hex + 1 : hex), 2, results)) {
                      status_config_error("Invalid value for `setbg` request: '%s'", (char*) args[0]);
                      glava_config_abort();
                  }
              })
        },
        #ifdef GLAVA_DEBUG
        { .name = "settesteval", .fmt = "s",
          .handler = RHANDLER(name, args, {
                  float* results[] = {
                      &gl->test_eval_color.r,
                      &gl->test_eval_color.g,
                      &gl->test_eval_color.b,
                      &gl->test_eval_color.a
                  };
                  const char* hex = (const char*) args[0];
                  if (!ext_parse_color((char*) (hex[0] == '#' ? hex + 1 : hex), 2, results)) {
                      status_config_error("Invalid value for `setbg` request: '%s'", (char*) args[0]);
                      glava_config_abort();
                  }
              })
        },
        #endif
        { .name = "setbgf", .fmt = "ffff",
          .handler = RHANDLER(name, args, {
                  gl->clear_color.r = finite_arg(name, args[0]);
                  gl->clear_color.g = finite_arg(name, args[1]);
                  gl->clear_color.b = finite_arg(name, args[2]);
                  gl->clear_color.a = finite_arg(name, args[3]);
              })
        },
        { .name = "mod", .fmt = "s",
          .handler = RHANDLER(name, args, {
                  if (loading_module) {
                      if (module != NULL) free((char*) module);
                      size_t len = strlen((char*) args[0]);
                      char* str = malloc(sizeof(char) * (len + 1));
                      strcpy(str, (char*) args[0]);
                      module = str;
                  }
              })
        },
        { .name = "nativeonly", .fmt = "b",
          .handler = RHANDLER(name, args, {
                  fprintf(stderr, "WARNING: `nativeonly` is deprecated,"
                          " use `#if PREMULTIPLY_ALPHA == 1`!\n");
                  if (current)
                      current->nativeonly = *(bool*) args[0];
                  else {
                      status_config_error("`nativeonly` request needs module context");
                      glava_config_abort();
                  }
              })
        },
        WINDOW_HINT(floating),
        WINDOW_HINT(decorated),
        WINDOW_HINT(focused),
        WINDOW_HINT(maximized),
        { .name = "setversion", .fmt = "ii",
          .handler = RHANDLER(name, args, {
                  context_version_major = *(int*) args[0];
                  context_version_minor = *(int*) args[1];
              })
        },
        { .name = "setgeometry", .fmt = "ssss",
          .handler = RHANDLER(name, args, {
                  const char* v[4] = { args[0], args[1], args[2], args[3] };
                  char err[160];
                  if (!geometry_parse(v, gl->geometry_spec, err, sizeof(err))) {
                      status_config_error("setgeometry: %s", err);
                      glava_config_abort();
                  }
                  gl->placed = loading_args || !geometry_shipped(gl->geometry_spec);
              })
        },
        { .name = "setmonitor", .fmt = "s",
          .handler = RHANDLER(name, args, {
                  free(gl->monitor);
                  gl->monitor = monitor_spec(args[0]);
              })
        },
        { .name = "addxwinstate", .fmt = "s",
          .handler = RHANDLER(name, args, {
                  if (!xwin_known_state((char*) args[0]))
                      unknown_window_word("addxwinstate", (char*) args[0], check);
                  if (!auto_desktop || loading_presets) {
                      ++xwinstates_sz;
                      xwinstates = realloc(xwinstates, sizeof(*xwinstates) * xwinstates_sz);
                      xwinstates[xwinstates_sz - 1] = strdup((char*) args[0]);
                  }
              })
        },
        { .name = "setsource", .fmt = "s",
          .handler = RHANDLER(name, args, {
                  if (r->audio_source_request) free(r->audio_source_request);
                  r->audio_source_request = strdup((char*) args[0]); })                    },
        { .name = "setclickthrough", .fmt = "b",
          .handler = RHANDLER(name, args, { gl->clickthrough = *(bool*) args[0]; })        },
        { .name = "setforcegeometry", .fmt = "b",
          .handler = RHANDLER(name, args, { gl->force_geometry = *(bool*) args[0]; })      },
        { .name = "setforceraised", .fmt = "b",
          .handler = RHANDLER(name, args, { gl->force_raised = *(bool*) args[0]; })        },
        { .name = "setxwintype", .fmt = "s",
          .handler = RHANDLER(name, args, {
                  if (!xwin_known_type((char*) args[0]))
                      unknown_window_word("setxwintype", (char*) args[0], check);
                  if (xwintype) free(xwintype);
                  xwintype = strdup((char*) args[0]); })                                   },
        { .name = "setshaderversion", .fmt = "i",
          .handler = RHANDLER(name, args, { shader_version = *(int*) args[0]; })           },
        { .name = "setswap", .fmt = "i",
          .handler = RHANDLER(name, args, {
                  wincfg_addf(gl, "setswap %d", *(int*) args[0]);
                  gl->wcb->set_swap(*(int*) args[0]); })                                    },
        { .name = "setreference", .fmt = "i",
          .handler = RHANDLER(name, args, {
                  int h = *(int*) args[0];
                  if (h < 0) {
                      status_config_error("Invalid reference height: %d (0 turns scaling off)", h);
                      glava_config_abort();
                  }
                  gl->ref_height = h; })                                                    },
        { .name = "setidlehide", .fmt = "b",
          .handler = RHANDLER(name, args, { gl->idle_hide = *(bool*) args[0]; })            },
        { .name = "setidle", .fmt = "f",
          .handler = RHANDLER(name, args, {
                  float v = *(float*) args[0];
                  if (!(v >= 0.0F) || isinf(v)) {
                      status_config_error("Invalid idle delay: %g s (0 or more; 0 turns idling off)", (double) v);
                      glava_config_abort();
                  }
                  r->idle_delay = v; })                                                    },
        { .name = "setautogain", .fmt = "f",
          .handler = RHANDLER(name, args, {
                  float v = *(float*) args[0];
                  if (!(v >= 0.0F && v <= 1.0F)) {
                      status_config_error("Invalid auto gain level: %g (0 to 1; 0 turns it off)", (double) v);
                      glava_config_abort();
                  }
                  r->autogain = v; })                                                      },
        { .name = "setautogainattack", .fmt = "f",
          .handler = RHANDLER(name, args, {
                  float v = *(float*) args[0];
                  if (!(v >= 0.0F && v <= 60.0F)) {
                      status_config_error("Invalid auto gain attack: %g s (0 to 60)", (double) v);
                      glava_config_abort();
                  }
                  r->autogain_attack = v; })                                               },
        { .name = "setautogainrelease", .fmt = "f",
          .handler = RHANDLER(name, args, {
                  float v = *(float*) args[0];
                  if (!(v >= 0.0F && v <= 600.0F)) {
                      status_config_error("Invalid auto gain release: %g s (0 to 600)", (double) v);
                      glava_config_abort();
                  }
                  r->autogain_release = v; })                                              },
        { .name = "setframerate", .fmt = "i",
          .handler = RHANDLER(name, args, {
                  int v = *(int*) args[0];
                  if (v < 0) {
                      status_config_error("Invalid frame rate: %d (0 or more; 0 is uncapped)", v);
                      glava_config_abort();
                  }
                  gl->rate = v; })                                                         },
        { .name = "setprintframes", .fmt = "b",
          .handler = RHANDLER(name, args, { gl->print_fps = *(bool*) args[0]; })           },
        { .name = "settitle", .fmt = "s",
          .handler = RHANDLER(name, args, {
                  if (wintitle && wintitle != wintitle_default) free((char*) wintitle);
                  wintitle = strdup((char*) args[0]); })                                   },
        { .name = "setbufsize", .fmt = "i",
          .handler = RHANDLER(name, args, {
                  int v = *(int*) args[0];
                  if (v < 16 || v > (1 << 20)) {
                      status_config_error("Invalid buffer size: %d (16 to %d samples)", v, 1 << 20);
                      glava_config_abort();
                  }
                  r->bufsize_request = (size_t) v; })                                       },
        { .name = "setbufscale", .fmt = "i",
          .handler = RHANDLER(name, args, {
                  int v = *(int*) args[0];
                  if (v < 1) {
                      status_config_error("Invalid buffer scale: %d (1 or more)", v);
                      glava_config_abort();
                  }
                  gl->bufscale = (size_t) v; })                                             },
        { .name = "setsamplerate", .fmt = "i",
          .handler = RHANDLER(name, args, {
                  int v = *(int*) args[0];
                  if (v < 1000 || v > 384000) {
                      status_config_error("Invalid sample rate: %d (1000 to 384000 Hz)", v);
                      glava_config_abort();
                  }
                  r->rate_request = (size_t) v; })                                          },
        { .name = "setfifoformat", .fmt = "s",
          .handler = RHANDLER(name, args, {
                  int f = fifo_format((char*) args[0]);
                  if (f < 0) {
                      status_config_error("Invalid FIFO sample format: '%s' (%s)", (char*) args[0], FIFO_FORMAT_NAMES);
                      glava_config_abort();
                  }
                  r->fifo_format_request = f; })                                           },
        { .name = "setfifochannels", .fmt = "i",
          .handler = RHANDLER(name, args, {
                  int v = *(int*) args[0];
                  if (v < 1 || v > FIFO_CHANNELS_MAX) {
                      status_config_error("Invalid FIFO channel count: %d (1 to %d)", v, FIFO_CHANNELS_MAX);
                      glava_config_abort();
                  }
                  r->fifo_channels_request = v; })                                         },
        { .name = "setlatency", .fmt = "i",
          .handler = RHANDLER(name, args, {
                  int ms = *(int*) args[0];
                  if (ms < 0 || ms > 2000) {
                      status_config_error("Invalid latency: %d ms (0 to 2000)", ms);
                      glava_config_abort();
                  }
                  r->latency_request = ms; })                                              },
        { .name = "setsamplesize", .fmt = "i",
          .handler = RHANDLER(name, args, {
                  /* bytes of one read: stereo frames of 4 bytes (s16 FIFO; the PulseAudio backend
                     reads floats, sizing its frames from the same count) */
                  int v = *(int*) args[0];
                  if (v < 4 || v % 4 != 0) {
                      status_config_error("Invalid sample size: %d (a positive multiple of 4)", v);
                      glava_config_abort();
                  }
                  r->samplesize_request = (size_t) v; })                                    },
        { .name = "setaccelfft", .fmt = "b",
          .handler = RHANDLER(name, args, { gl->accel_fft = *(bool*) args[0]; })           },
        { .name = "setavgframes", .fmt = "i",
          .handler = RHANDLER(name, args, {
                  int v = *(int*) args[0];
                  /* each frame is a sampler in the averaging pass: GL 3.3 guarantees 16 per fragment shader */
                  if (v < 1 || v > 16) {
                      status_config_error("Invalid averaging frames: %d (1 to 16)", v);
                      glava_config_abort();
                  }
                  if (!loading_smooth_pass) gl->avg_frames = (size_t) v; })                 },
        { .name = "setavgwindow", .fmt = "b",
          .handler = RHANDLER(name, args, {
                  if (!loading_smooth_pass) gl->avg_window = *(bool*) args[0]; })          },
        { .name = "setgravitystep", .fmt = "f",
          .handler = RHANDLER(name, args, {
                  float v = finite_arg(name, args[0]);
                  if (!loading_smooth_pass) gl->gravity_step = v; }) },
        { .name = "setsmoothpass", .fmt = "b",
          .handler = RHANDLER(name, args, {
                  if (!loading_smooth_pass) gl->smooth_pass = *(bool*) args[0]; })         },
        { .name = "setsmoothfactor", .fmt = "f",
          .handler = RHANDLER(name, args, {
                  float v = finite_arg(name, args[0]);
                  if (!loading_smooth_pass) gl->smooth_factor = v; }) },
        { .name = "setsmooth", .fmt = "f",
          .handler = RHANDLER(name, args, {
                  float v = finite_arg(name, args[0]);
                  if (!loading_smooth_pass) gl->smooth_distance = v; }) },
        { .name = "setsmoothratio", .fmt = "f",
          .handler = RHANDLER(name, args, {
                  float v = *(float*) args[0];
                  /* the transform smooths sz / ratio values in place: below 1 it would run past the buffer */
                  if (!(v >= 1.0F) || isinf(v)) {
                      status_config_error("Invalid smooth ratio: %g (1 or more)", (double) v);
                      glava_config_abort();
                  }
                  if (!loading_smooth_pass) gl->smooth_ratio = v; })                       },
        { .name = "setinterpolate", .fmt = "b",
          .handler = RHANDLER(name, args, {
                  if (!loading_smooth_pass) gl->interpolate = *(bool*) args[0]; })         },
        { .name = "setfftscale", .fmt = "f",
          .handler = RHANDLER(name, args, {
                  float v = finite_arg(name, args[0]);
                  if (!loading_smooth_pass) gl->fft_scale = v; }) },
        { .name = "setfftcutoff", .fmt = "f",
          .handler = RHANDLER(name, args, {
                  float v = finite_arg(name, args[0]);
                  if (!loading_smooth_pass) gl->fft_cutoff = v; }) },
        { .name = "timecycle", .fmt = "f",
          .handler = RHANDLER(name, args, {
                  float v = *(float*) args[0];
                  if (!(v >= 0.0F) || isinf(v)) {
                      status_config_error("Invalid time cycle: %g (seconds; 0 never wraps)", (double) v);
                      glava_config_abort();
                  }
                  gl->timecycle = v; })                                                    },
        { .name = "transform", .fmt = "ss",
          .handler = RHANDLER(name, args, {
                  if (!current) {
                      status_config_error("Cannot transform '%s' outside of a context"
                              " (load a module first!)", (const char*) args[0]);
                      glava_config_abort();
                  }
                  size_t t;
                  struct gl_bind* bind = NULL;
                  for (t = 0; t < current->binds_sz; ++t) {
                      if (!strcmp(current->binds[t].name, (const char*) args[0])) {
                          bind = &current->binds[t];
                          break;
                      }
                  }
                  if (!bind) {
                      status_config_error("Cannot add transformation to uniform '%s':"
                              " uniform does not exist! (%d present in this unit)",
                              (const char*) args[0], (int) current->binds_sz);
                      glava_config_abort();
                  }
                  struct gl_transform* tran = NULL;
                  for (t = 0; t < sizeof(transform_functions) / sizeof(struct gl_transform); ++t) {
                      if (!strcmp(transform_functions[t].name, (const char*) args[1])) {
                          tran = &transform_functions[t];
                          break;
                      }
                  }
                  if (!tran) {
                      status_config_error("Cannot add transformation '%s' to uniform '%s':"
                              " transform function does not exist!",
                              (const char*) args[1], (const char*) args[0]);
                      glava_config_abort();
                  }
                  if (tran->type != bind->type) {
                      status_config_error("Cannot apply '%s' to uniform '%s': mismatching types",
                              (const char*) args[1], (const char*) args[0]);
                      glava_config_abort();
                  }
                  ++bind->t_sz;
                  bind->transformations =
                      realloc(bind->transformations, bind->t_sz * sizeof(*bind->transformations));
                  bind->transformations[bind->t_sz - 1] = tran->apply;
                  ++t_count;
                  /* Edge case (for backwards compatibility): gravity and average is implied
                     by fft, reserve storage pointers for these operations */
                  if (!strcmp(transform_functions[t].name, "fft")) {
                      t_count += 2;
                  }
                  static const char* fmt = "WARNING: using \"%s\" transform explicitly "
                      "is deprecated (no-op); implied from \"fft\" transform.\n";
                  if (!strcmp(transform_functions[t].name, "gravity")) {
                      static bool gravity_warn = false;
                      if (!gravity_warn) {
                          fprintf(stderr, fmt, transform_functions[t].name);
                          gravity_warn = true;
                      }
                  }
                  if (!strcmp(transform_functions[t].name, "avg")) {
                      static bool avg_warn = false;
                      if (!avg_warn) {
                          fprintf(stderr, fmt, transform_functions[t].name);
                          avg_warn = true;
                      }
                  }
                  if (!strcmp(transform_functions[t].name, "window")) {
                      static bool avg_warn = false;
                      if (!avg_warn) {
                          fprintf(stderr, fmt, transform_functions[t].name);
                          avg_warn = true;
                      }
                  }
              })
        },
        { .name = "image", .fmt = "ss",
          .handler = RHANDLER(name, args, {
                  if (!current) {
                      status_config_error("Cannot request image '%s' outside of a context"
                              " (load a module first!)", (const char*) args[0]);
                      glava_config_abort();
                  }
                  const char* f = (const char*) args[1];
                  const struct image_format* fmt = image_format_named(f, strlen(f));
                  if (!fmt) {
                      status_config_error("#request image %s: unknown format '%s' (one of: " IMAGE_FORMATS ")",
                                          (const char*) args[0], f);
                      glava_config_abort();
                  }
                  image_add(gl, (const char*) args[0], -1, fmt, current->name);
              })
        },
        { .name = "uniform", .fmt = "ss",
          .handler = RHANDLER(name, args, {
                  if (!current) {
                      status_config_error("Cannot bind uniform '%s' outside of a context"
                              " (load a module first!)", (const char*) args[0]);
                      glava_config_abort();
                  }
                  struct gl_bind_src* src = lookup_bind_src((const char*) args[0]);
                  if (!src) {
                      status_config_error("Cannot bind uniform '%s': bind type does not exist!",
                              (const char*) args[0]);
                      glava_config_abort();
                  }
                  if ((src->src_type >= SRC_BASS && src->src_type <= SRC_BEAT)
                      || (src->src_type >= SRC_VU_L && src->src_type <= SRC_PEAK_R)) gl->wants_bands = true;
                  if (src->src_type == SRC_LAST) current->keeps_last = true;
                  if (src->src_type == SRC_HALF) current->draws_half = true;
                  ++current->binds_sz;
                  current->binds = realloc(current->binds, current->binds_sz * sizeof(struct gl_bind));
                  current->binds[current->binds_sz - 1] = (struct gl_bind) {
                      .name            = strdup((const char*) args[1]), 
                      .type            = src->type,
                      .src_type        = src->src_type,
                      .transformations = malloc(1),
                      .t_sz            = 0,
                      .gr              = { .out = NULL },
                      .optimize_fft    = false
                  };
              })
        },
        { .name = NULL }
    };
    
    #undef WINDOW_WINT

    /* each request's name and format, for --pipe's `#request` (the handlers end with rd_new; these are literals) */
    {
        size_t n = 0;
        while (handlers[n].name) ++n;
        gl->request_specs = malloc(sizeof(*gl->request_specs) * (n + 1));
        for (size_t t = 0; t <= n; ++t)
            gl->request_specs[t] = (struct request_spec) { .name = handlers[t].name, .fmt = handlers[t].fmt };
    }
    
    /* Find entry point in data directory list. The first entry point found will indicate
       the path to use for future shader files and modules. Generally, user configuration
       directories will be populated with symlinks to the installed modules. */
    
    const char* data = NULL;
    const char* dd   = NULL; /* defaults dir (system) */
    const char* env  = gl->wcb->get_environment();
    size_t d_len = 0, e_len = 0;

    for (const char** i = paths; (data = *i) != NULL; ++i) dd = data;
    for (const char** i = paths; (data = *i) != NULL; ++i) {
        /* the buffer holds <data>/<entry>, then the presets <dd>/env_<WM>.glsl and <data>/env_default.glsl */
        d_len = strlen(data) > strlen(dd) ? strlen(data) : strlen(dd);
        e_len = env ? strlen(env) : 0;
        size_t se_len = strlen(entry);
        size_t name_len = se_len > e_len ? se_len : e_len;
        if (name_len < 7) name_len = 7; /* "default" */
        /* '/' + "env_" + ".glsl" + \0 = 11 */
        size_t bsz = d_len + name_len + 11;
        char se_buf[bsz];
        /* a full path is that file; its modules and `:file` includes still come from the shader directories */
        bool full_path = entry[0] == '/';
        snprintf(se_buf, bsz, "%s/%s", full_path ? "" : data, full_path ? entry + 1 : entry);
        watch_note(se_buf);
        
        int fd = open(se_buf, O_RDONLY);
        if (fd == -1) {
            /* If the file exists but there was an error opening it, complain and exit */
            if (errno != ENOENT  &&
                errno != ENOTDIR &&
                errno != ELOOP     ) {
                status_config_error("Failed to load entry '%s': %s", se_buf, strerror(errno));
                glava_config_abort();
            } else if (full_path) {
                status_config_error("No entry file '%s'", entry);
                glava_config_abort();
            } else continue;
        }
        size_t map_len;
        const char* map = ext_map_file(fd, &map_len);
        int map_err = errno;
        close(fd); /* map is a copy; an error in the configuration jumps past the end of this */
        if (!map) {
            status_config_error("Failed to load entry '%s': %s", se_buf, strerror(map_err));
            glava_config_abort();
        }
        entry_map_len = map_len;
        entry_map     = map;

        /* a plain include is looked up beside the entry file */
        char entry_dir[bsz];
        snprintf(entry_dir, bsz, "%s", full_path ? se_buf : data);
        if (full_path) {
            char* end = strrchr(entry_dir, '/');
            end[end == entry_dir ? 1 : 0] = '\0';
        }

        struct glsl_ext ext = {
            .source     = map,
            .source_len = map_len,
            .cd         = entry_dir,
            .cfd        = data, /* `:file` and `@file` includes, as in a module */
            .dd         = dd,
            .handlers   = handlers
        };
        
        ext_process(&ext, se_buf);
        ext_free(&ext);
        
        entry_map = NULL;
        ext_unmap_file(map, map_len);
        ext.cd = data;

        if (auto_desktop) {
            if (env) {
                snprintf(se_buf, bsz, "%s/env_%s.glsl", dd, env);
                fd = open(se_buf, O_RDONLY);
                if (fd == -1) {
                    if (errno != ENOENT  &&
                        errno != ENOTDIR &&
                        errno != ELOOP) {
                        status_config_error("Failed to load desktop environment specific presets "
                                "at '%s': %s", se_buf, strerror(errno));
                        glava_config_abort();
                    } else {
                        if (verbose)
                            printf("No presets for current desktop environment (\"%s\"), "
                                   "using default presets for embedding\n", env);
                        snprintf(se_buf, bsz, "%s/env_default.glsl", data);
                        fd = open(se_buf, O_RDONLY);
                        if (fd == -1 && errno == ENOENT && strcmp(data, dd) != 0) {
                            /* an entry directory made by hand, without --copy-config */
                            snprintf(se_buf, bsz, "%s/env_default.glsl", dd);
                            fd = open(se_buf, O_RDONLY);
                        }
                        if (fd == -1) {
                            status_config_error("Failed to load default presets at '%s': %s",
                                    se_buf, strerror(errno));
                            glava_config_abort();
                        }
                    }
                }
                watch_note(se_buf);
                map = ext_map_file(fd, &map_len);
                map_err = errno;
                close(fd);
                if (!map) {
                    status_config_error("Failed to load presets at '%s': %s", se_buf, strerror(map_err));
                    glava_config_abort();
                }
                entry_map_len = map_len;
                entry_map     = map;

                ext.source     = map;
                ext.source_len = map_len;

                loading_presets = true;
                ext_process(&ext, se_buf);
                ext_free(&ext);
                loading_presets = false;

                entry_map = NULL;
                ext_unmap_file(map, map_len);
            } else {
                fprintf(stderr, "Failed to detect the desktop environment! "
                        "Is the window manager EWMH compliant?\n");
            }
        }
        
        break;
    }

    if (!data) {
        fprintf(stderr, "No entry file '%s' in any shader directory:", entry);
        for (const char** i = paths; *i != NULL; ++i)
            fprintf(stderr, "%s %s", i == paths ? "" : ",", *i);
        fputc('\n', stderr);
        status_error("config", NULL, 0, "No entry file '%s' in any shader directory", entry);
        glava_config_abort();
    }

    {
        struct glsl_ext ext = {
            .cd         = data,
            .handlers   = handlers
        };
        
        const char* req;
        char fbuf[64];
        int idx = 1;
        /* The set* requests given with -r are pinned: the module's shader files, which are read after them
           (smooth_parameters.glsl's #request lines, for one), cannot set them back */
        size_t n_pinned = 0;
        for (const char** i = requests; (req = *i) != NULL; ++i) {
            while (*req == ' ' || *req == '\t') ++req;
            size_t nl = strcspn(req, " \t");
            if (nl > 3 && !strncmp(req, "set", 3)) {
                gl->pinned = realloc(gl->pinned, sizeof(char*) * (n_pinned + 2));
                gl->pinned[n_pinned++] = strndup(req, nl);
                gl->pinned[n_pinned]   = NULL;
            }
        }
        loading_args = true;
        for (const char** i = requests; (req = *i) != NULL; ++i) {
            size_t rlen = strlen(req) + 16;
            char* rbuf = malloc(rlen);
            rlen = snprintf(rbuf, rlen, "#request %s", req);
            snprintf(fbuf, sizeof(fbuf), "[request arg %d]", idx);
            ext.source     = rbuf;
            ext.source_len = rlen;
            entry_map_len  = rlen;
            entry_map      = rbuf; /* freed by a soft reload that an error in it ends */
            ext_process(&ext, fbuf);
            ext_free(&ext);
            entry_map = NULL;
            free(rbuf); /* request arguments are copied out of the source */
            ++idx;
        }
        loading_args = false;
    }
    
    if (!module) {
        fprintf(stderr,
                "No module was selected, edit '%s' to load "
                "a module with `#request mod [name]`\n",
                entry);
        status_error("config", NULL, 0, "No module was selected in %s", entry);
        glava_config_abort();
    }
    
    #ifdef GLAVA_UNIX
    /* setopacity "native" with no compositor running draws an opaque black window (upstream #201, #238): copy
       the wallpaper ("xroot") instead when there is one to copy, and say so */
    if (gl->premultiply_alpha && !check && !test_mode && !xwin_compositing(gl->wcb)) {
        static bool warned = false; /* once: a reload decides again, quietly */
        if (xwin_has_root_pixmap(gl->wcb)) {
            if (!warned) fprintf(stderr, "WARNING: no compositor is running, so setopacity \"native\" would draw a black window: "
                    "using \"xroot\" (a copy of the wallpaper) instead\n");
            gl->premultiply_alpha = false;
            gl->copy_desktop      = true;
            gl->wcb->set_transparent(false);
            wincfg_addf(gl, "opacity fallback xroot");
            gl->wait_compositor   = true;
        } else if (!warned) {
            fprintf(stderr, "WARNING: no compositor is running, so setopacity \"native\" draws a black window, and "
                    "the root window has no wallpaper pixmap (_XROOTPMAP_ID) for \"xroot\" to copy\n");
        }
        warned = true;
    }
    #endif

    /* what the window is made with, besides what the handlers above recorded (and its geometry) */
    wincfg_addf(gl, "xwintype %s", xwintype ? xwintype : "");
    gl->desktop_type = xwintype && !strcasecmp(xwintype, "desktop");
    for (size_t t = 0; t < xwinstates_sz; ++t)
        wincfg_addf(gl, "xwinstate %s", xwinstates[t]);
    wincfg_addf(gl, "version %d.%d", context_version_major, context_version_minor);
    wincfg_addf(gl, "clickthrough %d offscreen %d", (int) gl->clickthrough, (int) (test_mode || check));
    gl->wincfg_done = true;

    /* where the window goes: on the monitor setmonitor names, or on the whole screen while it is not there */
    {
        int g[4];
        struct gl_data* rg = reuse ? reuse->gl : NULL;
        /* the monitor was away already: no second warning, and a status event once it is back */
        if (rg && gl->monitor && rg->monitor && !strcmp(gl->monitor, rg->monitor))
            gl->monitor_missing = rg->monitor_missing;
        if (geometry_resolve(gl, true, g))
            memcpy(gl->geometry, g, sizeof(g));
        else if (rg) /* a running window stays where it is until the monitor comes */
            memcpy(gl->geometry, rg->geometry, sizeof(gl->geometry));
        else if (geometry_resolve(gl, false, g))
            memcpy(gl->geometry, g, sizeof(g));
    }
    gl->wcb->set_placed(gl->placed || gl->monitor);

    if (reuse) {
        struct gl_data* rg = reuse->gl;
        if (!rg->w || rg->wcb != gl->wcb || !gl->wincfg || !rg->wincfg || strcmp(gl->wincfg, rg->wincfg)) {
            /* a different window: give up, as if rd_new had not been called (the caller reloads in full) */
            if (verbose) printf("The window settings changed: reloading with a new window\n");
            glava_config_recover(NULL);
            FREE_UNPLACED();
            return NULL;
        }
        if (verbose) printf("Keeping the window\n");
        gl->w = rg->w;
        rg->w = NULL;
        rg->given_away = true;
        took_window = true;
        gl->wcb->set_title(gl->w, wintitle);
        if (memcmp(gl->geometry, rg->geometry, sizeof(gl->geometry)))
            gl->wcb->set_geometry(gl->w, gl->geometry[0], gl->geometry[1], gl->geometry[2], gl->geometry[3]);
    } else {
        gl->w = gl->wcb->create_and_bind(
            wintitle, "GLava", xwintype, (const char**) xwinstates, xwinstates_sz,
            gl->geometry[2], gl->geometry[3], gl->geometry[0], gl->geometry[1],
            context_version_major, context_version_minor, gl->clickthrough, test_mode || check);
        if (!gl->w) glava_config_abort(); /* the backend said why */
    }

    for (size_t t = 0; t < xwinstates_sz; ++t)
        free(xwinstates[t]);
    
    if (xwintype)   free(xwintype);
    if (xwinstates) free(xwinstates);
    if (wintitle && wintitle != wintitle_default) free(wintitle);

    /* a reused window has its icon already: each call makes an X pixmap that is never freed */
    if (!reuse)
        xwin_assign_icon_bmp(gl->wcb, gl->w, GLAVA_RESOURCE_PATH "/glava.bmp");

    glDisable(GL_DEPTH_TEST);
    glDisable(GL_DEPTH_CLAMP);
    glDisable(GL_CULL_FACE);
    glDisable(GL_SCISSOR_TEST);
    glDisable(GL_MULTISAMPLE);
    glDisable(GL_LINE_SMOOTH);

    if (!gl->premultiply_alpha) {
        glEnable(GL_BLEND);
        glBlendFunc(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA);
    }
    
    /* The module comes from the first config path that has it (the user's, then the system's), not only from
       the directory the entry was found in: a user module works without a user rc.glsl, as --list=modules shows */
    size_t m_len = strlen(module), bsz = d_len + m_len + 2;
    for (const char** i = paths; *i != NULL; ++i)
        if (strlen(*i) + m_len + 2 > bsz) bsz = strlen(*i) + m_len + 2;
    char shaders[bsz]; /* module pack path to use */
    snprintf(shaders, bsz, "%s/%s", data, module);
    for (const char** i = paths; *i != NULL; ++i) {
        char cand[bsz];
        snprintf(cand, bsz, "%s/%s", *i, module);
        struct stat mst;
        if (!stat(cand, &mst) && S_ISDIR(mst.st_mode)) {
            memcpy(shaders, cand, bsz);
            break;
        }
    }

    if (verbose) printf("Loading module: '%s' ('%s')\n", module, shaders);
    {
        DIR* mdir = opendir(shaders);
        if (mdir == NULL) {
            status_config_error("Error: no module '%s' (no directory '%s'); `glava --list=modules` lists the modules",
                    module, shaders);
            glava_config_abort();
        }
        closedir(mdir);
    }

    free((void*) module);
    loading_module = false;

    /* Iterate through shader passes in the shader directory and build textures, framebuffers, and
       shader programs with each fragment shader. */
    
    struct gl_sfbo* stages = NULL;
    size_t count = 0;
    
    {
        char buf[32];
        DIR* dir = opendir(shaders);
        if (dir == NULL) {
            status_config_error("could not open module directory '%s': %s", shaders, strerror(errno));
            glava_config_abort();
        } else {
            closedir(dir);
            struct dirent* d;
            size_t idx = 1;
            bool found;
            do {
                found = false;
        
                dir = opendir(shaders);
                while (dir && (d = readdir(dir)) != NULL) {
                    if (d->d_type == DT_REG || d->d_type == DT_UNKNOWN || d->d_type == DT_LNK) {
                        snprintf(buf, sizeof(buf), "%d." SHADER_EXT_FRAG, (int) idx);
                        if (!strcmp(buf, d->d_name)) {
                            if (verbose) printf("found GLSL stage: '%s'\n", d->d_name);
                            ++count;
                            found = true;
                        }
                    }
                }
                if (dir) closedir(dir);
                ++idx;
            } while (found);

            if (count == 0) {
                status_config_error("Error: module directory '%s' has no 1." SHADER_EXT_FRAG
                        " (its stages are 1." SHADER_EXT_FRAG ", 2." SHADER_EXT_FRAG ", ...)", shaders);
                glava_config_abort();
            }
            /* stages count up from 1 without a gap: one past it is never loaded */
            dir = opendir(shaders);
            while (dir && (d = readdir(dir)) != NULL) {
                unsigned int n;
                int end = 0;
                if (sscanf(d->d_name, "%u." SHADER_EXT_FRAG "%n", &n, &end) == 1
                    && d->d_name[end] == '\0' && end > 0 && n > count + 1)
                    fprintf(stderr, "Warning: '%s/%s' is not loaded: there is no %zu." SHADER_EXT_FRAG
                            " (stages count up from 1." SHADER_EXT_FRAG " without gaps)\n",
                            shaders, d->d_name, count + 1);
            }
            if (dir) closedir(dir);
        
            /* zeroed: a stage deleted since it was counted stays an empty one, which is not drawn */
            stages = calloc(count, sizeof(struct gl_sfbo));

            size_t pipe_binds_len = 0;

            for (struct rd_bind* bd = gl->binds; bd->name != NULL; ++bd)
                ++pipe_binds_len;
        
            idx = 1;
            do {
                found = false;
            
                dir = opendir(shaders);
                while (dir && (d = readdir(dir)) != NULL) {
                    if (d->d_type == DT_REG || d->d_type == DT_UNKNOWN || d->d_type == DT_LNK) {
                        snprintf(buf, sizeof(buf), "%d." SHADER_EXT_FRAG, (int) idx);
                        if (!strcmp(buf, d->d_name)) {
                            if (verbose) printf("compiling: '%s'\n", d->d_name);
                        
                            struct gl_sfbo* s = &stages[idx - 1];
                            *s = (struct gl_sfbo) {
                                .name          = strdup(d->d_name),
                                .shader        = 0,
                                .indirect      = false,
                                .nativeonly    = false,
                                .binds         = malloc(1),
                                .binds_sz      = 0,
                                .pipe_uniforms = malloc(sizeof(GLuint) * pipe_binds_len),
                                .pipe_set_uniforms = malloc(sizeof(GLuint) * pipe_binds_len)
                            };

                            current = s;
                            bool skip;
                            /* a configuration error in this stage during a soft reload: rd_destroy frees the
                               stages made so far, this one included, and the directory is closed */
                            jmp_buf stage_recover;
                            jmp_buf* stage_outer = glava_config_recover_get();
                            if (stage_outer) {
                                if (setjmp(stage_recover)) {
                                    closedir(dir);
                                    gl->stages    = stages;
                                    gl->stages_sz = idx;
                                    glava_config_rethrow(stage_outer);
                                }
                                glava_config_recover(&stage_recover);
                            }
                            GLuint id = shaderbuild(gl, shaders, data, dd,
                                                    handlers, shader_version, &skip, d->d_name);
                            if (stage_outer)
                                glava_config_recover(stage_outer);
                            if (skip && verbose) printf("disabled: '%s'\n", d->d_name);
                            /* check for compilation failure */
                            if (!id && !skip)
                                shader_failed(gl);

                            s->shader = id;

                            if (id) {
                                /* Only setup a framebuffer and texture if this isn't the final step,
                                   as it can rendered directly */
                                if (idx != count) {
                                    int w, h;
                                    gl->wcb->get_fbsize(gl->w, &w, &h);
                                    setup_sfbo(&stages[idx - 1], w, h);
                                }
                                
                                glUseProgram(id);
                                
                                /* Setup uniform bindings */
                                size_t b;
                                for (b = 0; b < s->binds_sz; ++b) {
                                    s->binds[b].uniform = glGetUniformLocation(id, s->binds[b].name);
                                }
                                /* An audio texture the compiled stage does not read (its code removed by an #if,
                                   as wave's audio_r with CHANNEL LEFT) is dropped: no transforms or upload each
                                   frame. #request cannot be conditional, since glsl_ext does not evaluate #if.
                                   The frame loop finds each transform's state by walking the binds, so the state
                                   slots counted for a dropped bind are only left unused. */
                                for (b = 0; b < s->binds_sz;) {
                                    struct gl_bind* bd = &s->binds[b];
                                    if (bd->type != BIND_SAMPLER1D || (GLint) bd->uniform != -1) {
                                        ++b;
                                        continue;
                                    }
                                    if (verbose) printf("%s: '%s' is not read, not uploaded\n", d->d_name, bd->name);
                                    free(bd->transformations);
                                    free((char*) bd->name); /* strdup */
                                    memmove(bd, bd + 1, (s->binds_sz - b - 1) * sizeof(*bd));
                                    --s->binds_sz;
                                }
                                s->rate_uniform = glGetUniformLocation(id, "_audio_rate");
                                s->half_uniform = glGetUniformLocation(id, "_HALF_PASS");
                                if (gl->stdin_type != STDIN_TYPE_NONE) {
                                    s->stdin_uniform = glGetUniformLocation(id, "STDIN");
                                }
                                size_t u = 0;
                                for (struct rd_bind* bd = gl->binds; bd->name != NULL; ++bd) {
                                    char buf[128];
                                    if (snprintf(buf, 128, "_IN_%s", PIPE_IDENT(bd->name)) > 0) {
                                        s->pipe_uniforms[u] = glGetUniformLocation(id, buf);
                                        snprintf(buf, 128, "_SET_%s", PIPE_IDENT(bd->name));
                                        s->pipe_set_uniforms[u] = glGetUniformLocation(id, buf);
                                    } else {
                                        fprintf(stderr, "failed to format binding: \"%s\"\n", bd->name);
                                        glava_abort();
                                    }
                                    ++u;
                                }
                                glBindFragDataLocation(id, 1, "fragment");
                                glUseProgram(0);
                            }
                        
                            found = true;
                        }
                    }
                }
                if (dir) closedir(dir);
                ++idx;
            } while (found && idx <= count); /* one added since they were counted has no place in stages */
        }
    }
    
    gl->stages = stages;
    gl->stages_sz = count;

    if (gl->images_sz) {
        int w, h;
        gl->wcb->get_fbsize(gl->w, &w, &h);
        images_setup(gl, stages, count, w, h);
    }

    /* a --pipe name that no stage reads: its values would be dropped without a word (a typo, or a -D that replaced
       the setting holding the binding). "background" sets the clear color, not a uniform; a bare --pipe is mostly
       there for the commands */
    {
        size_t u = 0;
        for (struct rd_bind* bd = gl->binds; bd && bd->name != NULL; ++bd, ++u) {
            if (!strcmp(bd->name, PIPE_BACKGROUND) || !strcmp(bd->name, PIPE_DEFAULT))
                continue;
            bool used = false;
            for (size_t t = 0; t < count && !used; ++t)
                used = stages[t].shader && stages[t].pipe_uniforms[u] != (GLuint) -1;
            if (used)
                continue;
            fprintf(stderr, "Warning: --pipe=%s: no shader stage reads @%s; its values are ignored\n",
                    bd->name, bd->name);
            status_event("pipe", "ss", "state", "unused", "name", bd->name);
        }
    }

    /* a --define that replaced nothing is most likely a typo */
    for (struct glsl_define* d = defines; d && d->name; ++d) {
        if (d->hits == 0)
            fprintf(stderr, "Warning: --define %s: the module and its settings have no #define %s\n",
                    d->name, d->name);
    }
    
    if (gl->test_mode) {
        int w, h;
        gl->wcb->get_fbsize(gl->w, &w, &h);
        setup_sfbo(&gl->off_sfbo, w, h);
    }
    
    {
        struct gl_sfbo* final = NULL;
        for (size_t t = 0; t < gl->stages_sz; ++t) {
            if (gl->stages[t].shader && (gl->premultiply_alpha || !gl->stages[t].nativeonly)) {
                final = &gl->stages[t];
            }
        }
        /* Use dirct rendering on final pass */
        if (final) final->indirect = false;
        if (final && final->keeps_last) {
            status_config_error("%s: the uniform source 'last' needs a pass after this one: the last pass draws to the "
                                "window, which keeps no frame", final->name);
            glava_config_abort();
        }
    }
    
    /* Compile various audio processing shaders */
    
    {
        const char* util_folder = "util";
        size_t u_len = strlen(util_folder);
        size_t dd_len = strlen(dd);
        size_t usz = (d_len > dd_len ? d_len : dd_len) + u_len + 2;
        char util[usz]; /* module pack path to use */
        snprintf(util, usz, "%s/%s", data, util_folder);
        /* An entry directory without util/ (a system configuration in XDG_CONFIG_DIRS, a user
           directory not made by --copy-config) uses the defaults directory's */
        struct stat ust;
        if (stat(util, &ust) || !S_ISDIR(ust.st_mode))
            snprintf(util, usz, "%s/%s", dd, util_folder);
        
        /* Compile smooth pass shader */
        loading_smooth_pass = true;
        if (!(gl->sm_prog = shaderbuild(gl, util, data, dd, handlers, shader_version,
                                        NULL, "smooth_pass.frag")))
            shader_failed(gl);
        else { /* program 0 (a failed build in a --check run) has no uniforms: looking them up is an error */
            gl->sm_utex = glGetUniformLocation(gl->sm_prog, "tex");
            gl->sm_usz  = glGetUniformLocation(gl->sm_prog, "sz");
            gl->sm_uw   = glGetUniformLocation(gl->sm_prog, "w");
            gl->sm_urate = glGetUniformLocation(gl->sm_prog, "_audio_rate");
            glBindFragDataLocation(gl->sm_prog, 1, "fragment");
        }
        loading_smooth_pass = false;
        
        if (gl->accel_fft) {
            /* Compile gravity pass shader */
            if (!(gl->gr_prog = shaderbuild(gl, util, data, dd, handlers, shader_version,
                                            NULL, "gravity_pass.frag")))
                shader_failed(gl);
            else {
                gl->gr_utex  = glGetUniformLocation(gl->gr_prog, "tex");
                gl->gr_udiff = glGetUniformLocation(gl->gr_prog, "diff");
            }
        
            /* Compile averaging shader */
            if (!(gl->av_prog = shaderbuild(gl, util, data, dd, handlers, shader_version,
                                            NULL, "average_pass.frag")))
                shader_failed(gl);
            char buf[6];
            gl->av_utex = malloc(sizeof(GLuint) * gl->avg_frames);
            for (size_t t = 0; t < gl->avg_frames; ++t) {
                snprintf(buf, sizeof(buf), "t%d", (int) t);
                gl->av_utex[t] = gl->av_prog ? glGetUniformLocation(gl->av_prog, buf) : -1;
            }
        
            /* Compile pass shader (straight 1D texture map) */
            if (!(gl->p_prog = shaderbuild(gl, util, data, dd, handlers, shader_version,
                                           NULL, "pass.frag")))
                shader_failed(gl);
            else
                gl->p_utex = glGetUniformLocation(gl->p_prog, "tex");
        }
    }

    /* Compile averaging shader */
    
    /* One read (samplesize / 4 frames) must fit in the buffer; the audio backends shift it in */
    if (r->samplesize_request / 4 > r->bufsize_request) {
        status_config_error("Invalid sample size: %zu bytes is %zu frames, more than setbufsize (%zu)",
                r->samplesize_request, r->samplesize_request / 4, r->bufsize_request);
        glava_config_abort();
    }
    if (gl->bufscale > r->bufsize_request) {
        status_config_error("Invalid buffer scale: %zu is more than setbufsize (%zu)",
                gl->bufscale, r->bufsize_request);
        glava_config_abort();
    }
    /* the audio textures are setbufsize / setbufscale samples wide: past the driver's limit the framebuffer
       setup fails later with only "Error in frambuffer state" */
    {
        GLint  max_tex = 0;
        size_t width   = gl->bufscale > 1 ? r->bufsize_request / gl->bufscale : r->bufsize_request;
        glGetIntegerv(GL_MAX_TEXTURE_SIZE, &max_tex);
        if (max_tex > 0 && width > (size_t) max_tex) {
            status_config_error("Invalid buffer size: setbufsize %zu / setbufscale %zu is %zu samples a texture, more "
                                "than this driver's GL_MAX_TEXTURE_SIZE (%d): raise setbufscale or lower setbufsize",
                                r->bufsize_request, gl->bufscale, width, (int) max_tex);
            glava_config_abort();
        }
    }

    /* target seconds per update */
    gl->target_spu = (float) (r->samplesize_request / 4) / (float) r->rate_request;
    
    gl->audio_tex_r = create_1d_tex();
    gl->audio_tex_l = create_1d_tex();
    /* only when a linked stage reads them: the compiler drops a uniform the settings leave unused */
    for (size_t st = 0; st < gl->stages_sz; ++st)
        for (size_t bi = 0; bi < gl->stages[st].binds_sz; ++bi) {
            const struct gl_bind* wb = &gl->stages[st].binds[bi];
            if ((wb->src_type != SRC_WAVE_L && wb->src_type != SRC_WAVE_R) || wb->uniform == (GLuint) -1
                || gl->wave_tex[0])
                continue;
            for (int ch = 0; ch < 2; ++ch) {
                gl->wave_tex[ch] = create_1d_tex();
                glTexParameteri(GL_TEXTURE_1D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
                glTexParameteri(GL_TEXTURE_1D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
                glTexParameteri(GL_TEXTURE_1D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
            }
        }
    
    if (gl->interpolate) {
        /* Allocate six buffers at once */
        size_t isz = (r->bufsize_request / gl->bufscale);
        float* ibuf = calloc(isz * 6, sizeof(float)); /* the first interpolated frame reads all of it */
        
        gl->interpolate_buf[IB_START_LEFT ] = &ibuf[isz * IB_START_LEFT ]; /* left channel keyframe start  */
        gl->interpolate_buf[IB_END_LEFT   ] = &ibuf[isz * IB_END_LEFT   ]; /* left channel keyframe end    */
        gl->interpolate_buf[IB_START_RIGHT] = &ibuf[isz * IB_START_RIGHT]; /* right channel keyframe start */
        gl->interpolate_buf[IB_END_RIGHT  ] = &ibuf[isz * IB_END_RIGHT  ]; /* right channel keyframe end   */
        gl->interpolate_buf[IB_WORK_LEFT  ] = &ibuf[isz * IB_WORK_LEFT  ]; /* left interpolation results   */
        gl->interpolate_buf[IB_WORK_RIGHT ] = &ibuf[isz * IB_WORK_RIGHT ]; /* right interpolation results  */
    }
    
    gl->t_data  = malloc(sizeof(void*) * t_count);
    gl->t_count = t_count;
    audio_owners(gl);
    for (size_t t = 0; t < t_count; ++t) {
        gl->t_data[t] = NULL;
    }

    overlay(&gl->overlay);
    
    apply_clear_color(gl);
    
    if (reuse && !check) {
        struct gl_data* rg = reuse->gl;
        if (gl->check_failures > 0) {
            /* A shader failed (the compiler's errors are printed): the window goes back to the running renderer,
               where it was, and glava.c keeps that renderer */
            fprintf(stderr, "Reload failed: %d shader%s did not compile; the running shaders stay\n",
                    gl->check_failures, gl->check_failures == 1 ? "" : "s");
            glava_config_recover(NULL);
            give_window_back(r, rg);
            return NULL;
        }
        gl->check_failures = -1;
    }
    glava_config_recover(NULL);
    #undef FREE_UNPLACED
    if (!check && !reuse) /* a reused window is up */
        gl->wcb->set_visible(gl->w, true);
    return r;
}

static void bind_1d_fbo(struct sm_fb* sm, size_t sz) {
    if (sm->tex == 0) {
        glGenTextures(1, &sm->tex);
        glGenFramebuffers(1, &sm->fbo);

        /* 1D texture parameters */
        glBindTexture(GL_TEXTURE_1D, sm->tex);
        glTexParameteri(GL_TEXTURE_1D, GL_TEXTURE_MIN_FILTER, GL_NEAREST);
        glTexParameteri(GL_TEXTURE_1D, GL_TEXTURE_MAG_FILTER, GL_NEAREST);
        glTexParameteri(GL_TEXTURE_1D, GL_TEXTURE_WRAP_S, GL_REPEAT);
        glTexParameteri(GL_TEXTURE_1D, GL_TEXTURE_WRAP_T, GL_REPEAT);
        glTexImage1D(GL_TEXTURE_1D, 0, GL_R16, sz, 0, GL_RED, GL_FLOAT, NULL);
    
        /* setup and bind framebuffer to texture */
        glBindFramebuffer(GL_FRAMEBUFFER, sm->fbo);
        glFramebufferTexture1D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0,\
                               GL_TEXTURE_1D, sm->tex, 0);
                        
        switch (glCheckFramebufferStatus(GL_FRAMEBUFFER)) {
            case GL_FRAMEBUFFER_COMPLETE: break;
            default:
                fprintf(stderr, "error in frambuffer state\n");
                glava_abort();
        }
    } else {
        /* Just bind our data if it was already allocated and setup */
        glBindFramebuffer(GL_FRAMEBUFFER, sm->fbo);
    }
}

void rd_time(struct glava_renderer* r) {
    struct gl_data* gl = r->gl;
    
    gl->wcb->set_time(gl->w, 0.0); /* reset time for measuring this frame */
}

/* --pipe input: read() into an own buffer, so every complete line is parsed in the frame it arrives
   (stdio's buffer hid lines that arrived together from select()). The fd stays blocking: select()
   says when read() has data, and a terminal's stdin is not left non-blocking after GLava exits. */
#define PIPE_WAIT (-2)
static char   pipe_rbuf[4096];
static size_t pipe_rlen = 0, pipe_rpos = 0;

static bool pipe_readable(void) {
    if (pipe_rpos < pipe_rlen)
        return true;
    fd_set fds;
    FD_ZERO(&fds);
    FD_SET(STDIN_FILENO, &fds);
    struct timeval timeout = { 0, 0 };
    return select(STDIN_FILENO + 1, &fds, NULL, NULL, &timeout) > 0;
}

/* the next character of stdin, EOF at its end, or PIPE_WAIT until more arrives. A frame reads at
   most once (`*may_read` is cleared by the read): a writer that keeps the pipe full would otherwise
   keep the render loop parsing forever, never drawing or seeing a terminate. */
static int pipe_getc(bool* may_read) {
    if (pipe_rpos == pipe_rlen) {
        if (!*may_read || !pipe_readable())
            return PIPE_WAIT;
        *may_read = false;
        ssize_t n = read(STDIN_FILENO, pipe_rbuf, sizeof(pipe_rbuf));
        if (n < 0 && (errno == EINTR || errno == EAGAIN))
            return PIPE_WAIT;
        if (n <= 0)
            return EOF;
        pipe_rlen = (size_t) n;
        pipe_rpos = 0;
    }
    return (unsigned char) pipe_rbuf[pipe_rpos++];
}

union pipe_parsed {
    bool  b;
    int   i;
    float f[4];
};

static const char* const pipe_type_names[] = {
    [STDIN_TYPE_INT]  = "int",  [STDIN_TYPE_FLOAT] = "float", [STDIN_TYPE_BOOL] = "bool",
    [STDIN_TYPE_VEC2] = "vec2", [STDIN_TYPE_VEC3]  = "vec3",  [STDIN_TYPE_VEC4] = "vec4"
};

/* exactly `n` comma-separated floats, spaces allowed around them; nan and inf are refused (a shader draws nothing
   with one, and it would stay) */
static bool pipe_parse_floats(const char* s, float* out, int n) {
    for (int k = 0; k < n; ++k) {
        char* end;
        while (*s == ' ') ++s;
        errno = 0;
        out[k] = strtof(s, &end);
        if (end == s || errno == ERANGE || !isfinite(out[k]))
            return false;
        s = end;
        while (*s == ' ') ++s;
        if (k < n - 1) {
            if (*s != ',')
                return false;
            ++s;
        }
    }
    return *s == '\0';
}

/* A --pipe value of `type`, all of it: a value that does not parse whole is rejected rather than
   set from the parts that did (or from an earlier value) */
static bool pipe_parse(int type, const char* s, union pipe_parsed* out) {
    memset(out, 0, sizeof(*out));
    switch (type) {
        case STDIN_TYPE_BOOL:
            return ext_parse_bool(s, &out->b);
        case STDIN_TYPE_INT: {
            char* end;
            errno = 0;
            long v = parse_long(s, &end);
            if (end == s || *end != '\0' || errno == ERANGE || v < INT_MIN || v > INT_MAX)
                return false;
            out->i = (int) v;
            return true;
        }
        case STDIN_TYPE_FLOAT: return pipe_parse_floats(s, out->f, 1);
        case STDIN_TYPE_VEC2:  return pipe_parse_floats(s, out->f, 2);
        case STDIN_TYPE_VEC3:  return pipe_parse_floats(s, out->f, 3);
        case STDIN_TYPE_VEC4:
            if (s[0] == '#') {
                size_t len = strlen(s + 1);
                if (len != 3 && len != 6 && len != 8)
                    return false;
                out->f[3] = 1.0F;
                float* ptrs[] = { &out->f[0], &out->f[1], &out->f[2], &out->f[3] };
                return ext_parse_color(s + 1, 2, ptrs);
            }
            return pipe_parse_floats(s, out->f, 4);
        default: return false;
    }
}

/* --pipe: read what the writer sent and keep the newest value per binding (marked dirty until the stages
   upload it). Called on every frame, drawn or not, so a paused or hidden glava does not let the pipe fill
   and then apply every stale line at once. */
static bool pipe_eof = false; /* stdin closed: stop polling it */

/* --pipe commands: `#request NAME ARGS` applies one of these requests to the running renderer (the rest need
   a reload: they set up the window, the audio or the shaders). Unlike rc.glsl, a bad command only warns. */
struct live_request {
    const char* name;
    const char* fmt; /* an argument each: i int, f float, b bool, s string */
    bool (*apply)(struct glava_renderer* r, const union pipe_parsed* args, char** str);
};

/* Move the window to where setgeometry and setmonitor put it now; false when the monitor is not there */
static bool place_window(struct gl_data* gl) {
    int g[4];
    if (!geometry_resolve(gl, true, g))
        return false;
    if (memcmp(g, gl->geometry, sizeof(g))) {
        memcpy(gl->geometry, g, sizeof(g));
        gl->wcb->set_placed(true); /* a --pipe command, or the monitor setmonitor names changed */
        gl->wcb->set_geometry(gl->w, g[0], g[1], g[2], g[3]);
        if (gl->verbose)
            printf("Window placed at %dx%d+%d+%d%s%s\n", g[2], g[3], g[0], g[1],
                   gl->monitor ? " on monitor " : "", gl->monitor ? gl->monitor : "");
        status_event("placed", "siiii", "monitor", gl->monitor, "x", g[0], "y", g[1], "width", g[2], "height", g[3]);
    }
    return true;
}

static bool live_setgeometry(struct glava_renderer* r, const union pipe_parsed* a, char** s) {
    (void) a;
    struct gl_data* gl = r->gl;
    const char* v[4] = { s[0], s[1], s[2], s[3] };
    char err[160];
    struct geom_value old[4];
    memcpy(old, gl->geometry_spec, sizeof(old));
    if (!geometry_parse(v, gl->geometry_spec, err, sizeof(err))) {
        fprintf(stderr, "--pipe: #request setgeometry: %s\n", err);
        return false;
    }
    if (!place_window(gl) && !gl->monitor_missing) {
        memcpy(gl->geometry_spec, old, sizeof(old));
        return false;
    }
    return true;
}
static bool live_setmonitor(struct glava_renderer* r, const union pipe_parsed* a, char** s) {
    (void) a;
    struct gl_data* gl = r->gl;
    char* old = gl->monitor;
    bool old_missing = gl->monitor_missing;
    gl->monitor = monitor_spec(s[0]);
    gl->monitor_missing = false;
    if (!place_window(gl)) {
        /* the warning named the monitors there are: keep the window where it is */
        free(gl->monitor);
        gl->monitor = old;
        gl->monitor_missing = old_missing;
        return false;
    }
    free(old);
    return true;
}
static bool live_setbg(struct glava_renderer* r, const union pipe_parsed* a, char** s) {
    (void) a;
    struct gl_data* gl = r->gl;
    float c[4] = { 0.0F, 0.0F, 0.0F, 1.0F };
    float* ptrs[] = { &c[0], &c[1], &c[2], &c[3] };
    if (!ext_parse_color(s[0][0] == '#' ? s[0] + 1 : s[0], 2, ptrs)) {
        fprintf(stderr, "--pipe: #request setbg: not a color: \"%s\"\n", s[0]);
        return false;
    }
    gl->clear_color.r = c[0];
    gl->clear_color.g = c[1];
    gl->clear_color.b = c[2];
    gl->clear_color.a = c[3];
    apply_clear_color(gl);
    gl->idle_cleared = false; /* an idle-hidden window shows the new color */
    return true;
}
static bool live_setidle(struct glava_renderer* r, const union pipe_parsed* a, char** s) {
    (void) s;
    r->idle_delay = a[0].f[0];
    return true;
}
static bool live_setframerate(struct glava_renderer* r, const union pipe_parsed* a, char** s) {
    (void) s;
    r->gl->rate = a[0].i;
    return true;
}
static bool live_setautogain(struct glava_renderer* r, const union pipe_parsed* a, char** s) {
    (void) s;
    r->autogain = a[0].f[0];
    return true;
}
static bool live_setautogainattack(struct glava_renderer* r, const union pipe_parsed* a, char** s) {
    (void) s;
    r->autogain_attack = a[0].f[0];
    return true;
}
static bool live_setautogainrelease(struct glava_renderer* r, const union pipe_parsed* a, char** s) {
    (void) s;
    r->autogain_release = a[0].f[0];
    return true;
}
static bool live_setidlehide(struct glava_renderer* r, const union pipe_parsed* a, char** s) {
    (void) s;
    r->gl->idle_hide    = a[0].b;
    r->gl->idle_cleared = false;
    return true;
}
static bool live_setchannel(struct glava_renderer* r, const union pipe_parsed* a, char** s) {
    (void) a;
    static const char* names[] = {
        [CHANNEL_BOTH] = "both", [CHANNEL_LEFT] = "left", [CHANNEL_RIGHT] = "right", [CHANNEL_MONO] = "mono" };
    for (int c = 0; c < 4; ++c) {
        if (!strcmp(names[c], s[0])) {
            r->channel_request = c;
            return true;
        }
    }
    fprintf(stderr, "--pipe: #request setchannel: \"%s\" is not left, right, mono or both\n", s[0]);
    return false;
}
static bool live_setfullscreencheck(struct glava_renderer* r, const union pipe_parsed* a, char** s) {
    (void) a;
    int mode = fullscreen_mode(s[0]);
    if (mode < 0) {
        fprintf(stderr, "--pipe: #request setfullscreencheck: \"%s\" is not true, false or covered\n", s[0]);
        return false;
    }
    r->gl->check_fullscreen = mode;
    return true;
}
/* the window's own title; the next reload gives it the same one (rd_new) */
static bool live_settitle(struct glava_renderer* r, const union pipe_parsed* a, char** s) {
    (void) a;
    r->gl->wcb->set_title(r->gl->w, s[0]);
    return true;
}
#define LIVE_FLOAT(fn, field)                                                                      \
    static bool fn(struct glava_renderer* r, const union pipe_parsed* a, char** s) {               \
        (void) s;                                                                                   \
        r->gl->field = a[0].f[0];                                                                   \
        return true;                                                                                \
    }
LIVE_FLOAT(live_setgravitystep, gravity_step)
LIVE_FLOAT(live_setfftscale,    fft_scale)
LIVE_FLOAT(live_setfftcutoff,   fft_cutoff)
LIVE_FLOAT(live_timecycle,      timecycle)
#undef LIVE_FLOAT
#define LIVE_BOOL(fn, field)                                                                       \
    static bool fn(struct glava_renderer* r, const union pipe_parsed* a, char** s) {               \
        (void) s;                                                                                   \
        r->gl->field = a[0].b;                                                                      \
        return true;                                                                                \
    }
LIVE_BOOL(live_setprintframes,     print_fps)
LIVE_BOOL(live_setforcegeometry,   force_geometry)
LIVE_BOOL(live_setforceraised,     force_raised)
#undef LIVE_BOOL

static const struct live_request live_requests[] = {
    { "setgeometry",        "ssss", live_setgeometry        },
    { "setmonitor",         "s",    live_setmonitor         },
    { "setbg",              "s",    live_setbg              },
    { "setidle",            "f",    live_setidle            },
    { "setidlehide",        "b",    live_setidlehide        },
    { "setframerate",       "i",    live_setframerate       },
    { "setautogain",        "f",    live_setautogain        },
    { "setautogainattack",  "f",    live_setautogainattack  },
    { "setautogainrelease", "f",    live_setautogainrelease },
    { "setchannel",         "s",    live_setchannel         },
    { "setprintframes",     "b",    live_setprintframes     },
    { "setfullscreencheck", "s",    live_setfullscreencheck },
    { "setforcegeometry",   "b",    live_setforcegeometry   },
    { "setforceraised",     "b",    live_setforceraised     },
    { "setgravitystep",     "f",    live_setgravitystep     },
    { "setfftscale",        "f",    live_setfftscale        },
    { "setfftcutoff",       "f",    live_setfftcutoff       },
    { "timecycle",          "f",    live_timecycle          },
    { "settitle",           "s",    live_settitle           },
    { NULL }
};

/* Keep `text` ("setgeometry 0 0 200 150") for the next reload, replacing an earlier one of the same request */
static void keep_override(struct rd_overrides* o, const char* text, size_t name_len) {
    if (!o) return;
    /* addxwinstate adds one state each time: every one is kept (the same one twice, once) */
    bool repeatable = name_len == strlen("addxwinstate") && !strncmp(text, "addxwinstate", name_len);
    for (size_t t = 0; t < o->requests_sz; ++t) {
        if (repeatable && strcmp(o->requests[t], text))
            continue;
        if (!strncmp(o->requests[t], text, name_len) && (o->requests[t][name_len] == ' '
                                                          || o->requests[t][name_len] == '\0')) {
            free(o->requests[t]);
            o->requests[t] = strdup(text);
            return;
        }
    }
    o->requests = realloc(o->requests, sizeof(char*) * (o->requests_sz + 1));
    o->requests[o->requests_sz++] = strdup(text);
}

/* Whether a request kept for the next reload passes the checks its handler in rd_new makes, which end glava with
   a configuration error: the same limits, kept in step with the handlers (tests/render.bats checks each both ways) */
/* The integer a request kept for the next reload sets ("setbufsize 2048"), or `fallback` when none is kept */
static long kept_int(const struct rd_overrides* o, const char* name, long fallback) {
    size_t len = strlen(name);
    for (size_t t = 0; o && t < o->requests_sz; ++t)
        if (!strncmp(o->requests[t], name, len) && o->requests[t][len] == ' ')
            return strtol(o->requests[t] + len + 1, NULL, 10);
    return fallback;
}

static bool pipe_request_valid(struct glava_renderer* r, const char* name, const char* fmt,
                               const union pipe_parsed* p, char** s) {
    static const char* module_only[] = { "uniform", "transform", "nativeonly", "image" };
    for (size_t t = 0; t < sizeof(module_only) / sizeof(*module_only); ++t) {
        if (!strcmp(name, module_only[t])) {
            fprintf(stderr, "--pipe: #request %s only works inside a module's shaders\n", name);
            return false;
        }
    }
    for (size_t t = 0; fmt[t]; ++t) {
        if (fmt[t] == 's' && !s[t][0]) {
            fprintf(stderr, "--pipe: #request %s: argument %zu is empty\n", name, t + 1);
            return false;
        }
    }
    static const struct { const char* name; double min, max; } ranges[] = {
        { "setreference",   0,    INT_MAX },
        { "setbufsize",     16,   1 << 20 },
        { "setbufscale",    1,    INT_MAX },
        { "setsamplerate",  1000, 384000  },
        { "setlatency",     0,    2000    },
        { "setfifochannels", 1,   FIFO_CHANNELS_MAX },
        { "setautogain",        0, 1   },
        { "setautogainattack",  0, 60  },
        { "setautogainrelease", 0, 600 },
        { "setsamplesize",  4,    INT_MAX },
        { "setavgframes",   1,    16      },
        { "setsmoothratio", 1,    HUGE_VAL },
        { "setframerate",   0,    INT_MAX },
        { "setidle",        0,    HUGE_VAL },
    };
    for (size_t t = 0; t < sizeof(ranges) / sizeof(*ranges); ++t) {
        if (strcmp(name, ranges[t].name)) continue;
        double v = fmt[0] == 'f' ? (double) p[0].f[0] : (double) p[0].i;
        if (!(v >= ranges[t].min && v <= ranges[t].max) || isinf(v)
            || (!strcmp(name, "setsamplesize") && p[0].i % 4 != 0)) {
            fprintf(stderr, "--pipe: #request %s: %s is out of range\n", name, s[0]);
            return false;
        }
    }
    /* versions that exist and that GLava's shaders can use: the next reload makes a context and compiles with them,
       and a context that cannot be made ends GLava */
    if (!strcmp(name, "setversion")) {
        int major = p[0].i, minor = p[1].i;
        if (!((major == 3 && minor == 3) || (major == 4 && minor >= 0 && minor <= 6))) {
            fprintf(stderr, "--pipe: #request setversion %s %s: not an OpenGL version GLava runs on (3.3, 4.0-4.6)\n",
                    s[0], s[1]);
            return false;
        }
    }
    if (!strcmp(name, "setfifoformat") && fifo_format(s[0]) < 0) {
        fprintf(stderr, "--pipe: #request setfifoformat: \"%s\" is none of %s\n", s[0], FIFO_FORMAT_NAMES);
        return false;
    }
    if (!strcmp(name, "setshaderversion")) {
        int v = p[0].i;
        if (!(v == 330 || (v >= 400 && v <= 460 && v % 10 == 0))) {
            fprintf(stderr, "--pipe: #request setshaderversion %s: not a GLSL version GLava's shaders use "
                    "(330, 400-460)\n", s[0]);
            return false;
        }
    }
    /* rd_new's checks between the buffer settings, against what the next reload would run with */
    if (!strcmp(name, "setbufsize") || !strcmp(name, "setsamplesize") || !strcmp(name, "setbufscale")) {
        const struct rd_overrides* o = r->gl->overrides;
        long bufsize    = kept_int(o, "setbufsize",    (long) r->bufsize_request);
        long samplesize = kept_int(o, "setsamplesize", (long) r->samplesize_request);
        long bufscale   = kept_int(o, "setbufscale",   (long) r->gl->bufscale);
        if (!strcmp(name, "setbufsize"))    bufsize    = p[0].i;
        if (!strcmp(name, "setsamplesize")) samplesize = p[0].i;
        if (!strcmp(name, "setbufscale"))   bufscale   = p[0].i;
        if (samplesize / 4 > bufsize || bufscale > bufsize) {
            fprintf(stderr, "--pipe: #request %s %s: setsamplesize %ld (%ld frames) and setbufscale %ld must fit in "
                    "setbufsize %ld\n", name, s[0], samplesize, samplesize / 4, bufscale, bufsize);
            return false;
        }
    }
    if (!strcmp(name, "mod") && r->gl->paths) {
        /* rd_new takes the module from the first shader path with its directory, which must have a 1.frag */
        const char* dir = NULL;
        struct stat st;
        for (const char** i = r->gl->paths; *i != NULL && !dir; ++i) {
            char cand[strlen(*i) + strlen(s[0]) + 2];
            snprintf(cand, sizeof(cand), "%s/%s", *i, s[0]);
            if (!stat(cand, &st) && S_ISDIR(st.st_mode)) {
                char first[sizeof(cand) + sizeof("/1." SHADER_EXT_FRAG)];
                snprintf(first, sizeof(first), "%s/1." SHADER_EXT_FRAG, cand);
                dir = stat(first, &st) ? "" : *i;
            }
        }
        if (!dir || !dir[0]) {
            fprintf(stderr, "--pipe: #request mod: no module '%s' (glava --list=modules lists them)\n", s[0]);
            return false;
        }
    }
    if (!strcmp(name, "timecycle") && !(p[0].f[0] >= 0.0F)) {
        fprintf(stderr, "--pipe: #request timecycle: %s is below 0\n", s[0]);
        return false;
    }
    if (!strcmp(name, "setbg")) {
        float c[4];
        float* ptrs[] = { &c[0], &c[1], &c[2], &c[3] };
        if (!ext_parse_color(s[0][0] == '#' ? s[0] + 1 : s[0], 2, ptrs)) {
            fprintf(stderr, "--pipe: #request setbg: not a color: \"%s\"\n", s[0]);
            return false;
        }
    }
    return true;
}

/* `#request NAME ARGS` (the text after the `#`): split the arguments at spaces (a "quoted" one keeps its
   spaces), check them against the request's format and apply it */
static void pipe_request(struct glava_renderer* r, char* text) {
    char* args[8];
    size_t argc = 0;
    char* p = text;
    while (*p == ' ') ++p;
    const char* name = p;
    while (*p && *p != ' ') ++p;
    size_t name_len = (size_t) (p - name);
    char* line = strdup(name); /* kept as the request's text, before the arguments are cut up */
    for (size_t e = strlen(line); e > 0 && line[e - 1] == ' '; --e) line[e - 1] = '\0';
    if (*p) *p++ = '\0';
    while (*p) {
        while (*p == ' ') ++p;
        if (!*p) break;
        if (argc == sizeof(args) / sizeof(*args)) {
            fprintf(stderr, "--pipe: #request %s: too many arguments\n", name);
            goto done;
        }
        if (*p == '"') {
            args[argc++] = ++p;
            while (*p && *p != '"') ++p;
            if (!*p) {
                fprintf(stderr, "--pipe: #request %s: unterminated quote\n", name);
                goto done;
            }
        } else {
            args[argc++] = p;
            while (*p && *p != ' ') ++p;
        }
        if (*p) *p++ = '\0';
    }
    const struct live_request* lr = live_requests;
    while (lr->name && strcmp(lr->name, name)) ++lr;
    /* any other request is kept for the next reload, once its arguments check out */
    const char* fmt = lr->name ? lr->fmt : NULL;
    for (const struct request_spec* sp = r->gl->request_specs; !fmt && sp && sp->name; ++sp)
        if (!strcmp(sp->name, name)) fmt = sp->fmt;
    if (!fmt) {
        if (!name_len)
            fprintf(stderr, "--pipe: #request needs a request name\n");
        else
            fprintf(stderr, "--pipe: #request %s: no such request (glava --list=requests lists them)\n", name);
        goto done;
    }
    size_t want = strlen(fmt);
    if (argc != want) {
        fprintf(stderr, "--pipe: #request %s takes %zu argument%s, got %zu\n", name, want, want == 1 ? "" : "s",
                argc);
        goto done;
    }
    union pipe_parsed parsed[8];
    for (size_t t = 0; t < want; ++t) {
        int type = fmt[t] == 'i' ? STDIN_TYPE_INT : fmt[t] == 'f' ? STDIN_TYPE_FLOAT
                 : fmt[t] == 'b' ? STDIN_TYPE_BOOL : STDIN_TYPE_NONE;
        /* no spaces in a quoted number: the text is kept for the reload, where rc.glsl's parser refuses them */
        if (type != STDIN_TYPE_NONE && (strchr(args[t], ' ') || !pipe_parse(type, args[t], &parsed[t]))) {
            fprintf(stderr, "--pipe: #request %s: argument %zu is not %s: \"%s\"\n", name, t + 1,
                    pipe_type_names[type], args[t]);
            goto done;
        }
    }
    /* one kept for the next reload must not end glava there: the checks the request handlers make (rd_new), and
       the requests that only work inside a module; a live request is kept too, so it gets the same checks */
    if (!pipe_request_valid(r, name, fmt, parsed, args))
        goto done;
    /* setopacity's modes are its only values (its handler ends glava on another); other requests' choices are
       suggestions for completion, so they are not checked here */
    const char* choices = !strcmp(name, "setopacity") ? cli_request_choices(name) : NULL;
    if (choices) {
        bool found = false;
        size_t alen = strlen(args[0]);
        for (const char* c = choices; *c && !found; ) {
            size_t clen = strcspn(c, " ");
            found = clen == alen && !strncmp(c, args[0], alen);
            c += clen;
            while (*c == ' ') ++c;
        }
        if (!found) {
            fprintf(stderr, "--pipe: #request %s: \"%s\" is not one of: %s\n", name, args[0], choices);
            goto done;
        }
    }
    if (!lr->name)
        keep_override(r->gl->overrides, line, name_len);
    else if (lr->apply(r, parsed, args)) {
        /* applied now: a reload that fails keeps it (glava.c rolls the overrides back to `applied`) */
        keep_override(r->gl->overrides, line, name_len);
        keep_override(r->gl->applied, line, name_len);
    }
done:
    free(line);
}

/* The length of the identifier `text` starts with, up to a space or the end; 0 when it is none */
static size_t define_name_len(const char* text) {
    size_t nlen = strcspn(text, " ");
    if (text[0] >= '0' && text[0] <= '9')
        return 0;
    for (size_t c = 0; c < nlen; ++c)
        if (!isalnum((unsigned char) text[c]) && text[c] != '_')
            return 0;
    return nlen;
}

/* `#define NAME VALUE`: NAME's value from the next reload on, like -D NAME=VALUE (VALUE may be empty) */
static void pipe_define(struct glava_renderer* r, char* text) {
    while (*text == ' ') ++text;
    size_t nlen = define_name_len(text);
    if (!nlen) {
        fprintf(stderr, "--pipe: #define needs a NAME (an identifier) and a VALUE: \"#define %s\"\n", text);
        return;
    }
    char* value = text + nlen;
    while (*value == ' ') ++value;
    for (size_t e = strlen(value); e > 0 && value[e - 1] == ' '; --e) value[e - 1] = '\0';
    struct rd_overrides* o = r->gl->overrides;
    if (!o) return;
    for (size_t t = 0; t < o->defines_sz; ++t) {
        if (strlen(o->define_names[t]) == nlen && !strncmp(o->define_names[t], text, nlen)) {
            free(o->define_values[t]);
            o->define_values[t] = strdup(value);
            return;
        }
    }
    o->define_names  = realloc(o->define_names,  sizeof(char*) * (o->defines_sz + 1));
    o->define_values = realloc(o->define_values, sizeof(char*) * (o->defines_sz + 1));
    o->define_names[o->defines_sz]  = strndup(text, nlen);
    o->define_values[o->defines_sz] = strdup(value);
    ++o->defines_sz;
}

/* `#undef NAME`: drops a `#define NAME` from the next reload on, so NAME has its -D value again, or the module's.
   One that was never defined is no mistake: a driver can drop every name it may have set */
static void pipe_undef(struct glava_renderer* r, char* text) {
    while (*text == ' ') ++text;
    size_t nlen = define_name_len(text);
    if (!nlen || text[nlen + strspn(text + nlen, " ")]) {
        fprintf(stderr, "--pipe: #undef takes one NAME (an identifier): \"#undef %s\"\n", text);
        return;
    }
    struct rd_overrides* o = r->gl->overrides;
    for (size_t t = 0; o && t < o->defines_sz; ++t) {
        if (strlen(o->define_names[t]) == nlen && !strncmp(o->define_names[t], text, nlen)) {
            free(o->define_names[t]);
            free(o->define_values[t]);
            --o->defines_sz;
            memmove(&o->define_names[t],  &o->define_names[t + 1],  sizeof(char*) * (o->defines_sz - t));
            memmove(&o->define_values[t], &o->define_values[t + 1], sizeof(char*) * (o->defines_sz - t));
            return;
        }
    }
}

/* `#reload`, or `#reload ID`: the ID (letters, digits and `._:-`) comes back in the reload's status event. Several in
   one frame are one reload, with the last ID given */
static void pipe_reload(struct glava_renderer* r, const char* text) {
    while (*text == ' ') ++text;
    size_t len = strcspn(text, " ");
    bool ok = !text[len + strspn(text + len, " ")];
    for (size_t c = 0; ok && c < len; ++c)
        ok = isalnum((unsigned char) text[c]) || strchr("._:-", text[c]);
    if (!ok || len >= sizeof(r->reload_id)) {
        fprintf(stderr, "--pipe: #reload takes at most an ID (up to %zu letters, digits and \"._:-\"): "
                "\"#reload %s\"\n", sizeof(r->reload_id) - 1, text);
        return;
    }
    if (len) {
        memcpy(r->reload_id, text, len);
        r->reload_id[len] = '\0';
    }
    /* glava.c reloads when the loop ends: the window and audio stay when the new settings allow it */
    __atomic_store_n(&r->reload_request, true,  __ATOMIC_SEQ_CST);
    __atomic_store_n(&r->alive,          false, __ATOMIC_SEQ_CST);
}

static bool command_word(const char* line, const char* word) {
    size_t n = strlen(word);
    return !strncmp(line, word, n) && (line[n] == ' ' || line[n] == '\0');
}

/* A --pipe line starting with `#`: a command when the word after it is one; false leaves the line to be
   read as a value (a color such as `#ff0000` for the default binding) */
static bool pipe_command(struct glava_renderer* r, char* line) {
    if (command_word(line, "#request")) {
        pipe_request(r, line + 8);
        return true;
    }
    if (command_word(line, "#define")) {
        pipe_define(r, line + 7);
        return true;
    }
    if (command_word(line, "#reload")) {
        pipe_reload(r, line + 7);
        return true;
    }
    if (command_word(line, "#undef")) {
        pipe_undef(r, line + 6);
        return true;
    }
    return false;
}

void rd_set_overrides(struct glava_renderer* r, struct rd_overrides* o, struct rd_overrides* applied) {
    r->gl->overrides = o;
    r->gl->applied   = applied;
}

static void pipe_poll(struct glava_renderer* r) {
    struct gl_data* gl = r->gl;
    static char     stdin_buf_store[4096] = {}; /* a line and its NUL */
    static char*    stdin_buf            = stdin_buf_store;
    static int      stdin_select         = STDIN_TYPE_NONE;
    static size_t   stdin_idx            = 0;
    static size_t   stdin_bind_off       = 0;
    static char*    stdin_name           = NULL;
    static size_t   stdin_name_len       = 0;
    static bool     stdin_long           = false;
    static bool     stdin_background     = false; /* the line sets --pipe=background */
    static union pipe_parsed stdin_parsed;

    if (!pipe_eof && (gl->stdin_type != STDIN_TYPE_NONE || gl->binds[0].name != NULL)) {
        int c;
        
        bool may_read = true;
        while ((c = pipe_getc(&may_read)) != PIPE_WAIT) {
            if (c != EOF && c != '\n') {
                if (c == '\r')
                    continue; /* CRLF input */
                if (c == '\t')
                    c = ' ';
                if (stdin_idx < (sizeof(stdin_buf_store) / sizeof(*stdin_buf_store)) - 1)
                    stdin_buf[stdin_idx++] = c;
                else if (!stdin_long) {
                    fprintf(stderr, "--pipe line longer than %zu characters, ignored: \"%.80s...\"\n",
                            sizeof(stdin_buf_store) - 1, stdin_buf_store);
                    stdin_long = true;
                }
            } else {
                if (stdin_idx == 0 || stdin_long)
                    goto reset;
                while (stdin_idx > 0 && stdin_buf[stdin_idx - 1] == ' ') --stdin_idx;
                stdin_buf[stdin_idx] = '\0';
                while (*stdin_buf == ' ') ++stdin_buf;
                if (stdin_buf[0] == '#' && pipe_command(r, stdin_buf))
                    goto reset;
                
                stdin_select = gl->stdin_type;

                if (gl->stdin_type == STDIN_TYPE_NONE) {
                    bool v     = false;
                    bool valid = false;
                    while (*stdin_buf == ' ') ++stdin_buf; /* advance to first char */
                    for (int h = 0; stdin_buf[h] != '\0'; ++h) {
                        int l;
                        if (!v && stdin_buf[h] == '=') {
                            for (l = h - 1; l >= 0; --l)
                                if (stdin_buf[l] != ' ')
                                    break;
                            stdin_name = stdin_buf;
                            stdin_name_len = l + 1;
                            v = true;
                        } else if (v && stdin_buf[h] != ' ') {
                            stdin_buf += h;
                            for (l = strlen(stdin_buf) - 1; stdin_buf[l] == ' '; --l);
                            stdin_buf[l + 1] = '\0';
                            valid = true;
                            break;
                        }
                    }
                    if ((stdin_name && stdin_name[0] == '\0') || (!valid && !v)) {
                        /* no assignment, just a default value */
                        stdin_name     = PIPE_DEFAULT;
                        stdin_name_len = sizeof(PIPE_DEFAULT) - 1;
                        valid = true;
                    }
                    if (!valid) {
                        fprintf(stderr, "Bad assignment format for \"%s\"\n", stdin_buf);
                        goto reset;
                    }
                    bool bound = false;
                    size_t u = 0;
                    stdin_background = false;
                    for (struct rd_bind* bd = gl->binds; bd->name != NULL; ++bd) {
                        /* the whole name: "fg" must not select "fg2" */
                        if (strlen(bd->name) == stdin_name_len && !strncmp(bd->name, stdin_name, stdin_name_len)) {
                            bound            = true;
                            stdin_bind_off   = u;
                            stdin_select     = bd->type;
                            stdin_background = !strcmp(bd->name, PIPE_BACKGROUND);
                            break;
                        }
                        ++u;
                    }
                    if (!bound) {
                        fprintf(stderr, "Variable name not bound: \"%.*s\"\n",
                                (int) stdin_name_len, stdin_name);
                        stdin_select = STDIN_TYPE_NONE;
                    }
                }
                
                bool parsed = false;
                if (stdin_select != STDIN_TYPE_NONE) {
                    parsed = pipe_parse(stdin_select, stdin_buf, &stdin_parsed);
                    if (!parsed) {
                        if (gl->stdin_type == STDIN_TYPE_NONE)
                            fprintf(stderr, "Bad %s value for \"%.*s\", ignored: \"%s\"\n",
                                    pipe_type_names[stdin_select], (int) stdin_name_len, stdin_name, stdin_buf);
                        else
                            fprintf(stderr, "Bad %s value, ignored: \"%s\"\n",
                                    pipe_type_names[stdin_select], stdin_buf);
                    }
                }
                if (parsed && stdin_background && gl->stdin_type == STDIN_TYPE_NONE) {
                    /* --pipe=background: the clear color, as setbg; no shader uniform */
                    gl->clear_color.r = stdin_parsed.f[0];
                    gl->clear_color.g = stdin_parsed.f[1];
                    gl->clear_color.b = stdin_parsed.f[2];
                    gl->clear_color.a = stdin_parsed.f[3];
                    gl->background_piped = true;
                    apply_clear_color(gl);
                    gl->idle_cleared = false; /* an idle-hidden window shows the new color */
                } else if (parsed) {
                    /* keep the newest value per binding; the stages upload it below */
                    struct pipe_value* pv = &gl->pipe_values[gl->stdin_type != STDIN_TYPE_NONE
                                                             ? gl->pipe_values_sz - 1 : stdin_bind_off];
                    pv->dirty = true;
                    pv->type  = stdin_select;
                    memcpy(&pv->v, &stdin_parsed, sizeof(pv->v));
                }
            reset:
                stdin_buf    = stdin_buf_store;
                stdin_buf[0] = '\0';
                stdin_idx    = 0;
                stdin_long   = false;
                stdin_name   = NULL;
                if (c == EOF) {
                    pipe_eof = true; /* stop polling a closed stdin */
                    break;
                }
            };
        }
    }
}

/* Once a second, whether a frame is drawn or not (idle, hidden behind a fullscreen window): follow the monitors,
   and keep the window where it is forced to be and above what covers it */
static void window_upkeep(struct gl_data* gl) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    double now = (double) ts.tv_sec + (double) ts.tv_nsec / 1e9;
    if (gl->upkeep_last != 0.0 && now - gl->upkeep_last < 1.0)
        return;
    bool first = gl->upkeep_last == 0.0;
    gl->upkeep_last = now;
    if (first)
        return; /* the window was just placed */

    /* a monitor added, removed or resized: place the window again (a monitor that is gone warns once,
       and the window stays where it is until it is back) */
    if (geometry_dynamic(gl))
        place_window(gl);

    /* Refresh window position and size if we are forcing it */
    if (gl->force_geometry) {
        gl->wcb->set_geometry(gl->w,
                              gl->geometry[0], gl->geometry[1],
                              gl->geometry[2], gl->geometry[3]);
    }

    if (gl->force_raised) {
        gl->wcb->raise(gl->w);
    } else if (gl->desktop_type && xwin_desktop_covered(gl->wcb, gl->w)) {
        /* a desktop shell (plasmashell) mapped its desktop window after this one: KWin stacks desktop
           windows in that order, so it hides GLava. Raising stays within the desktop layer */
        if (gl->verbose) printf("Another desktop window covers GLava: raising it\n");
        gl->wcb->raise(gl->w);
    }
}

/* Upload each channel's newest WAVE_SAMPLES samples, 0 to 1 around 0.5. They start where the left channel last rises
   through zero, so a steady tone stands still instead of sliding from frame to frame. */
#define WAVE_SAMPLES 1024
#define AVG_UNIT 3   /* the averaging pass's frames (16 at most): past the `prev`, audio_l and audio_r units, which
                        hold what the stage reads (offset from the channel's own, the left's covered the right's) */
#define WAVE_UNIT 40 /* texture units past any the audio passes use */
#define LAST_UNIT 42 /* after the two waves */
#define HALF_UNIT 43
static void wave_upload(struct gl_data* gl, const float* lb, const float* rb, size_t sz) {
    size_t n = sz < WAVE_SAMPLES ? sz : WAVE_SAMPLES, start = sz - n;
    size_t stop = start > WAVE_SAMPLES ? start - WAVE_SAMPLES : 0;
    for (size_t t = start; t > stop; --t) {
        if (lb[t - 1] < 0.0F && lb[t] >= 0.0F) {
            start = t;
            break;
        }
    }
    const float* src[2] = { lb, rb };
    float out[WAVE_SAMPLES];
    for (int ch = 0; ch < 2; ++ch) {
        for (size_t t = 0; t < n; ++t)
            out[t] = (src[ch][start + t] + 1.0F) / 2.0F;
        glActiveTexture(GL_TEXTURE0 + WAVE_UNIT + ch);
        update_1d_tex(gl->wave_tex[ch], n, out);
    }
}

#ifdef GLAVA_UNIX
/* glava can start before the session's compositor and copy the wallpaper in its place: once a second, see whether one
   runs by now, and reload for the window setopacity asks for */
static bool compositor_started(struct glava_renderer* r) {
    struct gl_data* gl = r->gl;
    struct timespec now;
    if (!gl->wait_compositor)
        return false;
    clock_gettime(CLOCK_MONOTONIC, &now);
    if (now.tv_sec == gl->compositor_checked.tv_sec)
        return false;
    gl->compositor_checked = now;
    if (!xwin_compositing(gl->wcb))
        return false;
    printf("A compositor started: reloading for setopacity \"native\"\n");
    fflush(stdout);
    gl->wait_compositor = false; /* once, should the reload fail */
    __atomic_store_n(&r->reload_request, true,  __ATOMIC_SEQ_CST);
    __atomic_store_n(&r->alive,          false, __ATOMIC_SEQ_CST);
    return true;
}
#endif

bool rd_update(struct glava_renderer* r, float* lb, float* rb, size_t bsz, bool modified) {
    struct gl_data* gl = r->gl;
    size_t t, a, fbsz = bsz * sizeof(float);
    if (modified) gl->audio_new = true;
    
    if (gl->wcb->should_close(gl->w)) {
        r->alive = false;
        return true;
    }

    window_upkeep(gl);

    #ifdef GLAVA_UNIX
    if (compositor_started(r))
        return true;
    #endif

    /* Stop rendering if the backend has some reason not to render (minimized, obscured) */
    if (!gl->wcb->should_render(gl->w)) {
        pipe_poll(r);
        return false;
    }
    
    /* Stop rendering when fullscreen windows are focused */
    if (gl->check_fullscreen != FULLSCREEN_IGNORE
        && !xwin_should_render(gl->wcb, gl->w, gl->check_fullscreen == FULLSCREEN_COVERED)) {
        pipe_poll(r);
        return false;
    }

    /* the rate of the audio textures (setbufscale averages samples together), for SAMPLE_LOW_HZ and SAMPLE_HIGH_HZ */
    const float audio_rate = (float) (r->rate_used ? r->rate_used : (unsigned int) r->rate_request)
        / (float) (gl->bufscale ? gl->bufscale : 1);
    float cursor_x = -1.0F, cursor_y = -1.0F;
    bool cursor_read = false;

    bool bg_new = gl->copy_desktop && gl->wcb->bg_changed(gl->w);
    if (bg_new) gl->bg_stale = true; /* reading it cleared the flag, and a hidden window copies nothing until sound returns */

    /* Idle (input silent for setidle seconds, the visuals have settled): skip the frame
       unless the window needs a redraw */
    if (r->idle && !gl->test_mode) {
        int iw, ih, ix, iy;
        gl->wcb->get_fbsize(gl->w, &iw, &ih);
        gl->wcb->get_pos(gl->w, &ix, &iy);
        bool damaged = gl->wcb->damaged(gl->w); /* read once: it clears the flag */
        bool redraw = damaged || bg_new
            || iw != gl->lww || ih != gl->lwh || ix != gl->lwx || iy != gl->lwy;
        if (gl->idle_hide) {
            /* show only the background color (transparent with native transparency) until sound returns;
               clear again when the window changes. Not lww/lwh: the stages resize when rendering resumes. */
            bool moved = iw != gl->idle_geom[0] || ih != gl->idle_geom[1]
                || ix != gl->idle_geom[2] || iy != gl->idle_geom[3];
            if (!gl->idle_cleared || moved || damaged || bg_new) {
                glBindFramebuffer(GL_FRAMEBUFFER, 0);
                glViewport(0, 0, iw, ih);
                apply_clear_color(gl);
                glClear(GL_COLOR_BUFFER_BIT);
                gl->wcb->swap_buffers(gl->w);
                gl->idle_cleared = true;
                gl->idle_geom[0] = iw; gl->idle_geom[1] = ih;
                gl->idle_geom[2] = ix; gl->idle_geom[3] = iy;
            }
            pipe_poll(r); /* the values wait, dirty, for the next drawn frame */
            return false;
        }
        if (!redraw && !pipe_eof && (gl->stdin_type != STDIN_TYPE_NONE || gl->binds[0].name != NULL))
            redraw = pipe_readable(); /* --pipe input changes uniforms */
        /* the vu and peak levels still falling (a meter's peak held, then dropping 20 dB a second) */
        if (!redraw && gl->wants_bands && !bands_settled(&gl->bands))
            redraw = true;
        if (!redraw)
            return false;
    }
    gl->idle_cleared = false;

    /* the bass, mid, high and beat uniforms, from the newest samples, once a frame */
    if (gl->wants_bands) {
        struct timespec bt;
        clock_gettime(CLOCK_MONOTONIC, &bt);
        double bnow = (double) bt.tv_sec + (double) bt.tv_nsec / 1e9;
        float dt = gl->bands_last == 0.0 ? 0.0F : (float) (bnow - gl->bands_last);
        gl->bands_last = bnow;
        gl->bands.input_gain = r->autogain_applied;
        bands_update(&gl->bands, lb, rb, bsz, r->rate_used ? r->rate_used : (unsigned int) r->rate_request, dt, modified);
    }

    /* the wave_l and wave_r uniforms: before anything below scales or transforms the samples in place */
    if (gl->wave_tex[0] && (modified || !gl->wave_ready)) {
        wave_upload(gl, lb, rb, bsz);
        gl->wave_ready = true;
    }

    /* Force disable interpolation if the update rate is close to or higher than the frame rate */
    float uratio = (gl->ur / gl->fr); /* update : framerate ratio */
    MUTABLE bool old_interpolate = gl->interpolate;
    gl->interpolate = uratio <= 0.9F ? old_interpolate : false;

    /* Perform buffer scaling */
    size_t nsz = gl->bufscale > 1 ? (bsz / gl->bufscale) : 0;
    if (nsz > gl->scaled_sz) {
        float* grown = realloc(gl->scaled, nsz * 2 * sizeof(float));
        if (grown) {
            gl->scaled    = grown;
            gl->scaled_sz = nsz;
        }
    }
    if (nsz > 0 && nsz <= gl->scaled_sz) { /* without the memory, this frame is drawn unscaled */
        float* nlb = gl->scaled, * nrb = gl->scaled + nsz;
        float accum;
        /* Only with new audio: the CPU transforms below work in place and run only then, so between audio
           updates the scaled buffers keep the last transformed result (rebuilt from the raw samples, they
           drew the waveform on those frames: a spectrum flickering with the wave, setaccelfft false) */
        bool rebuild = modified || gl->scaled_n != nsz;
        gl->scaled_n = nsz;
        if (rebuild)
        for (t = 0; t < nsz; ++t) {
            accum = 0.0F;
            for (a = 0; a < gl->bufscale; ++a) {
                accum += lb[(t * gl->bufscale) + a];
            }
            accum /= (float) gl->bufscale;
            nlb[t] = accum;
        }
        if (rebuild)
        for (t = 0; t < nsz; ++t) {
            accum = 0.0F;
            for (a = 0; a < gl->bufscale; ++a) {
                accum += rb[(t * gl->bufscale) + a];
            }
            accum /= (float) gl->bufscale;
            nrb[t] = accum;
        }
        lb = nlb;
        rb = nrb;
        bsz = nsz;
        fbsz = bsz * sizeof(float);
    }

    /* Linear interpolation */
    float * ilb = NULL, * irb = NULL;
    if (gl->interpolate) {
        ilb = gl->interpolate_buf[IB_WORK_LEFT ];
        irb = gl->interpolate_buf[IB_WORK_RIGHT];
        for (t = 0; t < bsz; ++t) {
            /* Obtain start/end values at this index for left & right buffers */
            float
                ilbs = gl->interpolate_buf[IB_START_LEFT ][t],
                ilbe = gl->interpolate_buf[IB_END_LEFT   ][t],
                irbs = gl->interpolate_buf[IB_START_RIGHT][t],
                irbe = gl->interpolate_buf[IB_END_RIGHT  ][t],
                mod  = uratio * gl->kcounter; /* modifier for this frame */
            if (mod > 1.0F) mod = 1.0F;
            ilb[t] = ilbs + ((ilbe - ilbs) * mod);
            irb[t] = irbs + ((irbe - irbs) * mod);
        }
    }
    
    int ww, wh, wx, wy;
    gl->wcb->get_fbsize(gl->w, &ww, &wh);
    gl->wcb->get_pos(gl->w, &wx, &wy);
    
    /* Resize screen textures if needed */
    if (ww != gl->lww || wh != gl->lwh) {
        for (t = 0; t < gl->stages_sz; ++t) {
            if (gl->stages[t].indirect) {
                setup_sfbo(&gl->stages[t], ww, wh);
            }
        }
        if (gl->test_mode)
            setup_sfbo(&gl->off_sfbo, ww, wh);
        if (gl->images_sz)
            images_resize(gl, ww, wh);
    }

    /* Resize and grab new background data if needed */
    if (gl->copy_desktop && (gl->bg_stale
                             || ww != gl->lww || wh != gl->lwh
                             || wx != gl->lwx || wy != gl->lwy)) {
        gl->bg_tex = xwin_copyglbg(r, gl->bg_tex);
        gl->bg_stale = false;
    }

    gl->lwx = wx;
    gl->lwy = wy;
    gl->lww = ww;
    gl->lwh = wh;
    
    glViewport(0, 0, ww, wh);
    
    
    pipe_poll(r);

    if (gl->images_sz)
        images_bind(gl);

    struct gl_sfbo* prev = NULL;

    /* The texture each audio channel's transforms ended in this frame, by texture position; 0 before the first
       stage that binds it */
    MUTABLE GLuint  audio_ready_s[3] = { 0 };
    MUTABLE GLuint* audio_ready      = audio_ready_s;

    /* Iterate through each rendering stage (shader) */
    
    for (t = 0; t < gl->stages_sz; ++t) {

        /* Current shader program */
        struct gl_sfbo* current = &gl->stages[t];

        if (!current->shader || (current->nativeonly && !gl->premultiply_alpha))
            continue;
        
        if (current->indirect && current->keeps_last) { /* the frame it drew before is `last`, and it draws over the older */
            GLuint tex = current->tex, fbo = current->fbo;
            current->tex = current->last_tex; current->last_tex = tex;
            current->fbo = current->last_fbo; current->last_fbo = fbo;
        }

        /* Bind framebuffer if this is not the final pass */
        if (current->indirect)
            glBindFramebuffer(GL_FRAMEBUFFER, current->fbo);
        else if (gl->test_mode)
            glBindFramebuffer(GL_FRAMEBUFFER, gl->off_sfbo.fbo);
        
        glClear(GL_COLOR_BUFFER_BIT);
        
        if (!current->indirect && gl->copy_desktop) {
            /* Shader to flip texture and override alpha channel.
               This is embedded since we don't need any GLSL preprocessing here */
            static const char* frag_shader =
                "uniform sampler2D tex;"                                                             "\n"
                "uniform ivec2 screen;"                                                              "\n"
                "out vec4 fragment;"                                                                 "\n"
                "in vec4 gl_FragCoord;"                                                              "\n"
                "void main() {"                                                                      "\n"
                "    fragment = texelFetch(tex, ivec2(gl_FragCoord.x, "                              "\n"
                "                       screen.y - gl_FragCoord.y), 0);"                             "\n"
                "    fragment.a = 1.0F;"                                                             "\n"
                "}"                                                                                  "\n";
            if (!gl->bg_setup) {
                gl->bg_prog = shaderlink("the background overlay", shaderload(NULL, GL_VERTEX_SHADER, VERTEX_SHADER_SRC,
                                                    NULL, NULL, NULL, 330, true, NULL, gl),
                                         shaderload(NULL, GL_FRAGMENT_SHADER, frag_shader,
                                                    NULL, NULL, NULL, 330, true, NULL, gl));
                gl->bg_utex   = glGetUniformLocation(gl->bg_prog, "tex");
                gl->bg_screen = glGetUniformLocation(gl->bg_prog, "screen");
                glBindFragDataLocation(gl->bg_prog, 1, "fragment");
                gl->bg_setup = true;
            }
            glUseProgram(gl->bg_prog);
            glActiveTexture(GL_TEXTURE0);
            glBindTexture(GL_TEXTURE_2D, gl->bg_tex);
            glUniform2i(gl->bg_screen, (GLint) ww, (GLint) wh);
            glUniform1i(gl->bg_utex, 0);
            /* We need to disable blending, we might read in bogus alpha values due
               to how we obtain the background texture (format is four byte `rgb_`, 
               where the last value is skipped) */
            if (!gl->premultiply_alpha) glDisable(GL_BLEND);
            drawoverlay(&gl->overlay);
            if (!gl->premultiply_alpha) glEnable(GL_BLEND);
            glUseProgram(0);
        }
        
        /* Select the program associated with this pass */
        glUseProgram(current->shader);
        if (current->rate_uniform != -1)
            glUniform1f(current->rate_uniform, audio_rate);

        /* Pass the --pipe values parsed this frame; uniforms belong to each stage's program */
        for (size_t p = 0; p < gl->pipe_values_sz; ++p) {
            struct pipe_value* pv = &gl->pipe_values[p];
            if (!pv->dirty)
                continue;
            GLuint handle = p == gl->pipe_values_sz - 1 ? current->stdin_uniform : current->pipe_uniforms[p];
            switch (pv->type) {
                case STDIN_TYPE_BOOL:  glUniform1i(handle, (int) pv->v.b);                                break;
                case STDIN_TYPE_INT:   glUniform1i(handle, pv->v.i);                                      break;
                case STDIN_TYPE_FLOAT: glUniform1f(handle, pv->v.f[0]);                                   break;
                case STDIN_TYPE_VEC2:  glUniform2f(handle, pv->v.f[0], pv->v.f[1]);                       break;
                case STDIN_TYPE_VEC3:  glUniform3f(handle, pv->v.f[0], pv->v.f[1], pv->v.f[2]);           break;
                case STDIN_TYPE_VEC4:  glUniform4f(handle, pv->v.f[0], pv->v.f[1], pv->v.f[2], pv->v.f[3]); break;
                default: break;
            }
            if (p != gl->pipe_values_sz - 1)
                glUniform1i(current->pipe_set_uniforms[p], 1); /* the value replaces the binding's default */
        }
        
        bool prev_bound = false;
        
        /* Iterate through each uniform binding, transforming and passing the 
           data into the shader. */
        
        MUTABLE size_t b;
        for (b = 0; b < current->binds_sz; ++b) {
            struct gl_bind* bind = &current->binds[b];
            
            /* Handle transformations and bindings for 1D samplers */
            INLINE(void, handle_audio)(GLuint tex, float* buf, float* ubuf,
                                        size_t sz, int offset, bool audio) {
                glUniform1i(bind->uniform, offset);
                if (audio_ready[offset]) { /* a stage before this one, or this one, prepared it */
                    glActiveTexture(GL_TEXTURE0 + offset);
                    glBindTexture(GL_TEXTURE_1D, audio_ready[offset]);
                    return;
                }
                struct gl_bind* bind = gl->audio_owner[offset - 1];
                size_t c = bind->t_base;
                    
                bool set_opt = false; /* if bind->optimize_fft was set this frame */
                
                /* Only apply transformations if the buffers we were given are newly copied */
                if (modified) {
                    size_t t, tm = 0;
                    struct gl_sampler_data d = {
                        .buf = buf, .sz = sz
                    };
                    
                    for (t = 0; t < bind->t_sz; ++t) {
                        void (*apply)(struct gl_data*, void**, void*) = bind->transformations[t];
                        if (apply != NULL) {
                            if (gl->accel_fft) {
                                if (apply == transform_fft && !bind->optimize_fft) {
                                    bind->optimize_fft = true;
                                    set_opt = true;
                                    tm = t;
                                } else {
                                    /* Valid transformation after fft, no longer worth
                                       pushing to the GPU. */
                                    if (bind->optimize_fft) {
                                        transform_fft(gl, &gl->t_data[c - 1], &d);
                                        transform_gravity(gl, &gl->t_data[c + 1], &d);
                                        transform_average(gl, &gl->t_data[c + 2], &d);
                                        c += 2;
                                        bind->optimize_fft = false;
                                        set_opt = false;
                                    }
                                    apply(gl, &gl->t_data[c], &d);
                                }
                            } else {
                                apply(gl, &gl->t_data[c], &d);
                                if (apply == transform_fft) {
                                    transform_gravity(gl, &gl->t_data[c + 1], &d);
                                    transform_average(gl, &gl->t_data[c + 2], &d);
                                    c += 2;
                                }
                            }
                        }
                        ++c; /* Index for transformation data (note: change if new
                                transform types are added) */
                    }
                    if (set_opt) {
                        /* Force CPU interpolation off if we are pushing fft to the GPU,
                           as it requires the buffer data on system memory is updated with
                           transformation data (and is quite slow) */
                        if (old_interpolate)
                            gl->interpolate_glsl = true;
                        old_interpolate = false;
                        gl->interpolate = false;
                        /* Minor microptimization: truncate transforms if we're optimizing
                           the tailing FFT transform type, since we don't actually apply
                           them at this point. */
                        bind->t_sz = tm;
                    }
                }
                
                /* The FFT works in place: without new audio, buf holds the last frame's output, and its FFT
                   would be drawn (setavgframes 1). The GPU passes below reuse their last result then. */
                if (bind->optimize_fft && modified) {
                    transform_fft(gl, &gl->t_data[c],
                                  &((struct gl_sampler_data) { .buf = buf, .sz = sz } ));
                }
                
                glActiveTexture(GL_TEXTURE0 + offset);

                /* Between audio updates the samples are the same, unless they are interpolated: the textures of the
                   last frame are kept then */
                bool steps = gl->interpolate && !bind->optimize_fft;
                bool fresh = gl->audio_new || steps || bind->interpolated || !bind->drawn || gl->test_mode;
                bind->drawn        = true;
                bind->interpolated = steps;
                
                /* Update texture with our data */
                if (bind->optimize_fft ? modified : fresh)
                    update_1d_tex(tex, sz, gl->interpolate ? (ubuf ? ubuf : buf) : buf);
                
                /* The GLSL passes below draw with their own programs into 1D framebuffers */
                bool moved = false;
                
                /* Apply audio-specific transformations in GLSL, if enabled */
                if (bind->optimize_fft) {
                    struct sm_fb* av       = &bind->av;
                    struct sm_fb* gr_store = &bind->gr_store;
                    struct gr_fb* gr       = &bind->gr;
                    if (modified) {
                        moved = true;
                        if (gr->out == NULL) {
                            gr->out    = calloc(gl->avg_frames, sizeof(struct sm_fb));
                            gr->out_sz = gl->avg_frames;
                        }
                        bind_1d_fbo(gr_store, sz);
                        
                        /* Do the gravity storage computation with GL_MAX */
                        glUseProgram(gl->p_prog);
                        glActiveTexture(GL_TEXTURE0 + offset);
                        glBindTexture(GL_TEXTURE_1D, tex);
                        glUniform1i(gl->p_utex, offset);
                        if (gl->premultiply_alpha) glEnable(GL_BLEND);
                        glBlendEquation(GL_MAX);
                        glViewport(0, 0, sz, 1);
                        drawoverlay(&gl->overlay);
                        glViewport(0, 0, ww, wh);
                        glBlendEquation(GL_FUNC_ADD);
                        if (gl->premultiply_alpha) glDisable(GL_BLEND);
                        tex = gr_store->tex;
                        
                        /* We are using this barrier extension so we can apply
                           transformations in-place using a single texture buffer.
                           Without this, we would need to double-buffer our textures
                           and perform pointless copies. Use the core (4.5) entry point
                           when available; without either, skip the barrier rather than
                           calling a NULL pointer (in-place results may then be stale). */
                        if (GLAD_GL_VERSION_4_5)
                            glTextureBarrier();
                        else if (GLAD_GL_NV_texture_barrier)
                            glTextureBarrierNV();
                        else {
                            static bool warned = false;
                            if (!warned) {
                                fprintf(stderr, "WARNING: no texture barrier support (GL 4.5 or "
                                        "GL_NV_texture_barrier), transforms may show artifacts\n");
                                warned = true;
                            }
                        }
                        
                        /* Apply gravity */
                        glUseProgram(gl->gr_prog);
                        glActiveTexture(GL_TEXTURE0 + offset);
                        glBindTexture(GL_TEXTURE_1D, tex);
                        glUniform1i(gl->gr_utex, offset);
                        glUniform1f(gl->gr_udiff, gl->gravity_step * (1.0F / gl->ur));
                        if (!gl->premultiply_alpha) glDisable(GL_BLEND);
                        glViewport(0, 0, sz, 1);
                        drawoverlay(&gl->overlay);
                        glViewport(0, 0, ww, wh);
                        
                        /* Average, for one frame too: this sets the height (AVG_GAIN) */
                        /* Write gravity buffer to output frames as if they are a
                           circular buffer. This prevents needless texture shifts */
                        struct sm_fb* out_frame = &gr->out[gr->out_idx];
                        bind_1d_fbo(out_frame, sz);
                        glUseProgram(gl->p_prog);
                        glActiveTexture(GL_TEXTURE0 + offset);
                        glBindTexture(GL_TEXTURE_1D, tex);
                        glUniform1i(gl->p_utex, offset);
                        glViewport(0, 0, sz, 1);
                        drawoverlay(&gl->overlay);
                        glViewport(0, 0, ww, wh);
                        
                        /* Read circular buffer into averaging shader */
                        bind_1d_fbo(av, sz);
                        glUseProgram(gl->av_prog);
                        for (int t = 0; t < (int) gr->out_sz; ++t) {
                            GLuint c_off = AVG_UNIT + t;
                            glActiveTexture(GL_TEXTURE0 + c_off);
                            /* Textures are bound in descending order, such that
                               t0 is the most recent, and t[max - 1] is the last. */
                            int fr = gr->out_idx - t;
                            if (fr < 0)
                                fr = gr->out_sz + fr;
                            glBindTexture(GL_TEXTURE_1D, gr->out[fr].tex);
                            glUniform1i(gl->av_utex[t], c_off);
                        }
                        glViewport(0, 0, sz, 1);
                        drawoverlay(&gl->overlay);
                        glViewport(0, 0, ww, wh);
                        ++gr->out_idx;
                        if (gr->out_idx >= gr->out_sz)
                            gr->out_idx = 0;
                        tex = av->tex;
                        if (!gl->premultiply_alpha) glEnable(GL_BLEND);
                        
                    } else {
                        /* No audio buffer update: use the last average */
                        tex = av->tex;
                    }
                }
                
                /* Apply pre-smoothing shader pass if configured */
                if (audio && gl->smooth_pass) {
                    
                    /* Allocate and setup our per-bind data, if needed */
                    struct sm_fb* sm = &bind->sm;
                    if (fresh) {
                        bind_1d_fbo(sm, sz);
                    
                        glUseProgram(gl->sm_prog);
                        glActiveTexture(GL_TEXTURE0 + offset);
                        glBindTexture(GL_TEXTURE_1D, tex);
                        glUniform1i(gl->sm_uw, sz);  /* target texture width */
                        glUniform1i(gl->sm_usz, sz); /* source texture width */
                        glUniform1i(gl->sm_utex, offset);
                        glUniform1f(gl->sm_urate, audio_rate);
                        if (!gl->premultiply_alpha) glDisable(GL_BLEND);
                        glViewport(0, 0, sz, 1);
                        drawoverlay(&gl->overlay);
                        glViewport(0, 0, ww, wh);
                        if (!gl->premultiply_alpha) glEnable(GL_BLEND);
                        moved = true;
                    }

                    tex = sm->tex; /* replace input texture with our processed one */
                }
                
                /* Return state: the stage's program and framebuffer (also without the smoothing pass, after the
                   gravity and averaging passes alone) */
                if (moved) {
                    glUseProgram(current->shader);
                    if (current->indirect)
                        glBindFramebuffer(GL_FRAMEBUFFER, current->fbo);
                    else if (gl->test_mode)
                        glBindFramebuffer(GL_FRAMEBUFFER, gl->off_sfbo.fbo);
                    else glBindFramebuffer(GL_FRAMEBUFFER, 0);
                }
                
                glActiveTexture(GL_TEXTURE0 + offset);
                glBindTexture(GL_TEXTURE_1D, tex);
                audio_ready[offset] = tex;
            }; /* <-- this pesky semicolon is only required in clang because of how blocks work */

            /* Handle each binding source; only bother to handle transformations
               for 1D samplers, since that's the only transformation type that
               (currently) exists. */
            switch (bind->src_type) {
                case SRC_PREV:
                    /* bind texture and pass it to the shader uniform if we need to pass
                       the sampler from the previous pass */
                    if (!prev_bound && prev != NULL) {
                        glActiveTexture(GL_TEXTURE0);
                        glBindTexture(GL_TEXTURE_2D, prev->tex);
                        prev_bound = true;
                    }
                    glUniform1i(bind->uniform, 0);
                    break;
                case SRC_LAST:
                    glActiveTexture(GL_TEXTURE0 + LAST_UNIT);
                    glBindTexture(GL_TEXTURE_2D, current->last_tex);
                    glUniform1i(bind->uniform, LAST_UNIT);
                    break;
                case SRC_HALF:     glUniform1i(bind->uniform, HALF_UNIT);                 break; /* bound once drawn */
                case SRC_AUDIO_L:  handle_audio(gl->audio_tex_l, lb, ilb, bsz, 1, true); break;
                case SRC_AUDIO_R:  handle_audio(gl->audio_tex_r, rb, irb, bsz, 2, true); break;
                case SRC_AUDIO_SZ: glUniform1i(bind->uniform, bsz);                       break;
                case SRC_SCREEN:   glUniform2i(bind->uniform, (GLint) ww, (GLint) wh);    break;
                case SRC_CURSOR: {
                    if (!cursor_read) { /* once a frame: it asks the X server */
                        int px, py;
                        if (gl->wcb->get_cursor(gl->w, &px, &py) && px >= 0 && py >= 0 && px < ww && py < wh) {
                            cursor_x = (float) px + 0.5F;
                            cursor_y = (float) (wh - 1 - py) + 0.5F;
                        }
                        cursor_read = true;
                    }
                    glUniform2f(bind->uniform, cursor_x, cursor_y);
                    break;
                }
                case SRC_TIME:     glUniform1f(bind->uniform, (GLfloat) gl->time);        break;
                case SRC_BASS:     glUniform1f(bind->uniform, gl->bands.bass);            break;
                case SRC_MID:      glUniform1f(bind->uniform, gl->bands.mid);             break;
                case SRC_HIGH:     glUniform1f(bind->uniform, gl->bands.high);            break;
                case SRC_BEAT:     glUniform1f(bind->uniform, gl->bands.beat);            break;
                case SRC_CYCLES:   glUniform1f(bind->uniform, gl->cycles);                break;
                case SRC_TIMECYCLE: glUniform1f(bind->uniform, gl->timecycle);            break;
                case SRC_VU_L:     glUniform1f(bind->uniform, gl->bands.vu_db[0]);       break;
                case SRC_VU_R:     glUniform1f(bind->uniform, gl->bands.vu_db[1]);       break;
                case SRC_PEAK_L:   glUniform1f(bind->uniform, gl->bands.peak_db[0]);     break;
                case SRC_PEAK_R:   glUniform1f(bind->uniform, gl->bands.peak_db[1]);     break;
                case SRC_WAVE_L:
                case SRC_WAVE_R: {
                    int ch = bind->src_type == SRC_WAVE_R;
                    glActiveTexture(GL_TEXTURE0 + WAVE_UNIT + ch);
                    glBindTexture(GL_TEXTURE_1D, gl->wave_tex[ch]);
                    glUniform1i(bind->uniform, WAVE_UNIT + ch);
                    break;
                }
            }
        }
        
        /* Its half-size picture first, which the stage then reads. Not blended: it is stored as written */
        if (current->draws_half) {
            glActiveTexture(GL_TEXTURE0 + HALF_UNIT);
            glBindTexture(GL_TEXTURE_2D, 0); /* the one drawn to must not be read */
            setup_half(current, ww, wh);
            glBindTexture(GL_TEXTURE_2D, 0);
            glBindFramebuffer(GL_FRAMEBUFFER, current->half_fbo);
            glViewport(0, 0, current->half_w, current->half_h);
            if (!gl->premultiply_alpha) glDisable(GL_BLEND);
            if (current->half_uniform != -1) glUniform1i(current->half_uniform, 1);
            drawoverlay(&gl->overlay);
            if (current->half_uniform != -1) glUniform1i(current->half_uniform, 0);
            if (!gl->premultiply_alpha) glEnable(GL_BLEND);
            glViewport(0, 0, ww, wh);
            glBindFramebuffer(GL_FRAMEBUFFER, current->indirect ? current->fbo : gl->test_mode ? gl->off_sfbo.fbo : 0);
            glActiveTexture(GL_TEXTURE0 + HALF_UNIT);
            glBindTexture(GL_TEXTURE_2D, current->half_tex);
        }

        /* The window pass with native transparency, where blending is otherwise off: draw the premultiplied result
           over the background it was cleared to instead of replacing it, so setbg and --pipe=background show where
           the module leaves the window transparent. Over a transparent background this changes nothing. */
        bool over_bg = !current->indirect && gl->premultiply_alpha && gl->clear_color.a > 0.0F;
        if (over_bg) {
            glEnable(GL_BLEND);
            glBlendFunc(GL_ONE, GL_ONE_MINUS_SRC_ALPHA);
        }
        /* Without native transparency blending is on for the window pass (straight alpha over the cleared window),
           but a stage drawing into its texture must store what it wrote: blended onto the cleared texture, its color
           was multiplied by its alpha and its alpha by itself, and the next stage (bloom, circle's second pass) read
           a 25% opaque red as 1.6% */
        bool store_straight = current->indirect && !gl->premultiply_alpha;
        if (store_straight)
            glDisable(GL_BLEND);
        drawoverlay(&gl->overlay); /* Fullscreen quad (actually just two triangles) */
        if (store_straight)
            glEnable(GL_BLEND);
        if (over_bg)
            glDisable(GL_BLEND);
        /* the next stage reads what this one stored in the images */
        if (gl->images_sz)
            glMemoryBarrier(GL_SHADER_IMAGE_ACCESS_BARRIER_BIT);

        /* Reset some state */
        if (current->indirect) {
            if (gl->test_mode)
                glBindFramebuffer(GL_FRAMEBUFFER, gl->off_sfbo.fbo);
            else
                glBindFramebuffer(GL_FRAMEBUFFER, 0);
        }
        glUseProgram(0);

        prev = current;
    }
    for (size_t p = 0; p < gl->pipe_values_sz; ++p)
        gl->pipe_values[p].dirty = false; /* every stage has the --pipe values now */

    /* Push and copy buffer if we need to interpolate from it later */
    if (gl->interpolate && modified) {
        memcpy(gl->interpolate_buf[IB_START_LEFT ], gl->interpolate_buf[IB_END_LEFT ], fbsz);
        memcpy(gl->interpolate_buf[IB_START_RIGHT], gl->interpolate_buf[IB_END_RIGHT], fbsz);
        memcpy(gl->interpolate_buf[IB_END_LEFT   ], lb, fbsz);
        memcpy(gl->interpolate_buf[IB_END_RIGHT  ], rb, fbsz);
    }

    /* Swap buffers, handle events, etc. (vsync is potentially included here, too) */
    gl->wcb->swap_buffers(gl->w);

    double duration = gl->wcb->get_time(gl->w); /* frame execution time */

    /* Handling sleeping (to meet target framerate) */
    if (gl->rate > 0) {
        double target = 1.0 / (double) gl->rate; /* 1 / freq = time per frame */
        if (duration >= 0 && duration < target) { /* never more than one frame's sleep */
            double sleep = target - duration;
            struct timespec tv = {
                .tv_sec = (time_t) floor(sleep),
                .tv_nsec = (long) (double) ((sleep - floor(sleep)) * 1000000000.0)
            };
            nanosleep(&tv, NULL);
            duration = target; /* update duration to reflect our sleep time */
        }
    }

    /* Handle counters and print FPS counter (if needed) */

    /* the `time` uniform: seconds since the first frame, wrapping at `timecycle`. Wall-clock time from
       the monotonic clock, so it runs at the same speed whatever the frame rate, and moves on while
       rendering is paused. */
    struct timespec mono;
    clock_gettime(CLOCK_MONOTONIC, &mono);
    double now = (double) mono.tv_sec + (double) mono.tv_nsec / 1e9;
    if (gl->time_start == 0.0)
        gl->time_start = now;
    double elapsed = now - gl->time_start;
    /* timecycle 0: never wraps (as upstream, whose `time -= timecycle` then took off nothing) */
    gl->time   = gl->timecycle > 0.0F ? (float) fmod(elapsed, (double) gl->timecycle) : (float) elapsed;
    gl->cycles = gl->timecycle > 0.0F ? (float) floor(elapsed / (double) gl->timecycle) : 0.0F;
    gl->audio_new = false;
    ++gl->fcounter;           /* increment frame counter                          */
    if (modified) {           /* if this is an update/key frame                   */
        ++gl->ucounter;       /*   increment update frame counter                 */
        gl->kcounter = 0;     /*   reset keyframe counter (for interpolation)     */
    } else ++gl->kcounter;    /* increment keyframe counter otherwise             */
    gl->tcounter += duration; /* timer counter, measuring when a >1s has occurred */
    if (gl->tcounter >= 1.0) {
        gl->fr = gl->fcounter / gl->tcounter; /* frame rate (FPS)     */
        gl->ur = gl->ucounter / gl->tcounter; /* update rate (UPS)    */
        if (gl->print_fps) {                  /* print FPS            */
            #ifdef GLAVA_DEBUG
            printf("FPS: %.2f, UPS: %.2f, time: %.2f\n",
                   (double) gl->fr, (double) gl->ur, (double) gl->time);
            #else
            printf("FPS: %.2f, UPS: %.2f\n",
                   (double) gl->fr, (double) gl->ur);
            #endif
            fflush(stdout); /* a file or a pipe is block-buffered: report each second as it comes */
        }
        gl->tcounter = 0;                     /* reset timer          */
        gl->fcounter = 0;                     /* reset frame counter  */
        gl->ucounter = 0;                     /* reset update counter */
        
    }

    /* Restore interpolation settings */
    gl->interpolate = old_interpolate;
    
    return true;
}

#ifdef GLAVA_DEBUG
bool rd_test_evaluate(struct glava_renderer* r) {
    int w, h;
    struct gl_data* gl = r->gl;
    gl->wcb->get_fbsize(gl->w, &w, &h);
    printf("Reading pixels from final framebuffer (%dx%d)\n", w, h);
    float margin = 1.0 / (255.0F * 2.0F);
    float eval[4] = {
        gl->test_eval_color.r,
        gl->test_eval_color.g,
        gl->test_eval_color.b,
        gl->test_eval_color.a
    };
    bool err = false;
    for (int x = 0; x < w; ++x) {
        for (int y = 0; y < h; ++y) {
            float ret[4];
            glReadPixels(x, y, 1, 1, GL_RGBA, GL_FLOAT, &ret);
            if (ret[0] < eval[0] - margin || ret[0] > eval[0] + margin ||
                ret[1] < eval[1] - margin || ret[1] > eval[1] + margin ||
                ret[2] < eval[2] - margin || ret[2] > eval[2] + margin ||
                ret[3] < eval[3] - margin || ret[3] > eval[3] + margin) {
                fprintf(stderr, "px (%d,%d) failed test, (%f,%f,%f,%f)"
                        " is not within margins for (%f,%f,%f,%f)\n",
                        x, y,
                        (double) ret[0],  (double) ret[1],  (double) ret[2],  (double) ret[3],
                        (double) eval[0], (double) eval[1], (double) eval[2], (double) eval[3]);
                err = true;
                goto end_test;
            }
        }
    }
end_test:
    return err;
}
#endif

void*          rd_get_impl_window (struct glava_renderer* r)  { return r->gl->w;   }
struct gl_wcb* rd_get_wcb         (struct glava_renderer* r)  { return r->gl->wcb; }

static void delete_sm_fb(struct sm_fb* f) {
    if (f->tex) glDeleteTextures(1, &f->tex);
    if (f->fbo) glDeleteFramebuffers(1, &f->fbo);
}

/* A renderer whose window and context went on to the next one (a soft reload): its GL objects would outlive
   it, since destroying the context is what frees them otherwise */
static void delete_gl_objects(struct gl_data* gl) {
    for (size_t t = 0; t < gl->stages_sz; ++t) {
        struct gl_sfbo* s = &gl->stages[t];
        if (s->shader) glDeleteProgram(s->shader);
        /* an indirect stage's framebuffer (setup_sfbo); the final one draws to the window and has none */
        if (s->tex) glDeleteTextures(1, &s->tex);
        if (s->fbo) glDeleteFramebuffers(1, &s->fbo);
        if (s->last_tex) glDeleteTextures(1, &s->last_tex);
        if (s->last_fbo) glDeleteFramebuffers(1, &s->last_fbo);
        if (s->half_tex) glDeleteTextures(1, &s->half_tex);
        if (s->half_fbo) glDeleteFramebuffers(1, &s->half_fbo);
        for (size_t b = 0; b < s->binds_sz; ++b) {
            struct gl_bind* bind = &s->binds[b];
            delete_sm_fb(&bind->sm);
            delete_sm_fb(&bind->av);
            delete_sm_fb(&bind->gr_store);
            for (size_t o = 0; bind->gr.out && o < bind->gr.out_sz; ++o)
                delete_sm_fb(&bind->gr.out[o]);
        }
    }
    if (gl->off_sfbo.tex) glDeleteTextures(1, &gl->off_sfbo.tex);
    if (gl->off_sfbo.fbo) glDeleteFramebuffers(1, &gl->off_sfbo.fbo);
    for (size_t t = 0; t < gl->images_sz; ++t)
        if (gl->images[t].tex) glDeleteTextures(1, &gl->images[t].tex);
    GLuint progs[] = { gl->sm_prog, gl->av_prog, gl->gr_prog, gl->p_prog, gl->bg_prog };
    for (size_t t = 0; t < sizeof(progs) / sizeof(*progs); ++t)
        if (progs[t]) glDeleteProgram(progs[t]);
    GLuint texs[] = { gl->audio_tex_r, gl->audio_tex_l, gl->bg_tex, gl->wave_tex[0], gl->wave_tex[1] };
    for (size_t t = 0; t < sizeof(texs) / sizeof(*texs); ++t)
        if (texs[t]) glDeleteTextures(1, &texs[t]);
    if (gl->overlay.vbuf) glDeleteBuffers(1, &gl->overlay.vbuf);
    if (gl->overlay.vao)  glDeleteVertexArrays(1, &gl->overlay.vao);
}

void rd_destroy(struct glava_renderer* r) {
    if (r->gl->pinned) {
        for (char** p = r->gl->pinned; *p != NULL; ++p)
            free(*p);
        free(r->gl->pinned);
    }
    if (r->gl->given_away)
        delete_gl_objects(r->gl);
    else
        r->gl->wcb->destroy(r->gl->w);
    free(r->gl->wincfg);
    free_words(r->gl);
    free(r->gl->request_specs);
    free(r->gl->pipe_values);
    if (r->gl->interpolate_buf[0]) free(r->gl->interpolate_buf[0]);
    size_t t, b;
    if (r->gl->t_data) {
        for (t = 0; t < r->gl->t_count; ++t) {
            if (r->gl->t_data[t])
                free(r->gl->t_data[t]);
        }
        free(r->gl->t_data);
    }
    for (t = 0; t < r->gl->stages_sz; ++t) {
        struct gl_sfbo* stage = &r->gl->stages[t];
        for (b = 0; b < stage->binds_sz; ++b) {
            struct gl_bind* bind = &stage->binds[b];
            free(bind->transformations);
            if (bind->gr.out != NULL)
                free(bind->gr.out);
            free((char*) bind->name); /* strdup */
        }
        free(stage->binds);
        free(stage->pipe_uniforms);
        free(stage->pipe_set_uniforms);
        free((char*) stage->name); /* strdup */
    }
    if (r->gl->av_utex)
        free(r->gl->av_utex);
    for (t = 0; t < r->gl->images_sz; ++t)
        free(r->gl->images[t].name);
    free(r->gl->images);
    free(r->gl->monitor);
    free(r->gl->fft_window);
    free(r->gl->scaled);
    free(r->gl->avg_weights);
    free(r->gl->stages);
    if (!r->gl->given_away)
        r->gl->wcb->terminate();
    free(r->gl);
    if (r->audio_source_request)
        free(r->audio_source_request);
    free(r);
}

struct rd_pipe_state {
    double time_start;   /* the `time` clock's start: a reload carries it, so colors that move with it run on */
    bool has_background; /* a --pipe=background value, which is the clear color rather than a pipe value */
    float background[4];
    size_t sz;
    struct pipe_value values[];
};

/* After a soft reload that kept the audio: go on with what was measured of it. Measured anew, the first sound would
   count as a beat, and gravity would take steps of a whole second's fall until the update rate is known again. */
void rd_keep_motion(struct glava_renderer* next, const struct glava_renderer* last) {
    struct gl_data* to = next->gl;
    const struct gl_data* from = last->gl;
    to->fr = from->fr;
    to->ur = from->ur;
    if (from->wants_bands) { /* else they were never fed, or long ago */
        to->bands      = from->bands;
        to->bands_last = from->bands_last;
    }
}

struct rd_pipe_state* rd_save_pipe(struct glava_renderer* r) {
    struct gl_data* gl = r->gl;
    size_t sz = gl->pipe_values ? gl->pipe_values_sz : 0;
    struct rd_pipe_state* st = malloc(sizeof(*st) + sz * sizeof(struct pipe_value));
    if (!st) return NULL;
    st->time_start = gl->time_start;
    st->has_background = gl->background_piped;
    st->background[0] = gl->clear_color.r;
    st->background[1] = gl->clear_color.g;
    st->background[2] = gl->clear_color.b;
    st->background[3] = gl->clear_color.a;
    st->sz = sz;
    if (sz) memcpy(st->values, gl->pipe_values, sz * sizeof(struct pipe_value));
    return st;
}

void rd_restore_pipe(struct glava_renderer* r, struct rd_pipe_state* st) {
    if (!st) return;
    struct gl_data* gl = r->gl;
    gl->time_start = st->time_start;
    if (st->has_background) {
        gl->clear_color.r = st->background[0];
        gl->clear_color.g = st->background[1];
        gl->clear_color.b = st->background[2];
        gl->clear_color.a = st->background[3];
        gl->background_piped = true;
        apply_clear_color(gl);
    }
    if (gl->pipe_values && gl->pipe_values_sz == st->sz) {
        for (size_t p = 0; p < st->sz; ++p) {
            if (st->values[p].type == STDIN_TYPE_NONE)
                continue; /* never sent: the stages keep their default */
            gl->pipe_values[p] = st->values[p];
            gl->pipe_values[p].dirty = true; /* uploaded on the first drawn frame */
        }
    }
    free(st);
}

#include <stdlib.h>
#include <stdio.h>
#include <stdbool.h>
#include <string.h>
#include <dirent.h>
#include <unistd.h>
#include <sys/stat.h>

#include "cli_info.h"
#include "fifo.h"
#include "render.h"
#include "completions.h"
#include "xwin.h"

/* Requests accepted by `#request` and `--request`. Keep in sync with the
   `handlers[]` table in render.c (tests/cli.bats checks the names match).
   `args` names the arguments; `choices` lists fixed values for the first
   argument (space separated), used by the completion scripts. */
struct cli_request {
    const char* name;
    const char* args;
    const char* choices;
    const char* desc;
};

#define BOOL_CHOICES "true false"

static const struct cli_request cli_requests[] = {
    { "mod",                "MODULE",           NULL,           "module (shader set) to load" },
    { "setopacity",         "MODE",             "native xroot none",
      "window opacity: compositor transparency, root pixmap copy, or none" },
    { "setmirror",          "BOOL",             BOOL_CHOICES,   "average and mirror the left and right channels" },
    { "setchannel",         "CHANNEL",          "both left right mono",
      "captured channel both sides show (mono: their average); the layout stays stereo" },
    { "setfullscreencheck", "BOOL",             BOOL_CHOICES,   "pause rendering while a fullscreen window is focused" },
    { "setbg",              "RRGGBBAA",         NULL,           "window background color (hex)" },
    { "setbgf",             "R G B A",          NULL,           "window background color (floats 0-1)" },
    { "settesteval",        "RRGGBBAA",         NULL,           "expected pixel color in test mode" },
    { "nativeonly",         "BOOL",             BOOL_CHOICES,   "skip this shader stage unless opacity is native (deprecated)" },
    { "setfloating",        "BOOL",             BOOL_CHOICES,   "window hint: floating" },
    { "setdecorated",       "BOOL",             BOOL_CHOICES,   "window hint: decorations" },
    { "setfocused",         "BOOL",             BOOL_CHOICES,   "window hint: focused on start" },
    { "setmaximized",       "BOOL",             BOOL_CHOICES,   "window hint: maximized" },
    { "setversion",         "MAJOR MINOR",      NULL,           "OpenGL context version" },
    { "setshaderversion",   "VERSION",          NULL,           "GLSL version for shaders (e.g. 330)" },
    { "setgeometry",        "X Y WIDTH HEIGHT", NULL,           "window position and size: pixels or N% of the monitor" },
    { "setmonitor",         "MONITOR",          "primary none", "monitor for setgeometry: an output, primary or an index" },
    { "setxwintype",        "TYPE",             "desktop dock toolbar menu utility splash dialog normal !",
      "EWMH window type (X11); ! leaves the window unmanaged" },
    { "addxwinstate",       "STATE",            "modal sticky maximized_vert maximized_horz shaded skip_taskbar "
                                                "skip_pager hidden fullscreen above below demands_attention "
                                                "focused pinned",
      "add an EWMH window state (X11), repeatable" },
    { "setsource",          "SOURCE",           "auto",         "audio source: PulseAudio source or FIFO path" },
    { "setclickthrough",    "BOOL",             BOOL_CHOICES,   "let clicks pass through the window (X11 XShape)" },
    { "setforcegeometry",   "BOOL",             BOOL_CHOICES,   "keep re-applying the geometry (deprecated)" },
    { "setforceraised",     "BOOL",             BOOL_CHOICES,   "keep raising the window (deprecated)" },
    { "setswap",            "INTERVAL",         "0 1",          "buffer swap interval: 0 disables vsync" },
    { "setframerate",       "FPS",              "0",            "frame limiter; 0 or lower disables it" },
    { "setreference",       "HEIGHT",           "0 1080 1440",  "window height module sizes are written for; 0 is pixels" },
    { "setidlehide",        "BOOL",             BOOL_CHOICES,   "while idle, show only the background color" },
    { "setidle",            "SECONDS",          "3",            "pause rendering after this long of silent input; 0 never pauses" },
    { "setautogain",        "LEVEL",            "0 0.5",        "scale the input so its peak follows LEVEL (0 to 1); 0 is off" },
    { "setautogainattack",  "SECONDS",          "0.1",          "setautogain: how fast the gain falls when the input gets louder" },
    { "setautogainrelease", "SECONDS",          "4",            "setautogain: how fast the gain rises when the input gets quieter" },
    { "setprintframes",     "BOOL",             BOOL_CHOICES,   "print FPS and UPS every second" },
    { "settitle",           "TITLE",            NULL,           "window title" },
    { "setbufsize",         "SAMPLES",          NULL,           "audio buffer size used for processing" },
    { "setbufscale",        "SCALE",            NULL,           "scale down the audio buffer first (deprecated)" },
    { "setsamplerate",      "HZ",               "22050 44100 48000", "PulseAudio sample rate" },
    { "setlatency",         "MS",               "0 20 30",      "PulseAudio capture fragment; 0 is one read (PipeWire: try 20-30)" },
    { "setsamplesize",      "SAMPLES",          "512 1024 2048", "bytes per audio read (s16 stereo: 1024 = 256 frames); sets the update rate" },
    { "setaccelfft",        "BOOL",             BOOL_CHOICES,   "run the gravity and averaging after the FFT on the GPU" },
    { "setavgframes",       "FRAMES",           NULL,           "frames to average over" },
    { "setavgwindow",       "BOOL",             BOOL_CHOICES,   "apply a window function when averaging" },
    { "setgravitystep",     "STEP",             NULL,           "gravity falloff per second" },
    { "setsmoothpass",      "BOOL",             BOOL_CHOICES,   "enable the smoothing pass" },
    { "setsmoothfactor",    "FACTOR",           NULL,           "smoothing factor" },
    { "setsmooth",          "FACTOR",           NULL,           "smoothing amount" },
    { "setsmoothratio",     "RATIO",            NULL,           "smoothing ratio" },
    { "setinterpolate",     "BOOL",             BOOL_CHOICES,   "interpolate audio frames (smoother at low UPS)" },
    { "setfftscale",        "SCALE",            NULL,           "FFT output scale" },
    { "setfftcutoff",       "CUTOFF",           NULL,           "FFT frequency cutoff" },
    { "timecycle",          "SECONDS",          NULL,           "period of the time uniform" },
    { "transform",          "UNIFORM NAME",     NULL,           "apply a transform to an audio uniform (shaders)" },
    { "image",              "NAME FORMAT",      NULL,           "a window-sized image texture for image load/store (shaders, GL 4.2)" },
    { "uniform",            "SOURCE NAME",      NULL,           "bind a built-in value to a uniform (shaders)" },
};

#define ARRAY_LEN(a) (sizeof(a) / sizeof((a)[0]))

const char* const cli_list_kinds[] = {
    "modules", "requests", "backends", "audio", "types", "entries", "options", "defines", "monitors", NULL
};

/* Options, in help order. `arg` is the metavariable; `opt_arg` marks an
   optional argument, which getopt only accepts attached (`--pipe=fg`). */
struct cli_option {
    char        short_name;
    const char* long_name;
    const char* arg;
    bool        opt_arg;
    const char* desc;
};

static const struct cli_option cli_options[] = {
    { 'h',  "help",        NULL,           false, "show this help message and exit" },
    { 'V',  "version",     NULL,           false, "show the version and exit" },
    { 'v',  "verbose",     NULL,           false, "print backend, shader and audio details" },
    { 'd',  "desktop",     NULL,           false, "run as a desktop window for the detected WM" },
    { 'r',  "request",     "REQUEST",      false, "evaluate REQUEST after rc.glsl (repeatable)" },
    { 'm',  "force-mod",   "MODULE",       false, "load MODULE instead of #request mod" },
    { 'e',  "entry",       "FILE",         false, "entry file to load instead of rc.glsl" },
    { 'b',  "backend",     "BACKEND",      false, "window backend (see backends)" },
    { 'a',  "audio",       "AUDIO",        false, "audio input backend (see backends)" },
    { 's',  "source",      "SOURCE",       false, "audio source: PulseAudio source or FIFO path" },
    { 'D',  "define",      "NAME=VALUE",   false, "override the module's #define NAME (repeatable)" },
    { 'p',  "pipe",        "BIND[:TYPE]",  true,  "read @BIND from stdin as 'BIND = value'" },
    { 'i',  "stdin",       "TYPE",         true,  "deprecated, use --pipe" },
    { 'C',  "copy-config", NULL,           false, "copy the installed config to edit it" },
    { '\0', "color",       "WHEN",         false, "auto, always or never (default auto)" },
    { '\0', "list",        "KIND",         false, "list modules, requests, ... (see glava(1))" },
    { '\0', "completion",  "SHELL",        false, "print the zsh, bash or fish completion" },
    { '\0', "check",       NULL,           false, "compile the shaders offscreen; exit 2 on errors" },
    { '\0', "strict",      NULL,           false, "with --check, fail on an unused --define" },
    { '\0', "print-window", NULL,          false, "print the X window id once it is mapped" },
    { '\0', "config-dir",  "DIR",          false, "user configuration directory (see FILES)" },
    { '\0', "status-fd",   "FD",           false, "events as JSON lines on descriptor FD" },
    { '\0', "monitor",     "MONITOR",      false, "put the window on this monitor (see monitors)" },
};

/* Colors match the other njhoffman CLIs (argparse-style help) */
struct palette {
    const char* heading;
    const char* prog;
    const char* short_opt;
    const char* long_opt;
    const char* metavar;
    const char* value;
    const char* dim;
    const char* reset;
};

static const struct palette palette_color = {
    .heading   = "\033[1;34m",
    .prog      = "\033[1;35m",
    .short_opt = "\033[1;32m",
    .long_opt  = "\033[1;36m",
    .metavar   = "\033[32m",
    .value     = "\033[33m",
    .dim       = "\033[2m",
    .reset     = "\033[0m",
};

static const struct palette palette_plain = {
    "", "", "", "", "", "", "", ""
};

bool cli_parse_color(const char* arg, enum cli_color* out) {
    if      (!strcmp(arg, "auto"))   *out = CLI_COLOR_AUTO;
    else if (!strcmp(arg, "always")) *out = CLI_COLOR_ALWAYS;
    else if (!strcmp(arg, "never"))  *out = CLI_COLOR_NEVER;
    else return false;
    return true;
}

bool cli_use_color(enum cli_color mode, FILE* stream) {
    switch (mode) {
        case CLI_COLOR_ALWAYS: return true;
        case CLI_COLOR_NEVER:  return false;
        default: break;
    }
    const char* force = getenv("FORCE_COLOR");
    if (force && *force) return true;
    const char* no = getenv("NO_COLOR");
    if (no && *no) return false;
    return isatty(fileno(stream));
}

/* Window backends compiled into this build, in preference order */
static size_t window_backends(const char** names, const char** def) {
    size_t n = 0;
    *def = NULL;
    #ifdef GLAVA_GLX
    names[n++] = "glx";
    if (getenv("DISPLAY")) *def = "glx";
    #endif
    #ifdef GLAVA_GLFW
    names[n++] = "glfw";
    if (!*def) *def = "glfw";
    #endif
    return n;
}

/* Modules: directories in the shader paths holding at least `1.frag`.
   The user directory shadows the system one, as at load time. */
#define MAX_MODULES 128

struct module_entry {
    char name[256];
    const char* origin;
};

static int module_cmp(const void* a, const void* b) {
    return strcmp(((const struct module_entry*) a)->name, ((const struct module_entry*) b)->name);
}

#define MAX_SEARCH_DIRS 32

/* The user directory, then the system directories GLava can load from, in search order;
   returns the count. A system directory before the last (the install path, the fallback for
   everything) is only used as the entry directory, so it counts only with an rc.glsl. */
static size_t search_dirs(const struct cli_paths* paths, const char* dirs[MAX_SEARCH_DIRS]) {
    size_t n = 0;
    dirs[n++] = paths->user;
    if (paths->system_dirs) {
        for (size_t t = 0; paths->system_dirs[t] && n < MAX_SEARCH_DIRS; ++t) {
            const char* d = paths->system_dirs[t];
            if (paths->system_dirs[t + 1]) {
                size_t sz = strlen(d) + sizeof("/rc.glsl");
                char rc[sz];
                snprintf(rc, sz, "%s/rc.glsl", d);
                if (access(rc, R_OK))
                    continue;
            }
            dirs[n++] = d;
        }
    } else
        dirs[n++] = paths->system;
    return n;
}

static size_t find_modules(const struct cli_paths* paths, struct module_entry* out) {
    const char* dirs[MAX_SEARCH_DIRS];
    size_t ndirs = search_dirs(paths, dirs);
    size_t n = 0;
    for (size_t d = 0; d < ndirs; ++d) {
        if (!dirs[d]) continue;
        DIR* dir = opendir(dirs[d]);
        if (!dir) continue;
        struct dirent* e;
        while ((e = readdir(dir)) != NULL && n < MAX_MODULES) {
            if (e->d_name[0] == '.' || strlen(e->d_name) >= sizeof(out->name))
                continue;
            size_t sz = strlen(dirs[d]) + strlen(e->d_name) + 9;
            char frag[sz];
            snprintf(frag, sz, "%s/%s/1.frag", dirs[d], e->d_name);
            struct stat st;
            if (stat(frag, &st) || !S_ISREG(st.st_mode))
                continue;
            bool dup = false;
            for (size_t t = 0; t < n; ++t)
                if (!strcmp(out[t].name, e->d_name)) { dup = true; break; }
            if (dup) continue;
            strcpy(out[n].name, e->d_name);
            out[n].origin = d == 0 ? "user" : "system";
            ++n;
        }
        closedir(dir);
    }
    qsort(out, n, sizeof(*out), module_cmp);
    return n;
}

/* True when `path` contains a `#request mod` line: entry files select a
   module, included parameter files (smooth_parameters.glsl) do not. */
static bool selects_module(const char* path) {
    FILE* in = fopen(path, "r");
    if (!in) return false;
    char line[512];
    bool found = false;
    while (!found && fgets(line, sizeof(line), in)) {
        const char* p = line;
        while (*p == ' ' || *p == '\t') ++p;
        if (strncmp(p, "#request", 8)) continue;
        p += 8;
        while (*p == ' ' || *p == '\t') ++p;
        found = !strncmp(p, "mod", 3) && (p[3] == ' ' || p[3] == '\t');
    }
    fclose(in);
    return found;
}

/* Entry files: *.glsl at the top of the shader paths that select a module,
   except module configs (NAME.glsl next to a NAME/ module) and env_*.glsl. */
static void list_entries(FILE* f, const struct cli_paths* paths) {
    const char* dirs[MAX_SEARCH_DIRS];
    size_t ndirs = search_dirs(paths, dirs);
    char seen[64][256];
    size_t n = 0;
    for (size_t d = 0; d < ndirs; ++d) {
        if (!dirs[d]) continue;
        DIR* dir = opendir(dirs[d]);
        if (!dir) continue;
        struct dirent* e;
        while ((e = readdir(dir)) != NULL && n < 64) {
            size_t len = strlen(e->d_name);
            if (len < 6 || len >= 256 || strcmp(e->d_name + len - 5, ".glsl")
                || !strncmp(e->d_name, "env_", 4))
                continue;
            size_t sz = strlen(dirs[d]) + len + 2;
            char mod[sz];
            snprintf(mod, sz, "%s/%.*s", dirs[d], (int) (len - 5), e->d_name);
            struct stat st;
            if (!stat(mod, &st) && S_ISDIR(st.st_mode))
                continue;
            snprintf(mod, sz, "%s/%s", dirs[d], e->d_name);
            if (!selects_module(mod))
                continue;
            bool dup = false;
            for (size_t t = 0; t < n; ++t)
                if (!strcmp(seen[t], e->d_name)) { dup = true; break; }
            if (dup) continue;
            strcpy(seen[n++], e->d_name);
            fprintf(f, "%s\t%s\n", e->d_name, d == 0 ? "user" : "system");
        }
        closedir(dir);
    }
}

/* Append `s` (len bytes) to the growing string *buf, a space between pieces, a leading '*' (a block comment's
   continuation lines) and surrounding blanks dropped */
static void append_text(char** buf, size_t* len, const char* s, size_t n) {
    while (n && (*s == ' ' || *s == '\t')) { ++s; --n; }
    if (n && *s == '*' && (n == 1 || s[1] != '/')) { ++s; --n; }
    while (n && (*s == ' ' || *s == '\t')) { ++s; --n; }
    while (n && (s[n - 1] == ' ' || s[n - 1] == '\t' || s[n - 1] == '\n' || s[n - 1] == '\r')) --n;
    if (!n) return;
    char* grown = realloc(*buf, *len + n + 2);
    if (!grown) return;
    *buf = grown;
    if (*len) (*buf)[(*len)++] = ' ';
    for (size_t t = 0; t < n; ++t)
        (*buf)[(*len)++] = s[t] == '\t' ? ' ' : s[t];
    (*buf)[*len] = '\0';
}

/* --list=defines: each #define in the module's settings file (MODULE.glsl in the first shader directory that has
   it, as glava loads it) as NAME, value and the comment above it, one line each. A comment covers the defines
   under it until a blank line or other code; a value continued with '\' is joined. False without the file. */
static bool list_defines(FILE* f, const char* module, const struct cli_paths* paths) {
    const char* dirs[MAX_SEARCH_DIRS];
    size_t ndirs = search_dirs(paths, dirs);
    FILE* in = NULL;
    for (size_t d = 0; d < ndirs && !in; ++d) {
        if (!dirs[d]) continue;
        size_t sz = strlen(dirs[d]) + strlen(module) + sizeof("/.glsl");
        char path[sz];
        snprintf(path, sz, "%s/%s.glsl", dirs[d], module);
        in = fopen(path, "r");
    }
    if (!in) return false;
    char* line = NULL, * comment = NULL;
    size_t cap = 0, clen = 0;
    bool in_block = false, after_comment = false; /* after_comment: the last line was a // comment */
    while (getline(&line, &cap, in) >= 0) {
        bool was_comment = after_comment;
        after_comment = false;
        const char* p = line;
        while (*p == ' ' || *p == '\t') ++p;
        if (in_block) {
            const char* end = strstr(p, "*/");
            append_text(&comment, &clen, p, end ? (size_t) (end - p) : strlen(p));
            in_block = !end;
        } else if (*p == '\n' || *p == '\r' || *p == '\0') {
            clen = 0; /* a blank line ends what a comment covers */
        } else if (!strncmp(p, "/*", 2)) {
            clen = 0;
            p += 2;
            const char* end = strstr(p, "*/");
            append_text(&comment, &clen, p, end ? (size_t) (end - p) : strlen(p));
            in_block = !end;
        } else if (!strncmp(p, "//", 2)) {
            if (!was_comment) clen = 0; /* a new comment, unless it continues the one on the line above */
            append_text(&comment, &clen, p + 2, strlen(p + 2));
            after_comment = true;
        } else if (!strncmp(p, "#define", 7) && (p[7] == ' ' || p[7] == '\t')) {
            p += 7;
            while (*p == ' ' || *p == '\t') ++p;
            size_t nl = 0;
            while (p[nl] == '_' || (p[nl] >= 'a' && p[nl] <= 'z') || (p[nl] >= 'A' && p[nl] <= 'Z')
                   || (nl && p[nl] >= '0' && p[nl] <= '9'))
                ++nl;
            if (!nl || nl >= 128) continue;
            char name[128];
            memcpy(name, p, nl); /* getline may move the line when a value continues */
            name[nl] = '\0';
            char* value = NULL;
            size_t vlen = 0;
            const char* v = p + nl;
            for (;;) {
                size_t vl = strlen(v);
                while (vl && (v[vl - 1] == '\n' || v[vl - 1] == '\r')) --vl;
                bool more = vl && v[vl - 1] == '\\';
                append_text(&value, &vlen, v, more ? vl - 1 : vl);
                if (!more || getline(&line, &cap, in) < 0) break;
                v = line;
            }
            fprintf(f, "%s\t%s\t%s\n", name, value ? value : "", clen ? comment : "");
            free(value);
        } else {
            clen = 0;
        }
    }
    free(line);
    free(comment);
    fclose(in);
    return true;
}

/* Audio backend names, the default first: the order they register in depends on the compiler */
static size_t audio_backends(const char** names, size_t max, const char* def) {
    size_t n = 0;
    for (size_t t = 0; t < audio_impls_idx && n < max; ++t)
        if (def && !strcmp(audio_impls[t]->name, def)) names[n++] = audio_impls[t]->name;
    for (size_t t = 0; t < audio_impls_idx && n < max; ++t)
        if (!def || strcmp(audio_impls[t]->name, def)) names[n++] = audio_impls[t]->name;
    return n;
}

enum cli_list_result cli_list(FILE* f, const char* kind, const char* audio_default, const char* module,
                              const struct cli_paths* paths) {
    if (!strcmp(kind, "modules")) {
        struct module_entry mods[MAX_MODULES];
        size_t n = find_modules(paths, mods);
        for (size_t t = 0; t < n; ++t)
            fprintf(f, "%s\t%s\n", mods[t].name, mods[t].origin);
    } else if (!strcmp(kind, "requests")) {
        for (size_t t = 0; t < ARRAY_LEN(cli_requests); ++t) {
            const struct cli_request* r = &cli_requests[t];
            fprintf(f, "%s\t%s\t%s\t%s\n", r->name, r->args, r->choices ? r->choices : "", r->desc);
        }
    } else if (!strcmp(kind, "backends")) {
        const char* names[2], * def;
        size_t n = window_backends(names, &def);
        for (size_t t = 0; t < n; ++t)
            fprintf(f, "%s\t%s\n", names[t], def && !strcmp(def, names[t]) ? "default" : "");
    } else if (!strcmp(kind, "audio")) {
        const char* names[8];
        size_t n = audio_backends(names, 8, audio_default);
        for (size_t t = 0; t < n; ++t)
            fprintf(f, "%s\t%s\n", names[t], !strcmp(names[t], audio_default) ? "default" : "");
    } else if (!strcmp(kind, "types")) {
        for (size_t t = 0; bind_types[t].n != NULL; ++t)
            if (bind_types[t].i != STDIN_TYPE_NONE)
                fprintf(f, "%s\n", bind_types[t].n);
    } else if (!strcmp(kind, "entries")) {
        list_entries(f, paths);
    } else if (!strcmp(kind, "options")) {
        for (size_t t = 0; t < ARRAY_LEN(cli_options); ++t) {
            const struct cli_option* o = &cli_options[t];
            char s[3] = { '-', o->short_name, '\0' };
            fprintf(f, "--%s\t%s\t%s\t%s\n", o->long_name, o->short_name ? s : "",
                    o->arg ? (o->opt_arg ? "optional" : "required") : "none", o->desc);
        }
    } else if (!strcmp(kind, "monitors")) {
        /* the X display's monitors, left to right: NAME, WIDTHxHEIGHT+X+Y, primary */
        struct xwin_monitor m[32];
        int n = xwin_monitors(NULL, NULL, m, 32);
        for (int t = 0; t < n; ++t)
            fprintf(f, "%s\t%dx%d+%d+%d\t%s\n", m[t].name, m[t].w, m[t].h, m[t].x, m[t].y,
                    m[t].primary ? "primary" : "");
    } else if (!strcmp(kind, "defines")) {
        if (!list_defines(f, module ? module : "bars", paths)) {
            fprintf(stderr, "Error: no settings file %s.glsl in any shader directory (the module is chosen with -m)\n",
                    module ? module : "bars");
            return CLI_LIST_FAILED;
        }
    } else
        return CLI_LIST_UNKNOWN;
    return CLI_LIST_OK;
}

bool cli_completion(FILE* f, const char* shell) {
    const char* script = NULL;
    if      (!strcmp(shell, "zsh"))  script = completion_zsh;
    else if (!strcmp(shell, "bash")) script = completion_bash;
    else if (!strcmp(shell, "fish")) script = completion_fish;
    if (!script) return false;
    fputs(script, f);
    return true;
}

/* Join `names` with ", " into `buf`, marking `def` */
static void join_names(char* buf, size_t sz, const char** names, size_t n, const char* def,
                       const struct palette* c) {
    size_t at = 0;
    buf[0] = '\0';
    for (size_t t = 0; t < n && at < sz; ++t) {
        at += snprintf(buf + at, sz - at, "%s%s%s%s%s", t ? ", " : "", c->value, names[t], c->reset,
                       def && !strcmp(def, names[t]) ? " (default)" : "");
    }
}

void cli_print_help(FILE* f, bool color, const char* audio_default,
                    const struct cli_paths* paths) {
    const struct palette* c = color ? &palette_color : &palette_plain;

    fprintf(f, "%susage: %s%sglava%s", c->heading, c->reset, c->prog, c->reset);
    int ucol = (int) sizeof("usage: glava") - 1;
    for (size_t t = 0; t < ARRAY_LEN(cli_options); ++t) {
        const struct cli_option* o = &cli_options[t];
        if (!o->short_name || o->short_name == 'i') continue;
        /* wrap before an option that would pass column 79, aligned under the first option */
        int len = 5 + (o->arg ? (int) strlen(o->arg) + (o->opt_arg ? 2 : 1) : 0); /* " [-x" ... "]" */
        if (ucol + len > 79) {
            fprintf(f, "\n            ");
            ucol = 12;
        }
        ucol += len;
        if (o->arg && o->opt_arg)
            fprintf(f, " [%s-%c%s[%s%s%s]]", c->short_opt, o->short_name, c->reset,
                    c->metavar, o->arg, c->reset);
        else if (o->arg)
            fprintf(f, " [%s-%c%s %s%s%s]", c->short_opt, o->short_name, c->reset,
                    c->metavar, o->arg, c->reset);
        else
            fprintf(f, " [%s-%c%s]", c->short_opt, o->short_name, c->reset);
    }
    fprintf(f, "\n\n"
            "Audio spectrum visualizer for X11: draws PulseAudio or MPD FIFO input with\n"
            "OpenGL shader modules, as a window or on the desktop.\n\n");

    fprintf(f, "%soptions:%s\n", c->heading, c->reset);
    const int col = 30;
    for (size_t t = 0; t < ARRAY_LEN(cli_options); ++t) {
        const struct cli_option* o = &cli_options[t];
        int w = 2;
        fputs("  ", f);
        if (o->short_name) {
            fprintf(f, "%s-%c%s, ", c->short_opt, o->short_name, c->reset);
        } else
            fputs("    ", f);
        w += 4;
        fprintf(f, "%s--%s%s", c->long_opt, o->long_name, c->reset);
        w += 2 + (int) strlen(o->long_name);
        if (o->arg) {
            const char* sep = "=";
            if (o->opt_arg)
                fprintf(f, "[%s%s%s%s%s]", sep, c->metavar, o->arg, c->reset, "");
            else
                fprintf(f, "%s%s%s%s", sep, c->metavar, o->arg, c->reset);
            w += (int) strlen(o->arg) + 1 + (o->opt_arg ? 2 : 0);
        }
        if (w >= col - 1) {
            fprintf(f, "\n%*s", col, "");
        } else
            fprintf(f, "%*s", col - w, "");
        fprintf(f, "%s\n", o->desc);
    }

    const char* names[4], * def;
    char buf[512];
    fprintf(f, "\n%sbackends:%s\n", c->heading, c->reset);
    size_t n = window_backends(names, &def);
    join_names(buf, sizeof(buf), names, n, def, c);
    fprintf(f, "  %swindow%s   %s\n", c->short_opt, c->reset, buf);
    n = audio_backends(names, 4, audio_default);
    join_names(buf, sizeof(buf), names, n, audio_default, c);
    fprintf(f, "  %saudio%s    %s\n", c->short_opt, c->reset, buf);

    struct module_entry mods[MAX_MODULES];
    size_t mn = find_modules(paths, mods);
    if (mn > 0) {
        fprintf(f, "  %smodules%s  ", c->short_opt, c->reset);
        int w = 11;
        for (size_t t = 0; t < mn; ++t) {
            int len = (int) strlen(mods[t].name) + (t + 1 < mn ? 2 : 0);
            if (w + len > 80) { fprintf(f, "\n           "); w = 11; }
            fprintf(f, "%s%s%s%s", c->value, mods[t].name, c->reset, t + 1 < mn ? ", " : "");
            w += len;
        }
        fputc('\n', f);
    }

    fprintf(f, "\n%sexamples:%s\n", c->heading, c->reset);
    static const char* const examples[][2] = {
        { "glava -d",                              "run on the desktop" },
        { "glava -m radial",                       "use the radial module" },
        { "glava -r 'setgeometry 0 0 1920 1080'",  "override a request" },
        { "glava -a fifo -s /tmp/mpd.fifo",          "MPD's FIFO output" },
        { "echo 'fg = #ff0000' | glava --pipe=fg", "set @fg from stdin" },
        { "glava --list=requests",                 "all requests and their values" },
        { "glava -C",                              "copy the config to edit it" },
    };
    for (size_t t = 0; t < ARRAY_LEN(examples); ++t)
        fprintf(f, "  %-44s %s%s%s\n", examples[t][0], c->dim, examples[t][1], c->reset);

    /* one path per line, $HOME shown as ~, so installed builds fit 80 columns too */
    const char* user   = paths->user ? paths->user : "~/.config/glava";
    const char* system = paths->system ? paths->system : "/etc/xdg/glava";
    const char* home   = getenv("HOME");
    size_t hl = home ? strlen(home) : 0;
    bool user_home = hl > 1 && !strncmp(user, home, hl) && user[hl] == '/';
    bool sys_home  = hl > 1 && !strncmp(system, home, hl) && system[hl] == '/';
    fprintf(f, "\nconfig:   %s%s/rc.glsl (glava -C creates it)\n"
            "defaults: %s%s\n"
            "send SIGUSR1 to reload; see glava(1).\n",
            user_home ? "~" : "", user_home ? user + hl : user,
            sys_home ? "~" : "", sys_home ? system + hl : system);
}

const char* cli_request_choices(const char* name) {
    for (size_t t = 0; t < ARRAY_LEN(cli_requests); ++t)
        if (!strcmp(cli_requests[t].name, name))
            return cli_requests[t].choices;
    return NULL;
}

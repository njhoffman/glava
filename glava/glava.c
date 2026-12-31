#include <stdlib.h>
#include <stdio.h>
#include <stdint.h>
#include <stdbool.h>
#include <string.h>
#include <pthread.h>
#include <dirent.h>
#include <fcntl.h>
#include <unistd.h>
#include <limits.h>
#include <getopt.h>
#include <errno.h>
#include <locale.h>
#include <ctype.h>
#include <math.h>
#include <time.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <pwd.h>

#include "fifo.h"
#include "pulse_input.h"
#include "render.h"
#include "xwin.h"
#include "cli_info.h"
#include "bench.h"
#include "glsl_ext.h"
#include "status.h"
#include "autogain.h"

#ifdef GLAVA_DEBUG
#define GLAVA_RELEASE_TYPE_PREFIX "debug, "
#else
#define GLAVA_RELEASE_TYPE_PREFIX "stable, "
#endif
#ifdef GLAVA_STANDALONE
#define GLAVA_RELEASE_TYPE_BUILD "standalone"
#elif GLAVA_UNIX
#define GLAVA_RELEASE_TYPE_BUILD "unix/fhs"
#elif GLAVA_OSX
#define GLAVA_RELEASE_TYPE_BUILD "osx"
#else
#define GLAVA_RELEASE_TYPE_BUILD "?"
#endif
#define GLAVA_RELEASE_TYPE GLAVA_RELEASE_TYPE_PREFIX GLAVA_RELEASE_TYPE_BUILD

#define FORMAT(...)                             \
    ({                                          \
        char* buf = malloc(PATH_MAX);           \
        snprintf(buf, PATH_MAX, __VA_ARGS__);   \
        buf;                                    \
    })

#define ENV(e, ...)                             \
    ({                                          \
        const char* _e = getenv(e);             \
        if (!_e)                                \
            _e = FORMAT(__VA_ARGS__);           \
        _e;                                     \
    })

#ifdef GLAVA_STANDALONE
/* meson passes the install path; a standalone build ignores it */
#undef SHADER_INSTALL_PATH
#define SHADER_INSTALL_PATH "../shaders/glava"
#define SHADER_USER_PATH "userconf"
/* FHS compliant systems */
#elif defined(__unix__) || defined(GLAVA_UNIX)
#ifndef SHADER_INSTALL_PATH
#define SHADER_INSTALL_PATH "/etc/xdg/glava"
#endif
#define SHADER_USER_PATH user_config_path()
#define GLAVA_XDG_USER_PATH
/* OSX */
#elif (defined(__APPLE__) && defined(__MACH__)) || defined(GLAVA_OSX)
#ifndef SHADER_INSTALL_PATH
#define SHADER_INSTALL_PATH "/Library/glava"
#endif
#define SHADER_USER_PATH FORMAT("%s/Library/Preferences/glava", ENV("HOME", "/"))
#else
#error "Unsupported target system"
#endif

#ifndef ACCESSPERMS
#define ACCESSPERMS (S_IRWXU|S_IRWXG|S_IRWXO) /* 0777 */
#endif

static volatile bool reload = false;

#ifdef GLAVA_XDG_USER_PATH
/* $XDG_CONFIG_HOME/glava, else ~/.config/glava. The XDG spec ignores an empty or relative
   XDG_CONFIG_HOME; a missing or relative HOME is looked up in the user database. */
static char* user_config_path(void) {
    const char* xdg = getenv("XDG_CONFIG_HOME");
    if (xdg && xdg[0] == '/')
        return FORMAT("%s/glava", xdg);
    const char* home = getenv("HOME");
    if (!home || home[0] != '/') {
        struct passwd* pw = getpwuid(getuid());
        home = pw && pw->pw_dir && pw->pw_dir[0] == '/' ? pw->pw_dir : NULL;
    }
    if (!home) {
        fprintf(stderr, "Neither XDG_CONFIG_HOME nor HOME is set, and the user database has no home "
                "directory: no user configuration\n");
        home = "/nonexistent";
    }
    return FORMAT("%s/.config/glava", home);
}
#endif

/* A terminate or reload that arrives while there is no renderer (the WM wait, compiling shaders,
   between reloads) is kept here and applied once there is one, instead of being lost */
enum { PENDING_NONE, PENDING_RELOAD, PENDING_TERMINATE };
static int pending = PENDING_NONE;

bool glava_terminate_pending(void) {
    return __atomic_load_n(&pending, __ATOMIC_SEQ_CST) == PENDING_TERMINATE;
}

/* exit, with the status recorded for --status-fd's exit event */
__attribute__((noreturn)) static void glava_exit(int status) {
    status_set_exit(status);
    exit(status);
}
__attribute__((noreturn, visibility("default"))) void glava_return_builtin(void) { glava_exit(EXIT_SUCCESS); }
/* The status glava_abort's default exits with: glava_config_abort sets GLAVA_EXIT_CONFIG first */
static int abort_status = EXIT_FAILURE;
__attribute__((noreturn, visibility("default"))) void glava_abort_builtin (void) { glava_exit(abort_status); }
__attribute__((noreturn, visibility("default"))) void (*glava_return)     (void) = glava_return_builtin;
__attribute__((noreturn, visibility("default"))) void (*glava_abort)      (void) = glava_abort_builtin;
static jmp_buf* config_recover = NULL;
void glava_config_recover(jmp_buf* to) { config_recover = to; }
jmp_buf* glava_config_recover_get(void) { return config_recover; }
__attribute__((noreturn)) void glava_config_rethrow(jmp_buf* outer) {
    config_recover = outer;
    glava_config_abort();
}
__attribute__((noreturn)) void glava_config_abort(void) {
    if (config_recover) {
        jmp_buf* to = config_recover;
        config_recover = NULL;
        longjmp(*to, 1);
    }
    abort_status = GLAVA_EXIT_CONFIG;
    glava_abort();
}

/* Copy installed shaders/configuration from the installed location
   (usually /etc/xdg). Modules (folders) will be linked instead of
   copied. */
#if !defined(GLAVA_STANDALONE) && (defined(__unix__) || defined(GLAVA_UNIX))
/* The shader search path: the user directory, then each $XDG_CONFIG_DIRS entry's glava/ that
   exists (default /etc/xdg, in the spec's order), then the compiled-in install path, skipping
   duplicates. rd_new loads from the first directory with the entry file and falls back to the
   last one for includes, env_*.glsl and modules, so the install path, whose shaders match this
   binary, must stay last. Free with free_search_path. */
static const char** shader_search_path(const char* user, const char* install) {
    const char* env = getenv("XDG_CONFIG_DIRS");
    if (!env || !*env)
        env = "/etc/xdg";
    size_t cap = 3;
    for (const char* p = env; *p; ++p)
        if (*p == ':') ++cap;
    const char** out = calloc(cap + 1, sizeof(*out));
    char* resolved[cap + 1];
    size_t n = 0;
    char* install_real = realpath(install, NULL);
    out[n] = user; resolved[n] = NULL; ++n;
    for (const char* p = env; *p; ) {
        size_t len = strcspn(p, ":");
        if (len > 0 && p[0] == '/') { /* the spec ignores relative entries */
            size_t sz = len + sizeof("/glava");
            char* dir = malloc(sz);
            snprintf(dir, sz, "%.*s/glava", (int) len, p);
            char* real = realpath(dir, NULL);
            struct stat st;
            bool keep = real && !stat(real, &st) && S_ISDIR(st.st_mode)
                && !(install_real && !strcmp(install_real, real));
            for (size_t t = 1; keep && t < n; ++t)
                if (resolved[t] && !strcmp(resolved[t], real)) keep = false;
            if (keep) {
                out[n] = dir; resolved[n] = real; ++n;
            } else {
                free(dir);
                free(real);
            }
        }
        p += len;
        if (*p == ':') ++p;
    }
    for (size_t t = 1; t < n; ++t)
        free(resolved[t]);
    free(install_real);
    out[n++] = install;
    out[n] = NULL;
    return out;
}
#else
static const char** shader_search_path(const char* user, const char* install) {
    const char** out = calloc(3, sizeof(*out));
    out[0] = user;
    out[1] = install;
    return out;
}
#endif

/* Free a shader_search_path result: the array and the XDG_CONFIG_DIRS entries it allocated
   (it borrows the user path and the install path, the last entry) */
static void free_search_path(const char** search) {
    for (size_t t = 1; search[t] && search[t + 1]; ++t)
        free((char*) search[t]);
    free(search);
}

/* The -r requests (`requests_sz` counts their NULL) followed by the --pipe `#request` commands, NULL-terminated.
   The strings stay their owners'; free only the array. */
static char** merge_requests(char** requests, size_t requests_sz, const struct rd_overrides* o) {
    char** run = malloc(sizeof(char*) * (requests_sz + o->requests_sz));
    memcpy(run, requests, sizeof(char*) * (requests_sz - 1));
    memcpy(run + requests_sz - 1, o->requests, sizeof(char*) * o->requests_sz);
    run[requests_sz - 1 + o->requests_sz] = NULL;
    return run;
}

/* The -D values (`defines_sz` counts the NULL entry), each replaced by a --pipe `#define` of the same name, then
   the `#define`s that name others, NULL-terminated, with no hits counted. Free only the array. */
static struct glsl_define* merge_defines(const struct glsl_define* defines, size_t defines_sz,
                                         const struct rd_overrides* o) {
    struct glsl_define* run = malloc(sizeof(*run) * (defines_sz + o->defines_sz));
    size_t n = 0;
    for (size_t d = 0; d + 1 < defines_sz; ++d)
        run[n++] = (struct glsl_define) { .name = defines[d].name, .value = defines[d].value };
    for (size_t t = 0; t < o->defines_sz; ++t) {
        size_t d;
        for (d = 0; d < n && strcmp(run[d].name, o->define_names[t]); ++d);
        if (d == n) ++n;
        run[d] = (struct glsl_define) { .name = o->define_names[t], .value = o->define_values[t] };
    }
    run[n] = (struct glsl_define) { .name = NULL };
    return run;
}

/* A reload's status event, with the ID of the `#reload ID` it answers when one was given */
static void reload_event(const char* event, const char* id) {
    if (id[0]) status_event(event, "s", "id", id);
    else       status_event(event, "");
}

static void free_overrides(struct rd_overrides* o) {
    for (size_t t = 0; t < o->requests_sz; ++t)
        free(o->requests[t]);
    free(o->requests);
    for (size_t t = 0; t < o->defines_sz; ++t) {
        free(o->define_names[t]);
        free(o->define_values[t]);
    }
    free(o->define_names);
    free(o->define_values);
    *o = (struct rd_overrides) { 0 };
}

/* `dst` becomes a copy of `src` (its own strings) */
static void copy_overrides(struct rd_overrides* dst, const struct rd_overrides* src) {
    free_overrides(dst);
    dst->requests      = malloc(sizeof(char*) * (src->requests_sz + 1));
    dst->define_names  = malloc(sizeof(char*) * (src->defines_sz + 1));
    dst->define_values = malloc(sizeof(char*) * (src->defines_sz + 1));
    for (size_t t = 0; t < src->requests_sz; ++t)
        dst->requests[t] = strdup(src->requests[t]);
    for (size_t t = 0; t < src->defines_sz; ++t) {
        dst->define_names[t]  = strdup(src->define_names[t]);
        dst->define_values[t] = strdup(src->define_values[t]);
    }
    dst->requests_sz = src->requests_sz;
    dst->defines_sz  = src->defines_sz;
}

/* Whether `b` captures audio as `a` does, so a soft reload can keep the audio thread */
static bool same_audio(const glava_renderer* a, const glava_renderer* b) {
    const char* sa = a->audio_source_request ? a->audio_source_request : "";
    const char* sb = b->audio_source_request ? b->audio_source_request : "";
    return a->bufsize_request == b->bufsize_request && a->rate_request == b->rate_request
        && a->samplesize_request == b->samplesize_request && a->latency_request == b->latency_request
        && a->mirror_input == b->mirror_input && !strcmp(sa, sb);
}

/* The running audio thread and its state (glava_entry's locals), for glava_stop_audio */
static struct audio_data* live_audio = NULL;
static pthread_t          live_audio_thread;
static float*             live_audio_bufs[4]; /* b0, b1, lb, rb */

static void stop_audio(struct audio_data* audio, pthread_t thread, float* b0, float* b1, float* lb, float* rb) {
    int status;
    if (live_audio == audio) live_audio = NULL;
    audio->terminate = 1;
    if ((status = pthread_join(thread, NULL)))
        fprintf(stderr, "Failed to join with audio thread: %s\n", strerror(status));
    free(audio->source);
    free(b0);
    free(b1);
    free(lb);
    free(rb);
}

/* The first system directory (after the user's) that has an rc.glsl, or the install path (last) */
static const char* config_source(const char** search) {
    size_t t;
    for (t = 1; search[t + 1]; ++t) {
        size_t sz = strlen(search[t]) + sizeof("/rc.glsl");
        char rc[sz];
        snprintf(rc, sz, "%s/rc.glsl", search[t]);
        if (!access(rc, R_OK))
            return search[t];
    }
    return search[t];
}

/* mkdir -p: create `dest` and any missing parent directories */
static int mkdir_parents(const char* dest, mode_t mode) {
    size_t len = strlen(dest);
    char buf[len + 1];
    memcpy(buf, dest, len + 1);
    for (char* p = buf + 1; *p; ++p) {
        if (*p != '/')
            continue;
        *p = '\0';
        if (mkdir(buf, mode) && errno != EEXIST)
            return -1;
        *p = '/';
    }
    if (mkdir(buf, mode) && errno != EEXIST)
        return -1;
    return 0;
}

/* Whether both paths lead to the same file or directory, through any links */
static bool same_file(const char* a, const char* b) {
    struct stat sa, sb;
    return !stat(a, &sa) && !stat(b, &sb) && sa.st_dev == sb.st_dev && sa.st_ino == sb.st_ino;
}

/* End a command that only prints: a full disk or a closed pipe is a failure, not a short output with status 0 */
__attribute__((noreturn)) static void printed(void) {
    if (fflush(stdout) || ferror(stdout)) {
        fprintf(stderr, "Error: writing the standard output failed: %s\n", strerror(errno));
        glava_abort();
    }
    glava_return();
}

static bool same_contents(const char* a, const char* b) {
    FILE* fa = fopen(a, "rb"), * fb = fopen(b, "rb");
    bool same = fa && fb;
    while (same) {
        char ba[4096], bb[4096];
        size_t na = fread(ba, 1, sizeof(ba), fa), nb = fread(bb, 1, sizeof(bb), fb);
        same = na == nb && !memcmp(ba, bb, na) && !ferror(fa) && !ferror(fb);
        if (na < sizeof(ba)) break;
    }
    if (fa) fclose(fa);
    if (fb) fclose(fb);
    return same;
}

/* An edited file about to be replaced moves to NAME.bak, or NAME.bak.1, .2, ... when there is one already */
static bool back_up(const char* f) {
    char to[strlen(f) + 24];
    struct stat st;
    snprintf(to, sizeof(to), "%s.bak", f);
    for (unsigned n = 1; !lstat(to, &st); ++n)
        snprintf(to, sizeof(to), "%s.bak.%u", f, n);
    if (rename(f, to)) {
        fprintf(stderr, "could not back up '%s', so it stays as it is: %s\n", f, strerror(errno));
        return false;
    }
    printf("'%s' was changed: kept as '%s'\n", f, to);
    return true;
}

/* false when a file or link could not be copied (each one said why) */
static bool copy_cfg(const char* path, const char* dest, bool verbose) {
    bool ok = true;
    size_t
        sl   = strlen(path),
        tl   = strlen(dest),
        pgsz = (size_t) getpagesize(); /* optimal buffer size */
    DIR* dir = opendir(path);
    if (!dir) {
        fprintf(stderr, "'%s' does not exist\n", path);
        glava_abort();
    }

    /* the user's umask applies: directories 0777 and files 0666 before it */
    if (mkdir_parents(dest, ACCESSPERMS)) {
        fprintf(stderr, "could not create directory '%s': %s\n", dest, strerror(errno));
        glava_abort();
    }
    
    /* a user directory that links to the installed one: opening the copies would empty the files they come from */
    if (same_file(path, dest)) {
        fprintf(stderr, "'%s' is the installed configuration itself ('%s'): nothing to copy\n", dest, path);
        closedir(dir);
        glava_abort();
    }

    struct dirent* d;
    while ((d = readdir(dir)) != NULL) {
        if (!strcmp(d->d_name, ".") || !strcmp(d->d_name, ".."))
            continue;
        int type = 0;
        size_t
            dl = strlen(d->d_name),
            pl = sl + dl + 2,
            fl = tl + dl + 2;
        char p[pl], f[fl];
        snprintf(p, pl, "%s/%s", path, d->d_name);
        snprintf(f, fl, "%s/%s", dest, d->d_name);
        
        if (d->d_type == DT_REG || d->d_type == DT_DIR) /* don't bother with stat if we already have the type */
            type = d->d_type == DT_REG ? 1 : 2;
        else if (d->d_type == DT_UNKNOWN || d->d_type == DT_LNK) {
            /* stat follows links: a shader directory made of links (stow, Nix) copies what they point to */
            struct stat st;
            if (stat(p, &st)) {
                ok = false;
                fprintf(stderr, "failed to stat '%s': %s\n", p, strerror(errno));
            } else
                type = S_ISREG(st.st_mode) ? 1 : (S_ISDIR(st.st_mode) ? 2 : 0);
        }
        
        switch (type) {
            case 1: {
                int source = -1, dest = -1;
                uint8_t buf[pgsz];
                ssize_t r, w = 0, a;
                /* WM presets (env_<WM>.glsl) are always read from the system directory, so a user copy would
                   never be used; env_default.glsl is read from the user's directory, so it is copied */
                if (!strncmp(d->d_name, "env_", 4) && strcmp(d->d_name, "env_default.glsl"))
                    break;
                if (same_file(p, f)) { /* a link to the installed file: it stays one */
                    if (verbose)
                        printf("keep '%s', a link to '%s'\n", f, p);
                    break;
                }
                struct stat there;
                if (!stat(f, &there)) {
                    if (S_ISREG(there.st_mode) && same_contents(p, f)) {
                        if (verbose)
                            printf("keep '%s', the same as '%s'\n", f, p);
                        break;
                    }
                    if (!back_up(f)) {
                        ok = false;
                        break;
                    }
                }
                if ((source = open(p, O_RDONLY)) < 0) {
                    ok = false;
                    fprintf(stderr, "failed to open (source) '%s': %s\n", p, strerror(errno));
                    goto cleanup;
                }
                if ((dest = open(f, O_TRUNC | O_WRONLY | O_CREAT,
                                 S_IRUSR | S_IWUSR | S_IRGRP | S_IWGRP | S_IROTH | S_IWOTH)) < 0) {
                    ok = false;
                    fprintf(stderr, "failed to open (destination) '%s': %s\n", f, strerror(errno));
                    goto cleanup;
                }
                while ((r = read(source, buf, pgsz)) > 0) {
                    for (a = 0; a < r && (w = write(dest, buf + a, r - a)) > 0; a += w);
                    if (w < 0) {
                        ok = false;
                        fprintf(stderr, "error while writing '%s': %s\n", f, strerror(errno));
                        goto cleanup;
                    }
                }
                if (r < 0) {
                    ok = false;
                    fprintf(stderr, "error while reading '%s': %s\n", p, strerror(errno));
                    goto cleanup;
                }
                if (verbose)
                    printf("copy '%s' -> '%s'\n", p, f);
            cleanup:
                if (source >= 0) close(source);
                if (dest >= 0) close(dest);
            }
            break;
            case 2: {
                /* A link target is resolved from the link's directory, not the current one: standalone
                   builds copy from a cwd-relative path (../shaders/glava), so make it absolute. */
                char cwd[PATH_MAX], target[PATH_MAX + pl];
                if (p[0] != '/' && getcwd(cwd, sizeof(cwd)))
                    snprintf(target, sizeof(target), "%s/%s", cwd, p);
                else
                    snprintf(target, sizeof(target), "%s", p);
                if (!symlink(target, f)) {
                    if (verbose)
                        printf("symlink '%s' -> '%s'\n", target, f);
                } else if (errno != EEXIST) {
                    ok = false;
                    fprintf(stderr, "failed to symlink '%s' -> '%s': %s\n", target, f, strerror(errno));
                } else {
                    /* A link from an older copy (an install since moved or removed) is replaced; a
                       directory of the user's own (a module copied to edit) is kept */
                    char old[PATH_MAX + pl];
                    ssize_t ol = readlink(f, old, sizeof(old) - 1);
                    if (ol >= 0) {
                        old[ol] = '\0';
                        if (strcmp(old, target)) {
                            if (unlink(f) || symlink(target, f)) {
                                ok = false;
                                fprintf(stderr, "failed to replace symlink '%s' -> '%s': %s\n",
                                        target, f, strerror(errno));
                            } else if (verbose)
                                printf("symlink '%s' -> '%s' (was '%s')\n", target, f, old);
                        }
                    }
                }
                break;
            }
        }
    }
    closedir(dir);
    return ok;
}

#include "version.h"

#define GLAVA_VERSION_STRING "GLava (glava) " GLAVA_VERSION " (" GLAVA_RELEASE_TYPE ")"

/* long-only options */
enum { OPT_COLOR = 256, OPT_LIST, OPT_COMPLETION, OPT_CHECK, OPT_PRINT_WINDOW, OPT_CONFIG_DIR, OPT_STRICT, OPT_STATUS_FD,
       OPT_MONITOR };

static const char* opt_str = "dhvVe:Cm:b:r:a:s:D:i::p::";
static struct option p_opts[] = {
    {"help",        no_argument,       0, 'h'},
    {"verbose",     no_argument,       0, 'v'},
    {"desktop",     no_argument,       0, 'd'},
    {"audio",       required_argument, 0, 'a'},
    {"source",      required_argument, 0, 's'},
    {"define",      required_argument, 0, 'D'},
    {"request",     required_argument, 0, 'r'},
    {"entry",       required_argument, 0, 'e'},
    {"force-mod",   required_argument, 0, 'm'},
    {"copy-config", no_argument,       0, 'C'},
    {"backend",     required_argument, 0, 'b'},
    {"pipe",        optional_argument, 0, 'p'},
    {"stdin",       optional_argument, 0, 'i'},
    {"version",     no_argument,       0, 'V'},
    {"color",       required_argument, 0, OPT_COLOR},
    {"list",        required_argument, 0, OPT_LIST},
    {"completion",  required_argument, 0, OPT_COMPLETION},
    {"check",       no_argument,       0, OPT_CHECK},
    {"print-window", no_argument,      0, OPT_PRINT_WINDOW},
    {"config-dir",  required_argument, 0, OPT_CONFIG_DIR},
    {"strict",      no_argument,       0, OPT_STRICT},
    {"status-fd",   required_argument, 0, OPT_STATUS_FD},
    {"monitor",     required_argument, 0, OPT_MONITOR},
    #ifdef GLAVA_DEBUG
    {"run-tests",   no_argument,       0, 'T'},
    #endif
    {0,             0,                 0,  0 }
};

#define append_buf(buf, sz_store, ...)                      \
    ({                                                      \
        buf = realloc(buf, ++(*sz_store) * sizeof(*buf));   \
        buf[*sz_store - 1] = __VA_ARGS__;                   \
    })

/* Wait for glava_renderer target texture to be initialized and valid */
__attribute__((visibility("default")))
void glava_stop_audio(void) {
    struct audio_data* audio = live_audio;
    if (!audio) return;
    live_audio = NULL;
    audio->terminate = 1;
    int status = pthread_join(live_audio_thread, NULL);
    if (status) fprintf(stderr, "Failed to join with audio thread: %s\n", strerror(status));
    /* glava_entry is left by a jump (the OBS plugin), so its stop_audio never runs: free what it would */
    free(audio->source);
    audio->source = NULL;
    for (size_t t = 0; t < sizeof(live_audio_bufs) / sizeof(*live_audio_bufs); ++t) {
        free(live_audio_bufs[t]);
        live_audio_bufs[t] = NULL;
    }
}

__attribute__((visibility("default")))
bool glava_wait_until(glava_handle* ref, const volatile bool* give_up) {
    struct timespec step = { .tv_sec = 0, .tv_nsec = 10 * 1000000 };
    while (__atomic_load_n(ref, __ATOMIC_SEQ_CST) == NULL) {
        if (*give_up) return false;
        nanosleep(&step, NULL);
    }
    struct glava_renderer* r = *ref;
    pthread_mutex_lock(&r->lock);
    while (r->flag == false) {
        if (*give_up) {
            pthread_mutex_unlock(&r->lock);
            return false;
        }
        struct timespec until;
        clock_gettime(CLOCK_REALTIME, &until);
        until.tv_nsec += 50 * 1000000;
        if (until.tv_nsec >= 1000000000) { until.tv_sec += 1; until.tv_nsec -= 1000000000; }
        pthread_cond_timedwait(&r->cond, &r->lock, &until);
    }
    pthread_mutex_unlock(&r->lock);
    return true;
}

__attribute__((visibility("default")))
void glava_wait(glava_handle* ref) {
    while(__atomic_load_n(ref, __ATOMIC_SEQ_CST) == NULL) {
        /* Edge case: handle has not been assigned */
        struct timespec tv = {
            .tv_sec = 0, .tv_nsec = 10 * 1000000
        };
        nanosleep(&tv, NULL);
    }
    pthread_mutex_lock(&(*ref)->lock);
    while ((*ref)->flag == false)
        pthread_cond_wait(&(*ref)->cond, &(*ref)->lock);
    pthread_mutex_unlock(&(*ref)->lock);
}

__attribute__((visibility("default")))
unsigned int glava_tex(glava_handle r) {
    return r->off_tex;
}

/* Atomic size request */
__attribute__((visibility("default")))
void glava_sizereq(glava_handle r, int x, int y, int w, int h) {
    r->sizereq = (typeof(r->sizereq)) { .x = x, .y = y, .w = w, .h = h };
    __atomic_store_n(&r->sizereq_flag, GLAVA_REQ_RESIZE, __ATOMIC_SEQ_CST);
}

/* Atomic terminate request */
__attribute__((visibility("default")))
void glava_terminate(glava_handle* ref) {
    /* always recorded, first: the renderer's `alive` alone reads the same as a reload's, so a reload piped just
       before this (rd->reload_request) would go ahead and the terminate would be lost */
    __atomic_store_n(&pending, PENDING_TERMINATE, __ATOMIC_SEQ_CST);
    glava_handle store = __atomic_exchange_n(ref, NULL, __ATOMIC_SEQ_CST);
    if (store)
        __atomic_store_n(&store->alive, false, __ATOMIC_SEQ_CST);
}

/* Atomic reload request */
__attribute__((visibility("default")))
void glava_reload(glava_handle* ref) {
    glava_handle store = __atomic_exchange_n(ref, NULL, __ATOMIC_SEQ_CST);
    if (store) {
        __atomic_store_n(&reload,       true,  __ATOMIC_SEQ_CST);
        __atomic_store_n(&store->alive, false, __ATOMIC_SEQ_CST);
    } else {
        int none = PENDING_NONE; /* a pending terminate wins */
        __atomic_compare_exchange_n(&pending, &none, PENDING_RELOAD, false,
                                    __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST);
    }
}


/* Main entry */
/* This thread reads and writes numbers with a decimal point: a program GLava runs inside (OBS, anything with Qt) may
   have set a locale with a comma, which shaders and configuration files do not use. The rest of the locale stays */
static void numbers_with_a_point(void) {
    static pthread_mutex_t once = PTHREAD_MUTEX_INITIALIZER;
    static locale_t c_numbers = (locale_t) 0; /* kept for good: a thread may still use it when glava_entry is left */
    pthread_mutex_lock(&once);
    if (!c_numbers) {
        locale_t now = duplocale(uselocale((locale_t) 0));
        c_numbers = newlocale(LC_NUMERIC_MASK, "C", now);
        if (!c_numbers && now) freelocale(now);
    }
    pthread_mutex_unlock(&once);
    if (c_numbers) uselocale(c_numbers);
}

__attribute__((visibility("default")))
void glava_entry(int argc, char** argv, glava_handle* ret) {
    numbers_with_a_point();
    const double bench_t_entry = bench_now(); /* for GLAVA_BENCH first_frame_ms */

    /* Evaluate these macros only once, since they allocate */
    const char
        * install_path    = SHADER_INSTALL_PATH,
        * user_path       = SHADER_USER_PATH,
        * entry           = "rc.glsl",
        * force           = NULL,
        * backend         = NULL,
        * audio_impl_name = "pulseaudio";
    int stdin_type = STDIN_TYPE_NONE;
    
    char**          requests    = malloc(1);
    size_t          requests_sz = 0;
    char**          owned       = malloc(1); /* strings glava allocated itself (-s, -m, -D), freed at the end */
    struct glsl_define* defines = malloc(1);
    size_t          defines_sz  = 0;
    size_t          owned_sz    = 0;
    struct rd_bind* binds       = malloc(1);
    size_t          binds_sz    = 0;
    
    bool verbose = false, copy_mode = false, desktop = false, test = false, show_help = false, check = false,
        print_window = false, strict = false;
    enum cli_color color_mode = CLI_COLOR_AUTO;
    const char* list_kind = NULL, * completion_shell = NULL;
    
    int c, idx;
    while ((c = getopt_long(argc, argv, opt_str, p_opts, &idx)) != -1) {
        switch (c) {
            case 'v': verbose   = true;   break;
            case 'C': copy_mode = true;   break;
            case 'd': desktop   = true;   break;
            case 'r': append_buf(requests, &requests_sz, optarg); break;
            case 'e': entry           = optarg; break;
            case 'm': force           = optarg; break;
            case 'b': backend         = optarg; break;
            case 'a': audio_impl_name = optarg; break;
            case 's': {
                /* Same as -r 'setsource "SOURCE"', in command-line order with the other requests */
                if (strpbrk(optarg, "\"\n")) {
                    fprintf(stderr, "Error: --source cannot contain '\"' or a newline\n");
                    glava_config_abort();
                }
                size_t sz = strlen(optarg) + sizeof("setsource \"\"");
                char* req = malloc(sz);
                snprintf(req, sz, "setsource \"%s\"", optarg);
                append_buf(requests, &requests_sz, req);
                append_buf(owned, &owned_sz, req);
                break;
            }
            case OPT_MONITOR: {
                /* Same as -r 'setmonitor "MONITOR"', in command-line order with the other requests */
                if (!optarg[0] || strpbrk(optarg, "\"\n")) {
                    fprintf(stderr, "Error: --monitor needs a monitor name, without '\"' or a newline\n");
                    glava_config_abort();
                }
                size_t sz = strlen(optarg) + sizeof("setmonitor \"\"");
                char* req = malloc(sz);
                snprintf(req, sz, "setmonitor \"%s\"", optarg);
                append_buf(requests, &requests_sz, req);
                append_buf(owned, &owned_sz, req);
                break;
            }
            case 'D': {
                /* NAME=VALUE: NAME is an identifier; the value is the rest, as in the shader */
                const char* eq = strchr(optarg, '=');
                size_t nlen = eq ? (size_t) (eq - optarg) : 0;
                bool ok = nlen > 0 && !(optarg[0] >= '0' && optarg[0] <= '9') && !strchr(eq, '\n');
                for (size_t c = 0; ok && c < nlen; ++c)
                    ok = isalnum((unsigned char) optarg[c]) || optarg[c] == '_';
                if (!ok) {
                    fprintf(stderr, "Error: --define needs NAME=VALUE with NAME an identifier: \"%s\"\n", optarg);
                    glava_config_abort();
                }
                /* a repeated NAME takes the last value, like the rest of the command line */
                size_t d;
                for (d = 0; d < defines_sz; ++d) {
                    if (strlen(defines[d].name) == nlen && !strncmp(defines[d].name, optarg, nlen)) {
                        defines[d].value = eq + 1;
                        break;
                    }
                }
                if (d < defines_sz)
                    break;
                char* name = strndup(optarg, nlen);
                append_buf(owned, &owned_sz, name);
                append_buf(defines, &defines_sz, ((struct glsl_define) { .name = name, .value = eq + 1 }));
                break;
            }
            case '?': glava_config_abort(); break;
            case 'V':
                puts(GLAVA_VERSION_STRING);
                printed();
                break;
            case OPT_COLOR:
                if (!cli_parse_color(optarg, &color_mode)) {
                    fprintf(stderr, "Error: invalid --color value \"%s\" (auto, always or never)\n", optarg);
                    glava_config_abort();
                }
                break;
            case OPT_LIST:       list_kind       = optarg; break;
            case OPT_COMPLETION: completion_shell = optarg; break;
            case OPT_CHECK:      check = true;              break;
            case OPT_STRICT:     strict = true;             break;
            case OPT_STATUS_FD: {
                /* events as JSON lines on a descriptor the caller opened (status.h) */
                char* end;
                errno = 0;
                long fd = strtol(optarg, &end, 10);
                if (errno || end == optarg || *end || fd < 0 || fd > INT_MAX || !status_open((int) fd)) {
                    fprintf(stderr, "--status-fd=%s: not an open file descriptor\n", optarg);
                    glava_exit(GLAVA_EXIT_CONFIG);
                }
                break;
            }
            case OPT_PRINT_WINDOW: print_window = true;     break;
            case OPT_CONFIG_DIR:
                /* the user configuration directory, instead of $XDG_CONFIG_HOME/glava */
                if (!optarg[0]) {
                    /* an empty path would name the root directory */
                    fprintf(stderr, "--config-dir needs a directory (got an empty one)\n");
                    glava_exit(GLAVA_EXIT_CONFIG);
                }
                user_path = optarg;
                break;
            default:
            case 'h': show_help = true; break;
            case 'p': {
                if (stdin_type != STDIN_TYPE_NONE) goto conflict_error;
                char* parsed_name = NULL;
                const char* parsed_type = NULL;
                if (optarg) {
                    size_t in_sz = strlen(optarg);
                    int sep = -1;
                    for (size_t t = 0; t < in_sz; ++t) {
                        switch (optarg[t]) {
                            case ' ': optarg[t] = '\0';    goto after;
                            case ':': sep       = (int) t; break;
                        }
                    }
                after:
                    if (sep >= 0) {
                        parsed_type = optarg + sep + 1;
                        optarg[sep] = '\0';
                    }
                    parsed_name = optarg;
                } else parsed_name = PIPE_DEFAULT;
                if (*parsed_name == '\0') {
                    fprintf(stderr, "Error: invalid pipe binding name: \"%s\"\n"
                            "Zero length names are not permitted.\n", parsed_name);
                    glava_config_abort();
                }
                if (strcmp(parsed_name, PIPE_DEFAULT) && (parsed_name[0] == '_' || strstr(parsed_name, "__"))) {
                    /* its uniform would be _IN__name or hold "__", a name OpenGL reserves (NVIDIA refuses it) */
                    fprintf(stderr, "Error: invalid pipe binding name: \"%s\"\n"
                            "Names may not start with '_' or contain \"__\" (OpenGL reserves names with \"__\").\n",
                            parsed_name);
                    glava_config_abort();
                }
                for (char* c = parsed_name; *c != '\0'; ++c) {
                    switch (*c) {
                        case '0' ... '9':
                            if (c == parsed_name) {
                                fprintf(stderr, "Error: invalid pipe binding name: \"%s\" ('%c')\n"
                                        "Valid names may not start with a number.\n", parsed_name, *c);
                                glava_config_abort();
                            }
                        case 'a' ... 'z':
                        case 'A' ... 'Z':
                        case '_': continue;
                        default:
                            fprintf(stderr, "Error: invalid pipe binding name: \"%s\" ('%c')\n"
                                    "Valid names may only contain [a..z], [A..Z], [0..9] "
                                    "and '_' characters.\n", parsed_name, *c);
                            glava_config_abort();
                    }
                }
                for (size_t t = 0; t < binds_sz; ++t) {
                    if (!strcmp(binds[t].name, parsed_name)) {
                        fprintf(stderr, "Error: attempted to re-bind pipe argument: \"%s\"\n", parsed_name);
                        glava_config_abort();
                    }
                }
                int type = -1;
                if (parsed_type == NULL || strlen(parsed_type) == 0) {
                    type = STDIN_TYPE_VEC4;
                    parsed_type = bind_types[STDIN_TYPE_VEC4].n;
                } else {
                    for (size_t t = 0 ; bind_types[t].n != NULL; ++t) {
                        if (!strcmp(bind_types[t].n, parsed_type)) {
                            type = bind_types[t].i;
                            parsed_type = bind_types[t].n;
                            break;
                        }
                    }
                }
                if (type == -1) {
                    fprintf(stderr, "Error: Unsupported `--pipe` GLSL type: \"%s\"\n", parsed_type);
                    glava_config_abort();
                }
                if (!strcmp(parsed_name, PIPE_BACKGROUND) && type != STDIN_TYPE_VEC4) {
                    fprintf(stderr, "Error: `--pipe=" PIPE_BACKGROUND "` sets the background color, a vec4, not %s\n",
                            parsed_type);
                    glava_config_abort();
                }
                struct rd_bind bd = {
                    .name  = parsed_name,
                    .type  = type,
                    .stype = parsed_type
                };
                append_buf(binds, &binds_sz, bd);
                break;
            }
            case 'i': {
                if (binds_sz > 0) goto conflict_error;
                fprintf(stderr, "Warning: `--stdin` is deprecated and will be "
                        "removed in a future release, use `--pipe` instead. \n");
                stdin_type = -1;
                if (optarg == NULL) {
                    stdin_type = STDIN_TYPE_VEC4;
                } else {
                    for (size_t t = 0 ; bind_types[t].n != NULL; ++t) {
                        if (!strcmp(bind_types[t].n, optarg)) {
                            stdin_type = bind_types[t].i;
                            break;
                        }
                    }
                }
                if (stdin_type == -1) {
                    fprintf(stderr, "Error: Unsupported `--stdin` GLSL type: \"%s\"\n", optarg);
                    glava_config_abort();
                }
                break;
            }
            conflict_error:
                fprintf(stderr, "Error: cannot use `--pipe` and `--stdin` together\n");
                glava_config_abort();
                #ifdef GLAVA_DEBUG
            case 'T': {
                entry = "test_rc.glsl";
                test  = true;
            }
                #endif
        }
    }

    /* glava's commands, `help [TOPIC]` and `completion SHELL`; any other operand is a mistake, often a value meant
       for an option whose value must be attached */
    const char* command = NULL, * operand = NULL;
    if (optind < argc && cli_is_command(argv[optind])) {
        command = argv[optind++];
        if (optind < argc) operand = argv[optind++];
    }
    if (optind < argc) {
        fprintf(stderr, "Unexpected argument '%s'", argv[optind]);
        const char* prev = argv[optind - 1];
        if (!strcmp(prev, "-p") || !strcmp(prev, "--pipe"))
            fprintf(stderr, ": a --pipe binding is attached to the option (--pipe=%s or -p%s)", argv[optind], argv[optind]);
        else if (!strcmp(prev, "-i") || !strcmp(prev, "--stdin"))
            fprintf(stderr, ": a --stdin type is attached to the option (--stdin=%s or -i%s)", argv[optind], argv[optind]);
        else if (argv[optind][0] != '-')
            fprintf(stderr, ": a module is chosen with -m %s", argv[optind]);
        fprintf(stderr, "\nSee 'glava --help'.\n");
        glava_exit(GLAVA_EXIT_CONFIG);
    }

    /* Informational options run after parsing, so --color applies wherever it appears */
    const char** system_shader_paths = shader_search_path(user_path, install_path);
    const struct cli_paths cli_paths = {
        .user = user_path, .system = install_path, .system_dirs = &system_shader_paths[1] };
    if (command) {
        bool color = cli_use_color(color_mode, stdout);
        if (show_help || (!strcmp(command, "help") && operand && cli_is_command(operand))) {
            /* `glava SUB --help`, `glava SUB -h` and `glava help SUB` are the same page */
            cli_print_command_help(stdout, color, show_help ? command : operand);
            printed();
        }
        if (!strcmp(command, "help")) {
            if (!operand)
                cli_print_help(stdout, color, audio_impl_name, &cli_paths);
            else if (!cli_print_topic(stdout, color, operand, audio_impl_name, &cli_paths)) {
                fprintf(stderr, "Error: no help topic \"%s\" (glava --list=topics lists them)\n", operand);
                glava_config_abort();
            }
            printed();
        }
        if (!operand) {
            fprintf(stderr, "Error: glava completion needs a shell: zsh, bash or fish\n");
            glava_config_abort();
        }
        completion_shell = operand;
    }
    if (copy_mode && check) {
        fprintf(stderr, "Error: --check and --copy-config do different things: run one, then the other\n");
        glava_config_abort();
    }
    if (strict && !check && !show_help) {
        fprintf(stderr, "Error: --strict only applies to --check\n");
        glava_config_abort();
    }
    if (show_help) {
        cli_print_help(stdout, cli_use_color(color_mode, stdout), audio_impl_name, &cli_paths);
        printed();
    }
    if (list_kind) {
        enum cli_list_result listed = cli_list(stdout, list_kind, audio_impl_name, force, &cli_paths);
        if (listed == CLI_LIST_FAILED)
            glava_config_abort();
        if (listed == CLI_LIST_UNKNOWN) {
            fprintf(stderr, "Error: unknown --list kind \"%s\" (", list_kind);
            for (size_t t = 0; cli_list_kinds[t]; ++t)
                fprintf(stderr, "%s%s", t ? ", " : "", cli_list_kinds[t]);
            fprintf(stderr, ")\n");
            glava_config_abort();
        }
        printed();
    }
    if (completion_shell) {
        if (!cli_completion(stdout, completion_shell)) {
            fprintf(stderr, "Error: unknown --completion shell \"%s\" (zsh, bash or fish)\n",
                    completion_shell);
            glava_config_abort();
        }
        printed();
    }

    if (copy_mode) {
        if (!copy_cfg(config_source(system_shader_paths), user_path, verbose))
            glava_abort();
        printed();
    }

    /* Handle `--force` argument as a request override */
    if (force) {
        const size_t bsz = 5 + strlen(force);
        char* force_req_buf = malloc(bsz);
        snprintf(force_req_buf, bsz, "mod %s", force);
        append_buf(requests, &requests_sz, force_req_buf);
        append_buf(owned, &owned_sz, force_req_buf);
    }

    /* Null terminate array arguments */
    append_buf(requests, &requests_sz, NULL);
    append_buf(binds,    &binds_sz,    (struct rd_bind) { .name = NULL });
    append_buf(defines,  &defines_sz,  ((struct glsl_define) { .name = NULL }));
    
    float* b0, * b1, * lb, * rb;
    size_t t;
    struct audio_data audio;
    struct audio_impl* impl = NULL;
    pthread_t thread;
    
    for (t = 0; t < audio_impls_idx; ++t) {
        if (!strcmp(audio_impls[t]->name, audio_impl_name)) {
            impl = audio_impls[t];
            break;
        }
    }

    if (!impl) {
        fprintf(stderr, "The specified audio backend (\"%s\") is not available.\n", audio_impl_name);
        glava_config_abort();
    }

    /* --print-window: standard output carries only window ids. The ids get their own descriptor and
       everything else written to stdout (verbose lines, setprintframes, audio errors) goes to stderr. */
    FILE* window_out = stdout;
    if (print_window && !check) {
        int fd = dup(STDOUT_FILENO);
        FILE* f = fd >= 0 ? fdopen(fd, "w") : NULL;
        if (f) {
            fflush(stdout);
            dup2(STDERR_FILENO, STDOUT_FILENO);
            window_out = f;
        } else if (fd >= 0) close(fd);
    }

    struct rd_pipe_state* pipe_state = NULL; /* --pipe values carried over a reload */
    /* --pipe commands (`#request`, `#define`): given to each renderer after the -r requests and -D values, so a
       reload keeps them. Each renderer gets its own merged arrays, freed once it is destroyed. */
    struct rd_overrides overrides = { 0 };
    /* the overrides the running renderer has (its own and the live requests since): a soft reload that fails to
       compile rolls `overrides` back to it, so no later reload meets the same error */
    struct rd_overrides applied = { 0 };
    /* setautogain's follower, kept over reloads so the gain does not jump */
    struct autogain gain;
    struct timespec gain_last = { 0 };
    autogain_reset(&gain);
    bool reload_kept = false; /* a soft reload failed and the running renderer goes on: no second ready event */
    bool ready_due   = true;  /* the running renderer's window was not reported yet (--print-window, ready event) */
    /* the idle state, kept over reloads: the new renderer goes on where the last one was, so `idle` events pair up */
    bool   idle_kept = false;
    double silent_kept = 0.0; /* seconds without sound when the last renderer's loop ended */
    char** run_requests = NULL;
    struct glsl_define* run_defines = NULL;
    bool audio_running = false;
    glava_renderer* rd;
instantiate: {}
    run_requests = merge_requests(requests, requests_sz, &overrides);
    run_defines  = merge_defines(defines, defines_sz, &overrides);
    rd = rd_new(system_shader_paths, entry, (const char**) run_requests,
                backend, binds, stdin_type, desktop, verbose, test, check, run_defines, NULL);
    rd_restore_pipe(rd, pipe_state);
    rd_set_overrides(rd, &overrides, &applied);
    copy_overrides(&applied, &overrides);
    rd->idle = idle_kept;
    pipe_state = NULL;

    if (check) {
        /* --check: the config resolved and every shader was compiled offscreen; each error is printed */
        int failures = rd_check_failures(rd), unmatched = 0;
        for (struct glsl_define* d = run_defines; strict && d && d->name; ++d) {
            if (d->hits == 0) { /* rd_new warned of each */
                ++unmatched;
                status_error("config", NULL, 0, "--define %s: the module and its settings have no #define %s",
                             d->name, d->name);
            }
        }
        int unknown = 0;
        for (const char* const* w = rd_unknown_words(rd); strict && w && *w; ++w) {
            ++unknown;
            status_error("config", NULL, 0, "%s", *w);
        }
        rd_destroy(rd);
        for (t = 0; t < owned_sz; ++t)
            free(owned[t]);
        free(owned);
        free(requests);
        free(run_requests);
        free_overrides(&overrides);
        free_overrides(&applied);
        free(binds);
        free(defines);
        free(run_defines);
        free_search_path(system_shader_paths);
        if (failures > 0)
            fprintf(stderr, "Error: %d shader%s failed to compile\n", failures, failures == 1 ? "" : "s");
        if (unmatched > 0)
            fprintf(stderr, "Error: %d --define%s matched no #define (--strict)\n", unmatched,
                    unmatched == 1 ? "" : "s");
        if (unknown > 0)
            fprintf(stderr, "Error: %d setting%s with an unknown word (--strict)\n", unknown, unknown == 1 ? "" : "s");
        if (failures > 0 || unmatched > 0 || unknown > 0)
            glava_exit(GLAVA_EXIT_CONFIG);
        if (verbose) printf("check: ok\n");
        glava_exit(EXIT_SUCCESS);
    }
renderer_ready: {}
    if (ret)
        __atomic_store_n(ret, rd, __ATOMIC_SEQ_CST);
    switch (__atomic_exchange_n(&pending, PENDING_NONE, __ATOMIC_SEQ_CST)) {
        case PENDING_TERMINATE:
            __atomic_store_n(&rd->alive, false, __ATOMIC_SEQ_CST);
            break;
        case PENDING_RELOAD:
            if (ret) __atomic_store_n(ret, NULL, __ATOMIC_SEQ_CST);
            __atomic_store_n(&reload,    true,  __ATOMIC_SEQ_CST);
            __atomic_store_n(&rd->alive, false, __ATOMIC_SEQ_CST);
            break;
    }

    if (!audio_running) {
        b0 = malloc(rd->bufsize_request * sizeof(float));
        b1 = malloc(rd->bufsize_request * sizeof(float));
        lb = malloc(rd->bufsize_request * sizeof(float));
        rb = malloc(rd->bufsize_request * sizeof(float));
        for (t = 0; t < rd->bufsize_request; ++t) {
            b0[t] = 0.0F;
            b1[t] = 0.0F;
        }

        audio = (struct audio_data) {
            .source = ({
                    char* src = NULL;
                    if (rd->audio_source_request && strcmp(rd->audio_source_request, "auto") != 0) {
                        src = strdup(rd->audio_source_request);
                    }
                    src;
                }),
            .rate         = (unsigned int) rd->rate_request,
            .format       = -1,
            .terminate    = 0,
            .failed       = 0,
            .channels     = rd->mirror_input ? 1 : 2,
            .audio_out_r  = b0,
            .audio_out_l  = b1,
            .mutex        = PTHREAD_MUTEX_INITIALIZER,
            .audio_buf_sz = rd->bufsize_request,
            .sample_sz    = rd->samplesize_request,
            .latency_ms   = (unsigned int) rd->latency_request,
            .modified     = false
        };

        impl->init(&audio);

        if (verbose) printf("Using audio source: %s\n", audio.source ? audio.source : "the default sink's monitor");

        int status = pthread_create(&thread, NULL, impl->entry, (void*) &audio);
        if (status) {
            fprintf(stderr, "Failed to start the audio thread: %s\n", strerror(status));
            glava_abort();
        }
        audio_running      = true;
        live_audio         = &audio;
        live_audio_thread  = thread;
        live_audio_bufs[0] = b0;
        live_audio_bufs[1] = b1;
        live_audio_bufs[2] = lb;
        live_audio_bufs[3] = rb;
    }
    struct bench bench;
    bench_init(&bench, bench_t_entry);
    /* Idle: after rd->idle_delay seconds without a sample above IDLE_LEVEL (about -80 dBFS) the
       visuals have settled and the renderer only redraws on window changes; sound resumes it.
       The benchmark and test mode measure rendering, so they never idle. */
    #define IDLE_LEVEL 1e-4F
    struct timespec now, last_sound;
    clock_gettime(CLOCK_MONOTONIC, &last_sound);
    /* a reload carries on the silence before it; the time it took itself does not count as silence */
    if (silent_kept > 0.0) {
        time_t secs = (time_t) silent_kept;
        last_sound.tv_sec  -= secs;
        last_sound.tv_nsec -= (long) ((silent_kept - (double) secs) * 1e9);
        if (last_sound.tv_nsec < 0) {
            last_sound.tv_nsec += 1000000000;
            --last_sound.tv_sec;
        }
    }
    bool can_idle = !bench.on; /* and setidle above 0, read each frame: a --pipe command can change it */
    #ifdef GLAVA_DEBUG
    can_idle = can_idle && !rd_get_test_mode(rd);
    #endif
    /* --print-window and --status-fd's ready event: the window id once the window is mapped (GLava's own
       stacking is done by then) */
    if (!reload_kept) ready_due = true;
    reload_kept = false;
    bool window_printed = !ready_due || !(print_window || status_enabled()) || rd_get_wcb(rd)->offscreen();
    while (__atomic_load_n(&rd->alive, __ATOMIC_SEQ_CST)) {

        if (!window_printed) {
            int wx, wy, ww, wh;
            unsigned long id = xwin_viewable_geometry(rd_get_wcb(rd), rd_get_impl_window(rd), &wx, &wy, &ww, &wh);
            if (id) {
                if (print_window) {
                    fprintf(window_out, "0x%lx\n", id);
                    fflush(window_out);
                }
                char hex[24];
                snprintf(hex, sizeof(hex), "0x%lx", id);
                status_event("ready", "siiii", "window", hex, "x", wx, "y", wy, "width", ww, "height", wh);
                window_printed = true;
                ready_due = false;
            }
        }

        rd_time(rd); /* update timer for this frame */
        
        bool modified; /* if the audio buffer has been updated by the streaming thread */

        if (audio.failed) { /* _Atomic: a sequentially consistent load (clang refuses __atomic_load_n on one) */
            fprintf(stderr, "The audio input stopped: glava ends\n");
            glava_abort();
        }

        /* lock the audio mutex and read our data */
        pthread_mutex_lock(&audio.mutex);
        modified = audio.modified;
        if (modified) {
            /* create our own copies of the audio buffers, so the streaming
               thread can continue to append to it */
            memcpy(lb, (void*) audio.audio_out_l, rd->bufsize_request * sizeof(float));
            memcpy(rb, (void*) audio.audio_out_r, rd->bufsize_request * sizeof(float));
            audio.modified = false; /* set this flag to false until the next time we read */
        }
        pthread_mutex_unlock(&audio.mutex);
        rd->rate_used = audio.rate_used; /* the backend may capture at another rate (pulse_input.c) */

        /* setchannel: show one captured channel (or their average) on both sides */
        if (modified && rd->channel_request != CHANNEL_BOTH) {
            size_t sz = rd->bufsize_request * sizeof(float);
            switch (rd->channel_request) {
                case CHANNEL_LEFT:  memcpy(rb, lb, sz); break;
                case CHANNEL_RIGHT: memcpy(lb, rb, sz); break;
                case CHANNEL_MONO:
                    for (t = 0; t < rd->bufsize_request; ++t)
                        lb[t] = rb[t] = (lb[t] + rb[t]) * 0.5F;
                    break;
            }
        }

        if (can_idle && rd->idle_delay <= 0.0F && rd->idle) {
            rd->idle = false; /* setidle 0 (from the pipe) while idle */
            if (verbose) { printf("Idle: off, rendering\n"); fflush(stdout); }
            status_event("idle", "s", "state", "off");
        }
        if (can_idle && rd->idle_delay > 0.0F) {
            clock_gettime(CLOCK_MONOTONIC, &now);
            if (modified) {
                float peak = 0.0F;
                for (t = 0; t < rd->bufsize_request; ++t) {
                    float l = fabsf(lb[t]), r = fabsf(rb[t]);
                    if (l > peak) peak = l;
                    if (r > peak) peak = r;
                }
                if (peak > IDLE_LEVEL)
                    last_sound = now;
            }
            double silent = (double) (now.tv_sec - last_sound.tv_sec)
                + (double) (now.tv_nsec - last_sound.tv_nsec) / 1e9;
            bool idle = silent >= rd->idle_delay;
            if (idle != rd->idle) {
                rd->idle = idle;
                status_event("idle", "s", "state", idle ? "on" : "off");
                if (verbose) {
                    if (idle) printf("Idle: input silent for %.1fs, rendering paused\n", (double) rd->idle_delay);
                    else      printf("Idle: input resumed, rendering\n");
                    fflush(stdout);
                }
            }
        }

        /* setautogain, after idle detection (which looks at the level captured) */
        if (rd->autogain <= 0.0F) {
            autogain_reset(&gain);
            gain_last.tv_sec = 0;
            rd->autogain_applied = 1.0F;
        } else if (modified) {
            struct timespec gn;
            clock_gettime(CLOCK_MONOTONIC, &gn);
            double dt = gain_last.tv_sec ? (double) (gn.tv_sec - gain_last.tv_sec)
                + (double) (gn.tv_nsec - gain_last.tv_nsec) / 1e9 : 0.0;
            gain_last = gn;
            rd->autogain_applied = autogain_apply(&gain, lb, rb, rd->bufsize_request, (float) fmin(dt, 1.0),
                                                  rd->autogain, rd->autogain_attack, rd->autogain_release);
        }

        bool ret = rd_update(rd, lb, rb, rd->bufsize_request, modified);
        
        if (!ret) {
            /* Sleep for 50ms and then attempt to render again */
            struct timespec tv = {
                .tv_sec = 0, .tv_nsec = 50 * 1000000
            };
            nanosleep(&tv, NULL);
        }
        if (bench_frame(&bench, ret, modified)) {
            bench_report(&bench, stderr);
            __atomic_store_n(&rd->alive, false, __ATOMIC_SEQ_CST);
        }
        #ifdef GLAVA_DEBUG
        if (ret && rd_get_test_mode(rd))
            break;
        #endif
    }

    #ifdef GLAVA_DEBUG
    if (rd_get_test_mode(rd)) {
        if (rd_test_evaluate(rd)) {
            fprintf(stderr, "Test results did not match expected output\n");
            fflush(stderr);
            glava_abort();
        }
    }
    #endif

    idle_kept   = rd->idle;
    silent_kept = 0.0;
    if (can_idle && rd->idle_delay > 0.0F) {
        clock_gettime(CLOCK_MONOTONIC, &now);
        silent_kept = (double) (now.tv_sec - last_sound.tv_sec) + (double) (now.tv_nsec - last_sound.tv_nsec) / 1e9;
    }

    if (bench.on && !bench.done)
        bench_report(&bench, stderr); /* interrupted: report what was measured */
    bench_free(&bench);

    /* From here the renderer is reloaded or destroyed: a signal (or a library caller) that comes now goes to
       `pending`, which renderer_ready applies to the next renderer, rather than to this one, whose `alive` no
       longer matters and which may already be freed */
    if (ret)
        __atomic_store_n(ret, NULL, __ATOMIC_SEQ_CST);
    /* both flags are cleared: || would leave the second set when the first was */
    bool reload_signal  = __atomic_exchange_n(&reload, false, __ATOMIC_SEQ_CST);
    bool reload_request = __atomic_exchange_n(&rd->reload_request, false, __ATOMIC_SEQ_CST);
    bool reloading      = reload_signal || reload_request;
    char reload_id[sizeof(rd->reload_id)];
    memcpy(reload_id, rd->reload_id, sizeof(reload_id));
    rd->reload_id[0] = '\0';
    if (glava_terminate_pending())
        reloading = false; /* a terminate wins over a reload asked for before it */
    if (reloading) {
        /* A soft reload first: the new renderer takes the window and GL context when it would make the same
           window, and the audio keeps running when its settings did not change */
        char** next_requests = merge_requests(requests, requests_sz, &overrides);
        struct glsl_define* next_defines = merge_defines(defines, defines_sz, &overrides);
        glava_renderer* next = rd_new(system_shader_paths, entry, (const char**) next_requests,
                                      backend, binds, stdin_type, desktop, verbose, test, check, next_defines, rd);
        if (next) {
            if (!same_audio(rd, next)) {
                if (verbose) printf("The audio settings changed: restarting the audio input\n");
                stop_audio(&audio, thread, b0, b1, lb, rb);
                audio_running = false;
            }
            rd_restore_pipe(next, rd_save_pipe(rd));
            rd_set_overrides(next, &overrides, &applied);
            copy_overrides(&applied, &overrides);
            rd_destroy(rd); /* its GL objects; the window and context are next's */
            free(run_requests);
            free(run_defines);
            run_requests = next_requests;
            run_defines  = next_defines;
            rd = next;
            rd->idle = idle_kept;
            reload_event("reload", reload_id);
            goto renderer_ready;
        }
        free(next_requests);
        free(next_defines);
        if (rd_reload_failed(rd)) {
            /* the commands since the last reload are dropped, the live requests applied since kept */
            copy_overrides(&overrides, &applied);
            reload_event("reload_failed", reload_id);
            __atomic_store_n(&rd->alive, true, __ATOMIC_SEQ_CST);
            reload_kept = true;
            goto renderer_ready;
        }
    }

    stop_audio(&audio, thread, b0, b1, lb, rb);
    audio_running = false;
    /* Destroying the renderer closes GLava's last X connection, and a server that resets when its last
       client leaves (Xvfb, a bare Xorg) would be resetting when the new renderer connects */
    if (reloading) {
        xwin_hold_display();
        pipe_state = rd_save_pipe(rd);
    }
    rd_destroy(rd);
    free(run_requests);
    free(run_defines);
    run_requests = NULL;
    run_defines  = NULL;
    if (reloading) {
        reload_event("reload", reload_id);
        goto instantiate;
    }

    for (t = 0; t < owned_sz; ++t)
        free(owned[t]);
    free(owned);
    free(requests);
    free_overrides(&overrides);
    free_overrides(&applied);
    free(binds);
    free(defines);
    free_search_path(system_shader_paths);
    if (window_out != stdout)
        fclose(window_out);
    /* a request that came after the last renderer was gone is for this run, which is over: a library caller
       (the OBS plugin) that starts GLava again must not have it end at its first frame */
    __atomic_store_n(&pending, PENDING_NONE, __ATOMIC_SEQ_CST);
}

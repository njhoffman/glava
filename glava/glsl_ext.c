
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <stdbool.h>
#include <stdarg.h>
#include <errno.h>
#include <limits.h>
#include <string.h>
#include <ctype.h>
#include <dirent.h>
#include <sys/types.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <unistd.h>

#include "glava.h"
#include "render.h"
#include "glsl_ext.h"
#include "status.h"
#include "watch.h"

#define LINE_START 0
#define GLSL 1
#define MACRO 2
#define REQUEST 3
#define INCLUDE 4
#define COLOR 5
#define DEFINE 6
#define BIND 7
#define EXPAND 8

struct sbuf {
    char* buf;
    size_t at; /* index of final null character */
    size_t bsize; /* actual buffer size */
};

#define append(sbuf, str) n_append(sbuf, strlen(str), str)

static inline void expand_for(struct sbuf* sbuf, size_t len) {
    bool resize = false;
    while (len + 1 > sbuf->bsize - sbuf->at) {
        sbuf->bsize *= 2;
        resize = true;
    }
    if (resize)
        sbuf->buf = realloc(sbuf->buf, sbuf->bsize);
}

/* append 'n' bytes from 'str' to the resizable buffer */
static void n_append(struct sbuf* sbuf, size_t len, const char* str) {
    expand_for(sbuf, len);
    memcpy(sbuf->buf + sbuf->at, str, len);
    sbuf->at += len;
    sbuf->buf[sbuf->at] = '\0';
}

#define s_append(sbuf, fmt, ...) se_append(sbuf, 64, fmt, __VA_ARGS__) 

/* append the formatted string to the resizable buffer, where elen is extra space for formatted chars */
static void se_append(struct sbuf* sbuf, size_t elen, const char* fmt, ...) {
    size_t space = strlen(fmt) + elen;
    expand_for(sbuf, space);
    va_list args;
    va_start(args, fmt);
    int written;
    if ((written = vsnprintf(sbuf->buf + sbuf->at, space, fmt, args)) < 0)
        glava_abort();
    sbuf->at += written;
    va_end(args);
}

#define parse_error(line, f, fmt, ...)                                  \
    do {                                                                \
        fprintf(stderr, "[%s:%d] " fmt "\n", f, (int) line, __VA_ARGS__); \
        status_error("config", ext->path ? ext->path : f, (int) line, fmt, __VA_ARGS__); \
        glava_config_abort();                                           \
    } while (0)

#define parse_error_s(line, f, s)                           \
    do {                                                    \
        fprintf(stderr, "[%s:%d] " s "\n", f, (int) line);  \
        status_error("config", ext->path ? ext->path : f, (int) line, "%s", s); \
        glava_config_abort();                               \
    } while (0)

struct schar {
    char* buf;
    size_t sz;
};

const char* ext_map_file(int fd, size_t* len) {
    struct stat st;
    *len = 0;
    if (fstat(fd, &st))
        return NULL;
    if (!S_ISREG(st.st_mode)) {
        errno = S_ISDIR(st.st_mode) ? EISDIR : EINVAL;
        return NULL;
    }
    if (st.st_size == 0)
        return "";
    /* a copy, not a mapping: an editor that truncates the file while a reload reads it would end glava (SIGBUS) */
    char* map = malloc((size_t) st.st_size);
    size_t at = 0;
    while (map && at < (size_t) st.st_size) {
        ssize_t n = pread(fd, map + at, (size_t) st.st_size - at, (off_t) at);
        if (n < 0 && errno == EINTR) continue;
        if (n < 0) {
            int err = errno;
            free(map);
            errno = err;
            return NULL;
        }
        if (n == 0) break;
        at += (size_t) n;
    }
    if (map && at == 0) {
        free(map);
        return "";
    }
    *len = map ? at : 0;
    return map;
}

void ext_unmap_file(const char* map, size_t len) {
    if (len)
        free((void*) map);
}

/* An integer request argument: decimal (`010` is 10, as the pipe reads it), or hex with `0x` */
long parse_long(const char* s, char** end) {
    const char* d = s + (*s == '-' || *s == '+');
    bool hex = d[0] == '0' && (d[1] == 'x' || d[1] == 'X');
    return strtol(s, end, hex ? 16 : 10);
}

bool ext_parse_bool(const char* str, bool* out) {
    static const char* const words[2][5] = {
        { "false", "FALSE", "False", "f", "0" },
        { "true",  "TRUE",  "True",  "t", "1" }
    };
    for (int v = 0; v < 2; ++v) {
        for (size_t t = 0; t < sizeof(words[v]) / sizeof(*words[v]); ++t) {
            if (!strcmp(str, words[v][t])) {
                *out = v;
                return true;
            }
        }
    }
    return false;
}

bool ext_parse_color(const char* str, size_t elem_sz, float** results) {
    size_t t, len = strlen(str), i = 0, s = 0;
    uint8_t elem_bytes[elem_sz];
    /* Ignore '0x' prefix, if present */
    if (len >= 2 && str[0] == '0' && (str[1] == 'x' || str[1] == 'X')) {
        len -= 2;
        str += 2;
    }
    /* RGB, RRGGBB or RRGGBBAA, as the pipe takes: `#fff` was red, a lone `#` black */
    char wide[7];
    if (elem_sz == 2 && len == 3) {
        for (t = 0; t < 3; ++t)
            wide[2 * t] = wide[2 * t + 1] = str[t];
        wide[6] = '\0';
        str = wide;
        len = 6;
    }
    if (elem_sz == 2 && len != 6 && len != 8)
        return false;
    for (t = 0; t < len && t < 8; ++t) {
        char c = str[t];
        uint8_t b;
        /* obtain value from character */
        switch (c) {
            case 'a' ... 'f': b = (c - 'a') + 10; break;
            case 'A' ... 'F': b = (c - 'A') + 10; break;
            case '0' ... '9': b =  c - '0';       break;
            default: return false;
        }
        elem_bytes[s] = b;
        if (s >= elem_sz - 1) { /* advance to next element */
            uint32_t e = 0; /* component storage */
                            /* mask storage with input data */
            for (size_t v = 0; v < elem_sz; ++v) {
                e |= (uint32_t) elem_bytes[v] << (((elem_sz - 1) - v) * 4);
            }
            /* convert to [0, 1] as floating point value */
            *results[i] = (float) e / (float) ((1 << (elem_sz * 4)) - 1);
            s = 0;
            ++i;
        } else { /* advance character */
            ++s;
        }
    }
    return true;
}

static void free_after(struct glsl_ext* ext, void* ptr) {
    ++ext->destruct_sz;
    ext->destruct = realloc(ext->destruct, sizeof(void*) * ext->destruct_sz);
    ext->destruct[ext->destruct_sz - 1] = ptr;
}

static void inherit(struct glsl_ext* parent, struct glsl_ext* child) {
    free_after(parent, child->processed);
    parent->destruct = realloc(parent->destruct, sizeof(void*) * (parent->destruct_sz + child->destruct_sz));
    memcpy(parent->destruct + parent->destruct_sz, child->destruct, sizeof(void*) * child->destruct_sz);
    parent->destruct_sz += child->destruct_sz;
    free(child->destruct);
}

/* handle raw arguments for #include and #request directives */
static struct schar directive(struct glsl_ext* ext, char** args,
                              size_t args_sz, int state,
                              size_t line, const char* f) {
    switch (state) {
        case DEFINE: {
            /* Workaround for re-defining macros in GLSL. By default this is generally an error in most
               compilers/drivers, but we would prefer to override (non-function) definitions instead.
            
               Due to how this directive is parsed, the macro itself is still emitted afterwards. */
            if (args_sz == 0) {
                parse_error_s(line, f, "No arguments provided to #define directive!");
            }
            size_t bsz       = (strlen(args[0]) * 3) + 64;
            struct schar ret = { .buf = malloc(bsz) };
            int r            = snprintf(ret.buf, bsz, "#ifdef %1$s\n#undef %1$s\n#endif\n", args[0]);
            if (r < 0)
                glava_abort();
            ret.sz = r;
            free_after(ext, ret.buf);
            return ret;
        }
        case INCLUDE: {
            if (args_sz == 0) {
                parse_error_s(line, f, "No arguments provided to #include directive!");
            }
            char* target = args[0];

            /* The directory to look in, for this include only: the `:` and `@` specifiers do not change
               where the rest of this file's includes are looked up */
            const char* cd = ext->cd;

            /* Handle `:` config specifier */
            size_t tsz = strlen(target);
            bool config_spec = false;
            if (tsz && target[0] == ':' && ext->cfd) {
                target = &target[1];
                cd = ext->cfd;
                config_spec = true;
            }
            /* Handle `@` default specifier */
            if (tsz && target[0] == '@') {
                if (!ext->dd) {
                    parse_error_s(line, f, "encountered '@' path specifier while no default "
                                "directory is available in the current context");
                }
                target = &target[1];
                cd = ext->dd;
            }
        
            /* a file that includes itself, directly or through others, would recurse until the stack ran out */
            if (ext->depth >= GLSL_EXT_MAX_INCLUDE_DEPTH)
                parse_error(line, f, "#include directive '%s' nested over %d deep: "
                            "a file includes itself, directly or through another\n",
                            target, GLSL_EXT_MAX_INCLUDE_DEPTH);
        
            size_t dd_len = ext->dd ? strlen(ext->dd) : 0;
            size_t cd_len = strlen(cd);
            char path[(cd_len > dd_len ? cd_len : dd_len) + tsz + 2];
            snprintf(path, sizeof(path) / sizeof(char), "%s/%s", cd, target);
        
            watch_note(path);
            int fd = open(path, O_RDONLY);
            /* A configuration directory without the file (an rc.glsl in XDG_CONFIG_DIRS, a user
               directory not made by --copy-config) falls back to the defaults directory */
            if (fd == -1 && errno == ENOENT && config_spec && ext->dd && strcmp(cd, ext->dd)) {
                cd = ext->dd;
                snprintf(path, sizeof(path) / sizeof(char), "%s/%s", cd, target);
                watch_note(path);
                fd = open(path, O_RDONLY);
            }
            if (fd == -1)
                parse_error(line, f, "failed to load GLSL shader source "
                            "specified by #include directive '%s': %s\n",
                            path, strerror(errno));
        
            size_t map_len;
            const char* map = ext_map_file(fd, &map_len);
            if (!map) {
                int err = errno;
                close(fd);
                parse_error(line, f, "failed to load GLSL shader source "
                            "specified by #include directive '%s': %s\n",
                            path, strerror(err));
            }

            struct glsl_ext next = {
                .source      = map,
                .source_len  = map_len,
                .cd          = cd,
                .cfd         = ext->cfd,
                .dd          = ext->dd,
                .path        = path,
                .handlers    = ext->handlers,
                .binds       = ext->binds,
                .ss_lookup   = ext->ss_lookup,
                .ss_len      = ext->ss_len,
                .efuncs      = ext->efuncs,
                .defines     = ext->defines,
                .pinned      = ext->pinned,
                .depth       = ext->depth + 1
            };

            /* recursively process. A configuration error in it (a soft reload, glava_config_recover): the parent
               takes the lookup table back, which the child may have moved, before the jump goes on */
            jmp_buf inc_recover;
            jmp_buf* inc_outer = glava_config_recover_get();
            if (inc_outer) {
                if (setjmp(inc_recover)) {
                    ext->ss_lookup = next.ss_lookup;
                    ext_unmap_file(map, map_len);
                    close(fd);
                    glava_config_rethrow(inc_outer);
                }
                glava_config_recover(&inc_recover);
            }
            ext_process(&next, target);
            if (inc_outer)
                glava_config_recover(inc_outer);
            inherit(ext, &next);
            ext_unmap_file(map, map_len);
            close(fd);

            ext->ss_lookup = next.ss_lookup;
            
            struct schar ret = {
                .buf = next.processed,
                .sz  = next.p_len
            };
        
            return ret;
        }
        case REQUEST: {
            if (args_sz > 0) {
                char* request = args[0];

                /* a setting given with -r wins over the shader files read after it */
                bool pinned = false;
                if (ext->pinned)
                    for (size_t p = 0; ext->pinned[p] != NULL && !pinned; ++p)
                        pinned = !strcmp(ext->pinned[p], request);

                struct request_handler* handler;
                bool found = pinned;
                size_t t;
                for (t = 0; !pinned && (handler = &ext->handlers[t])->name != NULL; ++t) {
                    if(!strcmp(handler->name, request)) {
                        found = true;
                        /* calloc: an argument not parsed yet is NULL, for the recovery below */
                        void** processed_args = calloc(strlen(handler->fmt) + 1, sizeof(void*));
                        /* a configuration error in the arguments or the handler during a soft reload: free
                           the arguments parsed (the `s` ones are the line's own), then pass the jump on */
                        jmp_buf req_recover;
                        jmp_buf* req_outer = glava_config_recover_get();
                        if (req_outer) {
                            if (setjmp(req_recover)) {
                                status_set_request(NULL, 0);
                                for (size_t a = 0; handler->fmt[a] != '\0'; ++a)
                                    if (handler->fmt[a] != 's')
                                        free(processed_args[a]);
                                free(processed_args);
                                glava_config_rethrow(req_outer);
                            }
                            glava_config_recover(&req_recover);
                        }
                    
                        char c;
                        size_t i;
                        for (i = 0; (c = handler->fmt[i]) != '\0'; ++i) {
                            if (args_sz <= 1 + i)
                                parse_error(line, f,
                                            "failed to execute request '%s': expected format '%s'\n",
                                            request, handler->fmt);
                            char* raw = args[1 + i];
                            switch (c) {
                                case 'i': {
                                    /* the whole argument: `12abc` is not 12 */
                                    char* end;
                                    errno = 0;
                                    long lv = parse_long(raw, &end);
                                    if (end == raw || *end != '\0' || errno == ERANGE || lv < INT_MIN || lv > INT_MAX)
                                        parse_error(line, f, "request '%s' expects an integer, got '%s'\n",
                                                    request, raw);
                                    int v = (int) lv;
                                    processed_args[i] = malloc(sizeof(int));
                                    *(int*) processed_args[i] = v;
                                    break;
                                }
                                case 'f': {
                                    char* end;
                                    float fv = strtof(raw, &end);
                                    if (end == raw || *end != '\0')
                                        parse_error(line, f, "request '%s' expects a number, got '%s'\n",
                                                    request, raw);
                                    processed_args[i] = malloc(sizeof(float));
                                    *(float*) processed_args[i] = fv;
                                    break;
                                }
                                case 's': { *(char**) &processed_args[i] = raw; break; }
                                case 'b': {
                                    bool v;
                                    if (!ext_parse_bool(raw, &v))
                                        parse_error_s(line, f, "tried to parse invalid "
                                                      "raw string into a boolean");
                                    processed_args[i] = malloc(sizeof(bool));
                                    *(bool*) processed_args[i] = v;
                                    break;
                                }
                            }
                        }

                        /* a request's own errors name its line */
                        status_set_request(ext->path ? ext->path : f, (int) line);
                        handler->handler(request, processed_args);
                        status_set_request(NULL, 0);
                    
                        if (req_outer)
                            glava_config_recover(req_outer);
                        for (i = 0; (c = handler->fmt[i]) != '\0'; ++i)
                            if (c != 's')
                                free(processed_args[i]);
                        free(processed_args);
                    }
                }
                if (!found)
                    parse_error(line, f, "unknown request type '%s'", request);
            }
            goto return_empty;
        }
        case EXPAND: {
            if (args_sz >= 2) {
                char*  fmacro    = args[0];
                size_t fmacro_sz = strlen(fmacro);
                char*  arg       = args[1];
                size_t expand_n  = 0;
                bool match       = false;
                if (ext->efuncs) {
                    for (size_t t = 0; ext->efuncs[t].name != NULL; ++t) {
                        if (!strcmp(arg, ext->efuncs[t].name)) {
                            expand_n = ext->efuncs[t].call();
                            match = true;
                            break;
                        }
                    }
                }
                
                if (!match)
                    parse_error(line, f, "#expand directive specified invalid input \"%s\"", arg);

                /* (macro + 2 {parens} + 1 {semicolon} + 1 {newline} + the largest index's digits) * expand + 1 */
                int digits = snprintf(NULL, 0, "%zu", expand_n);
                size_t bsz = ((4 + fmacro_sz + (size_t) digits) * expand_n) + 1;
                struct schar ret = { .buf = malloc(bsz) };
                size_t r = 0;
                for (size_t t = 0; t < expand_n; ++t) {
                    int sr = snprintf(ret.buf + r, bsz - r, "%s(%zu);\n", args[0], t);
                    if (sr < 0 || (size_t) sr >= bsz - r)
                        parse_error(line, f, "internal formatting error (snprintf returned %d)", sr);
                    r += (size_t) sr;
                }
                ret.sz = r;
                free_after(ext, ret.buf);
                return ret;
            } else
                parse_error(line, f, "#expand directive missing arguments, "
                            "requires 2 identifiers (got %d)\n", (int) args_sz);
            goto return_empty;
        }
        return_empty:
        default: return (struct schar) { .buf = NULL, .sz  = 0 };
    }
}

/* state machine parser */
/* --define: a copy of SRC with each object-like `#define NAME ...` of an override rewritten to
   `#define NAME VALUE` (counted in its hits), or NULL when nothing matched. The value is parsed
   like the rest of the source (colors, @binds). Line numbers are kept: lines a replaced definition
   continued onto (trailing backslash) become empty lines. */
static char* apply_defines(const char* src, size_t len, struct glsl_define* defines, size_t* out_len) {
    struct sbuf out = { .buf = malloc(256), .at = 0, .bsize = 256 };
    bool changed = false;
    size_t i = 0;
    while (i < len) {
        size_t start = i, p = i, end = i;
        while (end < len && src[end] != '\n') ++end;  /* the line is [start, end) */
        while (p < end && (src[p] == ' ' || src[p] == '\t')) ++p;
        struct glsl_define* hit = NULL;
        size_t name_end = p;
        if (p < end && src[p] == '#') {
            ++p;
            while (p < end && (src[p] == ' ' || src[p] == '\t')) ++p;
            if (end - p > 6 && !strncmp(&src[p], "define", 6) && (src[p + 6] == ' ' || src[p + 6] == '\t')) {
                p += 6;
                while (p < end && (src[p] == ' ' || src[p] == '\t')) ++p;
                name_end = p;
                while (name_end < end && (isalnum((unsigned char) src[name_end]) || src[name_end] == '_'))
                    ++name_end;
                /* object-like only: `NAME(` defines a function macro */
                if (name_end > p && (name_end == end || src[name_end] != '(')) {
                    for (struct glsl_define* d = defines; d->name; ++d) {
                        if (strlen(d->name) == name_end - p && !strncmp(d->name, &src[p], name_end - p)) {
                            hit = d;
                            break;
                        }
                    }
                }
            }
        }
        if (!hit) {
            n_append(&out, (end < len ? end + 1 : end) - start, &src[start]);
            i = end + 1;
            continue;
        }
        ++hit->hits;
        changed = true;
        n_append(&out, name_end - start, &src[start]);
        append(&out, " ");
        append(&out, hit->value);
        /* drop the old value, keeping a newline for each line it went on over: after a trailing backslash, or in a
           block comment */
        bool block = false, to_eol = false;
        for (end = name_end; end < len; ++end) {
            if (src[end] == '\n') {
                if (!block && src[end - 1] != '\\') break;
                append(&out, "\n");
            } else if (block) {
                if (src[end] == '*' && end + 1 < len && src[end + 1] == '/') { block = false; ++end; }
            } else if (!to_eol && src[end] == '/' && end + 1 < len) {
                if      (src[end + 1] == '*') { block = true; ++end; }
                else if (src[end + 1] == '/') to_eol = true;
            }
        }
        if (end < len) append(&out, "\n");
        i = end + 1;
    }
    if (!changed) {
        free(out.buf);
        return NULL;
    }
    *out_len = out.at;
    return out.buf;
}

/* A copy of SRC without a UTF-8 byte order mark and with Unix line endings, as editors on Windows save neither; NULL
   when it has them already */
static char* normalize(const char* src, size_t len, size_t* out_len) {
    size_t from = len >= 3 && !memcmp(src, "\xEF\xBB\xBF", 3) ? 3 : 0, n = 0;
    bool crlf = false;
    for (size_t t = from; t + 1 < len && !crlf; ++t)
        crlf = src[t] == '\r' && src[t + 1] == '\n';
    if (!from && !crlf)
        return NULL;
    char* out = malloc(len + 1);
    for (size_t t = from; t < len; ++t)
        if (src[t] != '\r' || t + 1 >= len || src[t + 1] != '\n')
            out[n++] = src[t];
    out[n] = '\0';
    *out_len = n;
    return out;
}

/* Whether the `#` at src[0] starts a color (6 or 8 hex digits and no more) rather than a directive; none of GLSL's
   or GLava's directives has such a name */
static bool color_at(const char* src, size_t len) {
    size_t n = 1;
    while (n < len && isxdigit((unsigned char) src[n])) ++n;
    return (n == 7 || n == 9) && (n == len || !(isalnum((unsigned char) src[n]) || src[n] == '_'));
}

const char* ss_path(const char* entry) { return entry + strlen(entry) + 1; }

void ext_process(struct glsl_ext* ext, const char* f) {
    
    ext->destruct    = malloc(1);
    ext->destruct_sz = 0;

    if (!ext->ss_lookup) {
        ext->ss_lookup = malloc(sizeof(ext->ss_lookup[0]));
        ext->ss_len_s  = 0;
        ext->ss_len    = &ext->ss_len_s;
        ext->ss_own    = true;
    } else ext->ss_own = false;

    ext->ss_lookup = realloc(ext->ss_lookup, sizeof(ext->ss_lookup[0]) * ++(*ext->ss_len));
    int ss_cur = *ext->ss_len - 1;
    /* the name, then the file: one allocation, so the entry still reads as the name */
    const char* fpath = ext->path ? ext->path : f;
    size_t f_len = strlen(f), p_len = strlen(fpath);
    char* entry = malloc(f_len + p_len + 2);
    memcpy(entry, f, f_len + 1);
    memcpy(entry + f_len + 1, fpath, p_len + 1);
    ext->ss_lookup[ss_cur] = entry;
    
    struct sbuf sbuf = {
        .buf   = malloc(256),
        .at    = 0,
        .bsize = 256
    };

    {
        size_t normal_len;
        char* normal = normalize(ext->source, ext->source_len, &normal_len);
        if (normal) {
            free_after(ext, normal);
            ext->source     = normal;
            ext->source_len = normal_len;
        }
    }

    if (ext->defines) {
        size_t rewritten_len;
        char* rewritten = apply_defines(ext->source, ext->source_len, ext->defines, &rewritten_len);
        if (rewritten) {
            free_after(ext, rewritten);
            ext->source     = rewritten;
            ext->source_len = rewritten_len;
        }
    }

    size_t source_len = ext->source_len;
    size_t t;
    char at;
    int state = LINE_START;
    size_t macro_start_idx = 0, arg_start_idx = 0, cbuf_idx, bbuf_idx, b_restart;
    size_t line = 1, macro_line = 1; /* macro_line: where the directive being read starts */
    bool quoted = false, arg_start = false, b_sep = false, b_spc = false, b_pre = true;
    int b_br = 0;
    char cbuf[9];
    char bbuf[4096]; /* a --pipe line can define a binding this long */
    /* Piped bindings with a default compile to `(_SET_name ? _IN_name : (default))`: the default is parsed again
       as GLSL, and these are the source positions where the open defaults end (the character that ended each
       binding), innermost last, where `))` closes them */
    size_t b_close[8];
    size_t b_close_n = 0;
    /* volatile: read by the recovery below after a longjmp */
    char** volatile args = malloc(sizeof(char*));
    volatile size_t args_sz = 0;

    /* A configuration error during a soft reload jumps out through here (glava_config_recover): free this
       call's buffers and what `ext` holds, then pass the jump on */
    jmp_buf recover;
    jmp_buf* outer = glava_config_recover_get();
    if (outer) {
        if (setjmp(recover)) {
            for (size_t a = 0; a < args_sz; ++a)
                free(args[a]);
            free(args);
            free(sbuf.buf);
            ext_free(ext);
            glava_config_rethrow(outer);
        }
        glava_config_recover(&recover);
    }

    bool prev_slash = false, comment = false, comment_line = false, prev_asterix = false,
        prev_escape = false, string = false, skip_color_start = false;
    
    se_append(&sbuf, 32, "#line 1 %d\n", ss_cur);
    
    for (t = 0; t <= source_len; ++t) {
        at = source_len == t ? '\0' : ext->source[t];
        if (at == '\n')
            ++line;
        /* a piped binding's default ends before this character; a hex color still open at it closes it after its
           vec4 (COLOR), and a binding still being read gives this character back to be read again (BIND) */
        /* (nested defaults, `@a:@b:1)`, can end at the same character) */
        while (b_close_n && t == b_close[b_close_n - 1] && state != COLOR && state != BIND) {
            n_append(&sbuf, 2, "))");
            --b_close_n;
        }
        switch (state) {
            case LINE_START: { /* processing start of line */
                switch (at) {
                    case '#': {
                        if (comment) {
                            /* a directive in a block comment is commented out: GLSL copies it as text */
                            state = GLSL;
                            break;
                        }
                        if (color_at(&ext->source[t], source_len - t)) { /* an argument on a line of its own */
                            prev_slash = prev_asterix = prev_escape = false;
                            state = COLOR;
                            cbuf_idx = 0;
                            continue;
                        }
                        macro_start_idx = t;
                        macro_line = line;
                        state = MACRO;
                        continue;
                    }
                    case '\n':
                        if (comment && comment_line) {
                            comment = false;
                            comment_line = false;
                        }
                    case '\t':
                    case ' ':
                        goto copy;
                    default: state = GLSL;
                        /* let execution continue into next state */
                }
            }
            case GLSL: { /* copying GLSL source or unrelated preprocessor syntax */
                switch (at) {
                    case '"':
                        if (!comment && !prev_escape)
                            string = !string;
                        goto normal_char;
                    case '\\':
                        if (!comment) {
                            prev_escape  = !prev_escape;
                            prev_asterix = false;
                            prev_slash   = false;
                            goto copy;
                        } else goto normal_char;
                    case '/':
                        if (!comment) {
                            if (prev_slash) {
                                comment = true;
                                comment_line = true;
                                prev_slash = false;
                            } else prev_slash = true;
                        } else if (!comment_line) {
                            if (prev_asterix) {
                                comment = false;
                                prev_asterix = false;
                            }
                        }
                        prev_escape = false;
                        goto copy;
                    case '*':
                        if (!comment) {
                            if (prev_slash) {
                                comment = true;
                                prev_slash = false;
                            }
                        } else prev_asterix = true;
                        prev_escape = false;
                        goto copy;
                    case '#': {
                        /* handle hex color syntax */
                        if (!comment && !string && !skip_color_start) {
                            if (t + 1 < source_len && ext->source[t + 1] == '#') { /* not past the end */
                                skip_color_start = true;
                                goto normal_char;
                            }
                            prev_slash = prev_asterix = prev_escape = false; /* `/#fff/` has no comment */
                            state = COLOR;
                            cbuf_idx = 0;
                            continue;
                        } else {
                            skip_color_start = false;
                            goto normal_char;
                        }
                    }
                    case '@': {
                        /* handle bind syntax */
                        if (!comment && !string && ext->binds != NULL) {
                            state = BIND;
                            b_sep = false;
                            b_spc = false;
                            b_pre = true;
                            b_br  = 0;
                            b_restart = 0;
                            bbuf_idx  = 0;
                            continue;
                        } else goto normal_char;
                    }
                    case '\n':
                        if (comment && comment_line) {
                            comment = false;
                            comment_line = false;
                        }
                        state = LINE_START;
                    normal_char:
                    default:
                        prev_asterix = false;
                        prev_slash   = false;
                        prev_escape  = false;
                        goto copy;
                }
            }
            case COLOR: { /* parse hex color syntax (#ffffffff -> vec4(1.0, 1.0, 1.0, 1.0)) */
                switch (at) {
                    case 'a' ... 'z':
                    case 'A' ... 'Z':
                    case '0' ... '9': {
                        cbuf[cbuf_idx] = at;
                        ++cbuf_idx;
                        if (cbuf_idx >= 8)
                            goto emit_color;
                        else continue;
                    }
                    emit_color:
                    default:
                        cbuf[cbuf_idx] = '\0'; /* null terminate */
                        float r = 0.0F, g = 0.0F, b = 0.0F, a = 1.0F;
                        if (ext_parse_color(cbuf, 2, (float*[]) { &r, &g, &b, &a })) {
                            se_append(&sbuf, 64, " vec4(%.6f, %.6f, %.6f, %.6f) ", r, g, b, a);
                        } else {
                            parse_error(line, f, "Invalid color format '#%s' while "
                                        "parsing GLSL color syntax extension", cbuf);
                        }
                        while (b_close_n && t == b_close[b_close_n - 1]) { /* the default ended with the color */
                            n_append(&sbuf, 2, "))");
                            --b_close_n;
                        }
                        state = GLSL;
                        if (cbuf_idx < 8) {
                            /* the character that ended the color is not part of it: read it again as GLSL, where it
                               can start a comment (`#ff0000// see issue #12`) */
                            if (at == '\n') --line;
                            --t;
                        }
                        continue;
                }
            }
            case BIND: { /* parse bind syntax (@name:default -> __IN_name | default)*/
                switch (at) {
                    default:
                        if (b_br > 0) goto handle_bind; /* store characters in braces */
                        else          goto emit_bind;   /* emit on unexpected char outside braces */
                    case '(':
                        if (b_sep && !b_spc) {
                            ++b_br; goto handle_bind; /* inc. brace level */
                        } else      goto emit_bind;   /* emit if wrong context: `@sym(`, `@(` (no ':') */
                    case '.':
                        /* part of a default (`@w:4.5`); without one it starts a swizzle or a member (`@fg.rgb`),
                           and after a closed brace it ends the binding (`@c:vec4(1).rgb`, see handle_bind) */
                        if (b_sep) goto handle_bind;
                        else       goto emit_bind;
                    case ')':
                        /* start emitting on unexpected ')': `@sym:v)`, `@s)` */
                        if (b_br <= 0 || !b_sep) goto emit_bind;
                        else {
                            --b_br;
                            if (b_br <= 0) b_spc = true;
                            goto handle_bind; /* dec. brace level */
                        }
                    case ' ': if (b_br <= 0) b_spc = true;   /* flag a non-braced space */
                    case '#': case '+': case '-':
                    case '!': case '~': case '&':
                        if (b_sep && (b_br > 0 || b_pre))
                            goto handle_bind; /* handle precede syntax only for defaults */
                        else goto emit_bind;  /* if encountered, skip to emit */
                    case ':':
                        if (!b_sep) b_restart = t;
                        b_sep = true;
                    handle_bind: /* use character for binding syntax */
                    case 'a' ... 'z':
                    case 'A' ... 'Z':
                    case '0' ... '9':
                    case '_': {
                        if (b_spc && at != ')')
                            goto emit_bind; /* skip non-braced characters after space: `@sym:vec4 c` */
                        if (b_sep && at != ':')
                            b_pre = false;
                        bbuf[bbuf_idx] = at;
                        ++bbuf_idx;
                        if (bbuf_idx >= sizeof(bbuf) - 1)
                            goto emit_bind; /* start emitting if buffer was filled */
                        else continue;
                    }
                    emit_bind: /* end binding syntax with current char */
                    case '\n':
                    case '\0': {
                        const char* parsed_name    = NULL;
                        const char* parsed_default = NULL;
                        bbuf[bbuf_idx] = '\0'; /* null terminate */
                        int sep = -1;
                        /* the first ':' ends the name: a default may hold a binding of its own
                           (`@fg2:(@fg:#a0a0b2)`), whose ':' is the default's */
                        for (size_t p = 0; p < bbuf_idx; ++p)
                            if (bbuf[p] == ':') { sep = p; break; }
                        if (sep >= 0) {
                            parsed_default = bbuf + sep + 1;
                            bbuf[sep] = '\0';
                        }
                        parsed_name = bbuf;
                        bool m = false;
                        for (struct rd_bind* bd = ext->binds; bd->name != NULL; ++bd) {
                            if (!strcmp(parsed_name, bd->name)) {
                                m = true;
                                break;
                            }
                        }
                        if (m && parsed_default && b_restart > 0 && b_close_n < sizeof(b_close) / sizeof(*b_close)) {
                            /* Piped, with a default: the default applies until the first value arrives
                               (_SET_name, set by the renderer). Parse the default again as GLSL, inside the
                               parentheses this opens; they close where the binding ended. */
                            se_append(&sbuf, 2 * strlen(parsed_name), " (_SET_%s ? _IN_%s : (",
                                      PIPE_IDENT(parsed_name), PIPE_IDENT(parsed_name));
                            if (at == '\n') --line;
                            b_close[b_close_n++] = t;
                            t = b_restart;
                            state = GLSL;
                            continue;
                        }
                        if (m) {
                            se_append(&sbuf, strlen(parsed_name), " _IN_%s ", PIPE_IDENT(parsed_name));
                            /* The character that ended the binding is not part of it: parse it again as GLSL
                               (it was dropped before, so `(@fg:#3366b2)` lost its ')', upstream #227) */
                            if (at == '\n') --line;
                            --t;
                            state = GLSL;
                            continue;
                        }
                        if (!m) {
                            if (parsed_default && b_restart > 0) {
                                /* To emit the default, we push back the cursor to where it starts
                                   and simply resume parsing from a normal context. The newline that
                                   ended it is read, and counted, again. */
                                if (at == '\n') --line;
                                t = b_restart;
                            } else parse_error(line, f,
                                               "Unexpected `--pipe` binding name '@%s' while parsing GLSL."
                                               " Try assigning a default or binding the value.", parsed_name);
                        }
                        state = GLSL;
                        continue;
                    }
                }
            }
                /* emit contents from start of macro to current index and resume regular parsing*/
                #define skip_macro()                                    \
                    do {                                                \
                        n_append(&sbuf, t - macro_start_idx, &ext->source[macro_start_idx]); \
                        state = at == '\n' ? LINE_START : GLSL;         \
                        goto copy;                                      \
                    } while (0)
            case MACRO: { /* processing start of macro */
                switch (at) {
                    case '\n':
                    case ' ':
                    case '\t':
                    case '\0': { /* end parsing directive */
                        
                        /* the whole name: `#req` is not #request, and a lone `#` (GLSL's null directive) is no directive */
                        #define DIRECTIVE_CMP(lower, upper)             \
                            (sizeof("#" lower) - 1 == t - macro_start_idx \
                             && (!strncmp("#" lower, &ext->source[macro_start_idx], t - macro_start_idx) \
                                 || !strncmp("#" upper, &ext->source[macro_start_idx], t - macro_start_idx)))
                        #define DIRECTIVE_CASE(lower, upper)            \
                            ({ if (state == MACRO && DIRECTIVE_CMP(#lower, #upper)) \
                               { state = upper; goto prepare_arg_parse; } })
                        
                        DIRECTIVE_CASE(request, REQUEST);
                        DIRECTIVE_CASE(include, INCLUDE);
                        DIRECTIVE_CASE(define,  DEFINE);
                        DIRECTIVE_CASE(expand,  EXPAND);
                        
                        /* no match */
                        if (state == MACRO) skip_macro();
                        #undef DIRECTIVE_CMP
                        #undef DIRECTIVE_CASE
                    prepare_arg_parse:
                        {
                            arg_start_idx = t + 1;
                            arg_start = true;
                            args_sz = 0;
                            *args = NULL;
                            quoted = false;
                            if (at == '\n' || at == '\0') {
                                /* nothing after the name: read the line's end again as the directive's, or the next
                                   line would be its arguments */
                                arg_start_idx = t;
                                if (at == '\n') --line;
                                --t;
                                continue;
                            }
                        }
                    }
                    case '0' ... '9':
                        /* digits at the start of an identifier are not legal */
                        if (macro_start_idx == t - 1)
                            goto macro_parse_error;
                    case 'a' ... 'z':
                    case 'A' ... 'Z':
                        continue;
                    default:
                        /* a directive GLava leaves to GLSL, with no blank after its name: `#if(1)`, `#endif//x`.
                           What follows is read as GLSL, comments included */
                        if (t - macro_start_idx > 1) {
                            n_append(&sbuf, t - macro_start_idx, &ext->source[macro_start_idx]);
                            state = GLSL;
                            --t;
                            continue;
                        }
                    macro_parse_error:
                        /* invalid char, malformed! */
                        parse_error(line, f, "Unexpected character '%c' while parsing GLSL directive", at);
                }
            }
                /* scope-violating macro to copy the result of the currently parsed argument */
                #define copy_arg(end, empty)                            \
                    do { if (end - arg_start_idx > 0 || (empty)) {      \
                            ++args_sz;                                  \
                            args = realloc(args, sizeof(char*) * args_sz); \
                            args[args_sz - 1] = malloc((end - arg_start_idx) + 1); \
                            memcpy(args[args_sz - 1], &ext->source[arg_start_idx], end - arg_start_idx); \
                            args[args_sz - 1][end - arg_start_idx] = '\0'; \
                        } } while (0)
            case REQUEST:
            case INCLUDE:
            case DEFINE:
            case EXPAND: {
                switch (at) {
                    case ' ':
                    case '\t':
                    case '\n':
                    case '\0':
                        /* blanks before a #define's name: `#define   WIDTH 5` */
                        if (state == DEFINE && t == arg_start_idx && (at == ' ' || at == '\t')) {
                            ++arg_start_idx;
                            continue;
                        }
                        if (quoted && (at == '\n' || at == '\0'))
                            parse_error_s((at == '\n' ? line - 1 : line), f,
                                          "a directive's argument has an opening \" and no closing one");
                        if (!quoted) {
                            /* end arg */
                            copy_arg(t, false);
                            arg_start = true;
                            arg_start_idx = t + 1;
                        } else arg_start = false;
                        
                        if (at == '\n' || at == '\0' || state == DEFINE) {
                            /* end directive */
                            size_t a;
                            /* `line` already counts the newline that ends the directive: report the directive's own */
                            size_t own_line = at == '\n' ? line - 1 : line;
                            struct schar r = directive(ext, args, args_sz, state, own_line, f);
                            for (a = 0; a < args_sz; ++a) {
                                free(args[a]);
                            }
                            args_sz = 0;
                            /* if something was returned (ie. included file), paste the results */
                            if (r.buf) {
                                n_append(&sbuf, r.sz, r.buf);
                                append(&sbuf, "\n");
                                /* a #define itself follows this, still on its own line */
                                se_append(&sbuf, 48, "#line %d %d\n", (int) (state == DEFINE ? own_line : line), ss_cur);
                            } else {
                                for (size_t n = macro_line; n < line; ++n) /* the lines it took up */
                                    append(&sbuf, "\n");
                            }
                            if (state == DEFINE) skip_macro();
                            else state = LINE_START;
                        }
                        break;
                    case '(':
                        if (state != DEFINE || args_sz != 0) goto arg; /* only handle first arg of #define */
                        skip_macro();                                  /* ignore macro functions */
                    case '"':
                        if (state == DEFINE) goto arg; /* do not handle quoting for #define */
                        if (quoted) {
                            /* end arg; `""` is one, empty */
                            copy_arg(t, true);
                            quoted = false;
                            arg_start = true;
                            arg_start_idx = t + 1;
                        } else if (arg_start) {
                            ++arg_start_idx;
                            quoted = true;
                        } else arg_start = false;
                        break;
                    case '/':
                        /* a comment after the arguments ends them: its quotes and words are no arguments. Only where
                           an argument could start: `/tmp//audio.fifo` is a path */
                        if (state != DEFINE && !quoted && t == arg_start_idx && t + 1 < source_len) {
                            if (ext->source[t + 1] == '/') {
                                while (t + 1 < source_len && ext->source[t + 1] != '\n') ++t;
                                arg_start_idx = t + 1;
                                continue;
                            }
                            if (ext->source[t + 1] == '*') {
                                for (t += 2; t < source_len; ++t) {
                                    if (ext->source[t] == '\n') ++line;
                                    if (ext->source[t] == '*' && t + 1 < source_len && ext->source[t + 1] == '/') break;
                                }
                                if (t < source_len) ++t; /* the closing slash */
                                else --t;                /* no end: the file's end is read next */
                                arg_start_idx = t + 1;
                                continue;
                            }
                        }
                    default: {
                        arg: arg_start = false;
                    }
                }
                
                continue;
            }
                #undef copy_arg
        }
    copy:
        if (at != '\0')
            n_append(&sbuf, 1, &at);
    }
    ext->processed = sbuf.buf;
    ext->p_len = sbuf.at;
    if (outer)
        glava_config_recover(outer);
    
    if (args) {
        for (t = 0; t < args_sz; ++t) {
            free(args[t]);
        }
        free(args);
    }
}

/* Frees what ext_process allocated and resets those fields, so the same struct
   can be passed to ext_process again (rd_new reuses one for every request). */
void ext_free(struct glsl_ext* ext) {
    size_t t;
    free(ext->processed);
    ext->processed = NULL;
    ext->p_len     = 0;
    if (ext->ss_own) {
        for (t = 0; t < ext->ss_len_s; ++t)
            free(ext->ss_lookup[t]);
        free(ext->ss_lookup);
        ext->ss_lookup = NULL;
        ext->ss_len    = NULL;
        ext->ss_len_s  = 0;
        ext->ss_own    = false;
    }
    for (t = 0; t < ext->destruct_sz; ++t)
        free(ext->destruct[t]);
    free(ext->destruct);
    ext->destruct    = NULL;
    ext->destruct_sz = 0;
}

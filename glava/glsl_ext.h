#ifndef GLSL_EXT_H
#define GLSL_EXT_H

#include <stdlib.h>
#include <stdbool.h>

struct request_handler {
    const char* name;
    /*
      handler format:
      'i' - signed integer (void* -> int*)
      'f' - float (void* -> float*)
      's' - string (void* -> const char*)
      'b' - bool (void* -> bool*)
      
      example:

      .fmt = "sii" // takes a string, and then two integers
      .fmt = "ffb" // takes two floats, then a boolean
     */
    const char* fmt;
    #if defined(__clang__)
    void (^handler)(const char* name, void** args);
    #elif defined(__GNUC__) || defined(__GNUG__)
    void (*handler)(const char* name, void** args);
    #else
    #error "no nested function/block syntax available"
    #endif
};

struct glsl_ext_efunc {
    char* name;
    #if defined(__clang__)
    size_t (^call)(void);
    #elif defined(__GNUC__) || defined(__GNUG__)
    size_t (*call)(void);
    #else
    #error "no nested function/block syntax available"
    #endif
};

/* --define NAME=VALUE: replaces the value of every object-like `#define NAME` in processed shaders */
struct glsl_define {
    const char* name;  /* NULL ends the array */
    const char* value;
    size_t      hits;  /* OUT: how many `#define NAME` lines were replaced */
};

struct glsl_ext {
    char*        processed;        /* OUT: null terminated processed source                */
    size_t       p_len;            /* OUT: length of processed buffer, excluding null char */
    const char*  source;           /* IN: raw data passed via ext_process                  */
    size_t       source_len;       /* IN: raw source len                                   */
    const char*  cd;               /* IN: current directory                                */
    const char*  cfd;              /* IN: config directory, if NULL it is assumed to cd    */
    const char*  dd;               /* IN: default directory                                */
    const char*  path;             /* OPT IN: the source's file, when the name given to
                                      ext_process is not its path (errors for --status-fd) */
    struct rd_bind* binds;         /* OPT IN: --pipe binds                                 */
    struct glsl_ext_efunc* efuncs; /* OPT IN: `#expand` binds                              */
    struct glsl_define* defines;   /* OPT IN: --define overrides                           */
    const char* const* pinned;     /* OPT IN: request names set with -r, NULL-terminated:
                                      a #request of one of them is skipped                 */
    void**       destruct;         /* internal                                             */
    size_t       destruct_sz;      /* internal                                             */
    char**       ss_lookup;        /* source-string lookup table: each entry is the name
                                      given to ext_process, then (ss_path) its file        */
    size_t*      ss_len;
    size_t       ss_len_s;
    bool         ss_own;
    int          depth;            /* internal: #include nesting                           */

    /* IN: NULL (where the last element's 'name' member is NULL) terminated
       array of request handlers */
    struct request_handler* handlers;
};

#define GLSL_EXT_MAX_INCLUDE_DEPTH 32

void ext_process(struct glsl_ext* ext, const char* f);
/* The file of a ss_lookup entry (its name when no path was given) */
const char* ss_path(const char* entry);
void ext_free   (struct glsl_ext* ext);
long parse_long (const char* s, char** end);
/* A bool, in the words shader files and --pipe take alike: true, TRUE, True, t or 1, and the same for false */
bool ext_parse_bool(const char* str, bool* out);
bool ext_parse_color(const char* hex, size_t elem_sz, float** results);

/* Map an open shader source for reading. NULL, with errno set, when it is not a regular file (EISDIR
   for a directory) or cannot be mapped; an empty file maps to "" with *len 0, which mmap refuses.
   Release with ext_unmap_file. */
const char* ext_map_file  (int fd, size_t* len);
void        ext_unmap_file(const char* map, size_t len);

#endif

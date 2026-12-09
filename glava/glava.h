#ifndef _GLAVA_H
#define _GLAVA_H

#include <stdbool.h>
#include <stdint.h>
#include <pthread.h>

#define GLAVA_REQ_NONE   0
#define GLAVA_REQ_RESIZE 1

struct gl_data;
struct glava_renderer;

/* External API */

typedef struct glava_renderer* volatile glava_handle;
extern __attribute__((noreturn, visibility("default"))) void (*glava_abort)            (void);
/* Exit status for an error in what glava was told to do (options, requests, shaders, files named): run
   again unchanged, it fails the same way. Other failures (no display, no audio server) exit 1 and may pass. */
#define GLAVA_EXIT_CONFIG 2
/* glava_abort, exiting with GLAVA_EXIT_CONFIG when glava_abort is the default */
extern __attribute__((noreturn)) void glava_config_abort(void);
/* While `to` is set (rd_new during a soft reload), glava_config_abort longjmps there instead of exiting, once: the
   reload fails and the running renderer stays. NULL ends it */
#include <setjmp.h>
extern void glava_config_recover(jmp_buf* to);
/* The armed recovery point (NULL: none). Code holding allocations that a jump would leak arms its own point
   while it runs, frees them when the jump comes, and passes it on with glava_config_rethrow(outer) */
extern jmp_buf* glava_config_recover_get(void);
extern __attribute__((noreturn)) void glava_config_rethrow(jmp_buf* outer);
extern __attribute__((noreturn, visibility("default"))) void (*glava_return)           (void);
__attribute__((visibility("default")))           void glava_assign_external_ctx (void* ctx);
__attribute__((visibility("default")))           void glava_entry               (int argc, char** argv, glava_handle* ret);
__attribute__((visibility("default")))           void glava_terminate           (glava_handle* ref);
__attribute__((visibility("default")))           void glava_reload              (glava_handle* ref);
__attribute__((visibility("default")))           void glava_sizereq             (glava_handle r, int x, int y, int w, int h);
__attribute__((visibility("default")))           void glava_wait                (glava_handle* ref);
/* End and join the audio thread of a glava_entry an embedder left with a longjmp (from glava_abort): the thread
   writes into glava_entry's frame, which is gone */
__attribute__((visibility("default")))           void glava_stop_audio          (void);
/* glava_wait, giving up (false) once *give_up is set: an embedder whose GLava stopped before it was ready */
__attribute__((visibility("default")))           bool glava_wait_until          (glava_handle* ref, const volatile bool* give_up);
__attribute__((visibility("default")))   unsigned int glava_tex                 (glava_handle r);

#endif /* _GLAVA_H */

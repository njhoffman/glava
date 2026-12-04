#ifndef GLAVA_BENCH_H
#define GLAVA_BENCH_H

#include <stdbool.h>
#include <stddef.h>
#include <stdio.h>
#include <sys/resource.h>

/* Frame timing for bench/glava_bench.py. Enabled by the environment:

     GLAVA_BENCH_FRAMES=N   measure N frames, then report and exit
     GLAVA_BENCH_WARMUP=W   frames to skip first (default 120)

   The report is one line on stderr: `GLAVA_BENCH {json}`. With the
   variables unset, bench_init costs one getenv and nothing else runs. */

struct bench {
    bool    on, done;
    size_t  warmup, frames;   /* requested counts                         */
    size_t  seen;             /* rendered frames so far, warmup included  */
    size_t  n;                /* measured frame intervals                 */
    size_t  updates;          /* audio updates during measurement         */
    size_t  skipped;          /* frames not rendered (window hidden)      */
    double* times;            /* measured intervals, seconds              */
    double  t_entry;          /* glava_entry start                        */
    double  t_first;          /* first rendered frame                     */
    double  t_last;           /* previous rendered frame, 0 after a skip  */
    double  t_start;          /* measurement start                        */
    struct rusage ru_start;
};

double bench_now(void);
void   bench_init(struct bench* b, double t_entry);
/* Call after each frame attempt; true once the measurement is complete */
bool   bench_frame(struct bench* b, bool rendered, bool modified);
void   bench_report(const struct bench* b, FILE* out);
void   bench_free(struct bench* b);

#endif

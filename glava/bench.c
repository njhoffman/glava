#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <math.h>
#include <sys/resource.h>

#include "bench.h"

double bench_now(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double) ts.tv_sec + (double) ts.tv_nsec / 1e9;
}

static size_t env_size(const char* name, size_t fallback) {
    const char* v = getenv(name);
    if (!v || !*v) return fallback;
    char* end;
    unsigned long long n = strtoull(v, &end, 10);
    return *end == '\0' ? (size_t) n : fallback;
}

void bench_init(struct bench* b, double t_entry) {
    memset(b, 0, sizeof(*b));
    b->t_entry = t_entry;
    b->frames  = env_size("GLAVA_BENCH_FRAMES", 0);
    if (b->frames == 0) return;
    b->warmup = env_size("GLAVA_BENCH_WARMUP", 120);
    b->times  = malloc(b->frames * sizeof(double));
    b->on     = b->times != NULL;
}

bool bench_frame(struct bench* b, bool rendered, bool modified) {
    if (!b->on || b->done) return b->done;
    if (!rendered) {
        if (b->seen > b->warmup) ++b->skipped;
        b->t_last = 0;  /* the next interval would include the sleep */
        return false;
    }
    double now = bench_now();
    if (b->seen == 0) b->t_first = now;
    ++b->seen;
    if (b->seen == b->warmup + 1) {
        /* first measured frame: start the clock, nothing to record yet */
        b->t_start = now;
        getrusage(RUSAGE_SELF, &b->ru_start);
    } else if (b->seen > b->warmup + 1) {
        if (modified) ++b->updates;
        if (b->t_last > 0)
            b->times[b->n++] = now - b->t_last;
        if (b->n >= b->frames) b->done = true;
    }
    b->t_last = now;
    return b->done;
}

static int cmp_double(const void* a, const void* b) {
    double x = *(const double*) a, y = *(const double*) b;
    return (x > y) - (x < y);
}

/* Nearest-rank percentile of sorted `v` */
static double percentile(const double* v, size_t n, double p) {
    if (n == 0) return 0;
    size_t rank = (size_t) ceil(p / 100.0 * (double) n);
    if (rank < 1) rank = 1;
    return v[rank - 1];
}

static double tv_seconds(struct timeval tv) {
    return (double) tv.tv_sec + (double) tv.tv_usec / 1e6;
}

void bench_report(const struct bench* b, FILE* out) {
    if (!b->on) return;
    double now = bench_now();
    struct rusage ru;
    getrusage(RUSAGE_SELF, &ru);
    /* stopped before the warmup ended: nothing was measured, so wall time and CPU are 0 */
    bool measured = b->t_start > 0;
    double wall = measured ? now - b->t_start : 0;
    double cpu  = measured
        ? (tv_seconds(ru.ru_utime) - tv_seconds(b->ru_start.ru_utime))
        + (tv_seconds(ru.ru_stime) - tv_seconds(b->ru_start.ru_stime))
        : 0;

    double* sorted = malloc((b->n ? b->n : 1) * sizeof(double));
    if (!sorted) return;
    double sum = 0;
    for (size_t t = 0; t < b->n; ++t) { sorted[t] = b->times[t]; sum += b->times[t]; }
    qsort(sorted, b->n, sizeof(double), cmp_double);
    double mean = b->n ? sum / (double) b->n : 0;

    fprintf(out,
            "GLAVA_BENCH {\"frames\": %zu, \"warmup\": %zu, \"complete\": %s, \"skipped\": %zu, "
            "\"wall_s\": %.6f, \"fps\": %.3f, \"ups\": %.3f, \"cpu_pct\": %.2f, "
            "\"frame_ms\": {\"mean\": %.4f, \"p50\": %.4f, \"p95\": %.4f, \"p99\": %.4f, \"max\": %.4f}, "
            "\"first_frame_ms\": %.3f}\n",
            b->n, b->warmup, b->done ? "true" : "false", b->skipped,
            wall, mean > 0 ? 1.0 / mean : 0, wall > 0 ? (double) b->updates / wall : 0,
            wall > 0 ? 100.0 * cpu / wall : 0,
            mean * 1e3, percentile(sorted, b->n, 50) * 1e3, percentile(sorted, b->n, 95) * 1e3,
            percentile(sorted, b->n, 99) * 1e3, b->n ? sorted[b->n - 1] * 1e3 : 0,
            b->t_first > 0 ? (b->t_first - b->t_entry) * 1e3 : 0);
    fflush(out);
    free(sorted);
}

void bench_free(struct bench* b) {
    free(b->times);
    b->times = NULL;
}

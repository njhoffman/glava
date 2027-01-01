/* Tests for the FIFO audio backend (glava/fifo.c), run without a window.

   Starts the backend's thread on a FIFO in a temporary directory, writes audio
   to it the way MPD does, and checks the newest samples in the output buffers.
   Prints TAP; exits non-zero when a test fails. */

#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#include "fifo.h"
#include "glava.h"

#define RATE    44100
#define SAMPLE  1024                 /* bytes per update, as `setsamplesize` */
#define FRAMES  (SAMPLE / 4)         /* stereo frames per update: 256, ~5.8 ms */
#define BUFSZ   4096                 /* as `setbufsize` */

/* libglava's: fifo.c's init ends glava through it (a config error); this test links fifo.c alone */
void glava_config_abort(void) { exit(GLAVA_EXIT_CONFIG); }

static struct audio_data audio;
static int failures = 0, test_no = 0;

static void ok(bool pass, const char* name, const char* detail) {
    ++test_no;
    printf("%sok %d - %s\n", pass ? "" : "not ", test_no, name);
    if (!pass) {
        ++failures;
        if (detail) printf("# %s\n", detail);
    }
    fflush(stdout);
}

static void sleep_ms(int ms) {
    struct timespec ts = { .tv_sec = ms / 1000, .tv_nsec = (long) (ms % 1000) * 1000000L };
    while (nanosleep(&ts, &ts) == -1 && errno == EINTR) {}
}

static double now_ms(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double) ts.tv_sec * 1000.0 + (double) ts.tv_nsec / 1e6;
}

static double cpu_seconds(void) {
    struct rusage ru;
    getrusage(RUSAGE_SELF, &ru);
    return (double) (ru.ru_utime.tv_sec + ru.ru_stime.tv_sec)
        + (double) (ru.ru_utime.tv_usec + ru.ru_stime.tv_usec) / 1e6;
}

/* One update of interleaved s16 stereo: left = base + frame, right = -(base + frame) */
static void make_chunk(int16_t* out, int base) {
    for (int f = 0; f < FRAMES; ++f) {
        out[f * 2]     = (int16_t) (base + f);
        out[f * 2 + 1] = (int16_t) -(base + f);
    }
}

static void write_all(int fd, const void* data, size_t len) {
    const char* p = data;
    while (len > 0) {
        ssize_t n = write(fd, p, len);
        if (n < 0) {
            if (errno == EINTR) continue;
            perror("write");
            exit(2);
        }
        p += n;
        len -= (size_t) n;
    }
}

/* Copy the newest update's worth of left/right samples */
static void tail(float* l, float* r) {
    pthread_mutex_lock(&audio.mutex);
    memcpy(l, (float*) audio.audio_out_l + BUFSZ - FRAMES, FRAMES * sizeof(float));
    memcpy(r, (float*) audio.audio_out_r + BUFSZ - FRAMES, FRAMES * sizeof(float));
    pthread_mutex_unlock(&audio.mutex);
}

static bool tail_silent(void) {
    float l[FRAMES], r[FRAMES];
    tail(l, r);
    for (int f = 0; f < FRAMES; ++f)
        if (l[f] != 0 || r[f] != 0) return false;
    return true;
}

/* Whether the newest samples are exactly the chunk made with `base` */
static bool tail_is_chunk(int base, char* why, size_t why_sz) {
    float l[FRAMES], r[FRAMES];
    tail(l, r);
    for (int f = 0; f < FRAMES; ++f) {
        float wl = (float) (base + f) / 32768.0F, wr = (float) -(base + f) / 32768.0F;
        if (l[f] != wl || r[f] != wr) {
            snprintf(why, why_sz, "frame %d: got %g/%g, want %g/%g", f, l[f], r[f], wl, wr);
            return false;
        }
    }
    return true;
}

/* Poll until the newest samples are silent, up to `ms`; returns the time it took or -1 */
static int wait_silent(int ms) {
    for (int t = 0; t <= ms; ++t) {
        if (tail_silent()) return t;
        sleep_ms(1);
    }
    return -1;
}

int main(void) {
    char dir[] = "/tmp/glava-fifo-test.XXXXXX";
    if (!mkdtemp(dir)) { perror("mkdtemp"); return 2; }
    char path[64];
    snprintf(path, sizeof(path), "%s/fifo", dir);
    if (mkfifo(path, 0600) == -1) { perror("mkfifo"); return 2; }

    struct audio_impl* impl = NULL;
    for (size_t t = 0; t < audio_impls_idx; ++t)
        if (!strcmp(audio_impls[t]->name, "fifo")) impl = audio_impls[t];
    if (!impl) { fprintf(stderr, "fifo backend not registered\n"); return 2; }

    static float bl[BUFSZ], br[BUFSZ];
    audio = (struct audio_data) {
        .source       = strdup(path),
        .rate         = RATE,
        .channels     = 2,
        .audio_out_l  = bl,
        .audio_out_r  = br,
        .audio_buf_sz = BUFSZ,
        .sample_sz    = SAMPLE,
        .format       = FIFO_S16,
        .fifo_channels = 2,
        .mutex        = PTHREAD_MUTEX_INITIALIZER
    };
    impl->init(&audio);

    printf("1..17\n");

    pthread_t thread;
    pthread_create(&thread, NULL, impl->entry, &audio);
    sleep_ms(20); /* the reader opens without waiting for a writer */

    int w = open(path, O_WRONLY);
    if (w == -1) { perror("open writer"); return 2; }

    int16_t chunk[FRAMES * 2];
    char why[160] = "", got[96] = "";

    /* 1. An update that arrives in two writes is used whole, not half new and half stale */
    make_chunk(chunk, 100);
    write_all(w, chunk, sizeof(chunk));
    sleep_ms(20);
    make_chunk(chunk, 3000);
    write_all(w, chunk, sizeof(chunk) / 2);
    sleep_ms(20);
    write_all(w, (char*) chunk + sizeof(chunk) / 2, sizeof(chunk) / 2);
    sleep_ms(20);
    ok(tail_is_chunk(3000, why, sizeof(why)), "an update split across writes is assembled", why);

    /* 1b. Full scale is +-1.0, the range PulseAudio's float samples have (s16 / 65535 gave +-0.5) */
    for (int f = 0; f < FRAMES; ++f) {
        chunk[f * 2]     = INT16_MAX;
        chunk[f * 2 + 1] = INT16_MIN;
    }
    write_all(w, chunk, sizeof(chunk));
    sleep_ms(20);
    {
        float l[FRAMES], r[FRAMES];
        tail(l, r);
        snprintf(why, sizeof(why), "got %g/%g", l[FRAMES - 1], r[FRAMES - 1]);
        ok(l[FRAMES - 1] > 0.999F && l[FRAMES - 1] <= 1.0F && r[FRAMES - 1] == -1.0F,
           "full-scale samples map to +-1.0, as PulseAudio's do", why);
    }

    /* 2. Bursts with gaps shorter than the grace period never turn into silence.
          Each burst is 8 updates (46 ms of audio) followed by a 20 ms pause. Silence only
          counts while the time since the burst's last write is measurably inside the 50 ms
          grace period: on a loaded machine a 1 ms sleep can take far longer, and silence
          after a real gap of 50 ms or more is the correct behaviour. */
    int silent = 0, checked = 0;
    for (int burst = 0; burst < 10; ++burst) {
        for (int c = 0; c < 8; ++c) {
            make_chunk(chunk, 1000 + c * 300);
            write_all(w, chunk, sizeof(chunk));
        }
        double last_write = now_ms();
        for (double gap = 0; gap < 20; gap = now_ms() - last_write) {
            bool quiet = tail_silent();
            if (now_ms() - last_write < 40) { /* 10 ms short of the grace period */
                ++checked;
                if (quiet) ++silent;
            }
            sleep_ms(1);
        }
    }
    snprintf(why, sizeof(why), "silence seen in %d of %d checks inside the grace period", silent, checked);
    ok(silent == 0 && checked > 0, "gaps between bursts are not filled with silence", why);

    /* 3. When the writer stays open but stops sending, silence follows */
    int t_silent = wait_silent(500);
    snprintf(why, sizeof(why), "still not silent after 500 ms");
    ok(t_silent >= 0, "silence after the writer stops sending", why);

    /* 4. When the writer closes, the reader neither spins nor stops */
    close(w);
    sleep_ms(50);
    double cpu0 = cpu_seconds();
    sleep_ms(300);
    double cpu = cpu_seconds() - cpu0;
    snprintf(why, sizeof(why), "%.0f ms of CPU in 300 ms after EOF", cpu * 1000);
    ok(cpu < 0.05, "no busy loop after the writer closes", why);

    /* 5. A new writer is picked up */
    w = open(path, O_WRONLY);
    make_chunk(chunk, 5000);
    write_all(w, chunk, sizeof(chunk));
    sleep_ms(30);
    ok(tail_is_chunk(5000, why, sizeof(why)), "a writer that connects later is read", why);

    /* 5b. While glava is idle, silence is not pushed on and on, and sound still arrives at once */
    wait_silent(500);
    audio.idle = 1;
    sleep_ms(150);
    pthread_mutex_lock(&audio.mutex);
    audio.modified = false;
    pthread_mutex_unlock(&audio.mutex);
    struct rusage use0, use1;
    getrusage(RUSAGE_SELF, &use0);
    sleep_ms(400);
    getrusage(RUSAGE_SELF, &use1);
    pthread_mutex_lock(&audio.mutex);
    bool pushed = audio.modified;
    pthread_mutex_unlock(&audio.mutex);
    long wakes = use1.ru_nvcsw - use0.ru_nvcsw;
    make_chunk(chunk, 6000);
    write_all(w, chunk, sizeof(chunk));
    sleep_ms(30);
    bool heard = tail_is_chunk(6000, got, sizeof(got));
    snprintf(why, sizeof(why), "pushed %d, %ld wakes in 400 ms, %s", pushed, wakes, got);
    ok(!pushed && wakes < 20 && heard, "idle: silence is not repeated, and sound is read at once", why);
    audio.idle = 0;

    /* 6. The thread exits soon after `terminate`, even with no data arriving */
    audio.terminate = 1;
    struct timespec deadline;
    clock_gettime(CLOCK_REALTIME, &deadline);
    deadline.tv_sec += 1;
    int joined = pthread_timedjoin_np(thread, NULL, &deadline);
    snprintf(why, sizeof(why), "pthread_timedjoin_np: %s", strerror(joined));
    ok(joined == 0, "the thread exits on terminate", why);

    close(w);
    unlink(path);
    free(audio.source);

    /* 7. A FIFO that does not exist yet (MPD not started) is waited for, with silence and no busy
          loop, and read once it appears */
    audio.source    = strdup(path);
    audio.terminate = 0;
    pthread_create(&thread, NULL, impl->entry, &audio);
    sleep_ms(50);
    cpu0 = cpu_seconds();
    sleep_ms(300);
    cpu = cpu_seconds() - cpu0;
    bool waited_silent = tail_silent();
    if (mkfifo(path, 0600) == -1) { perror("mkfifo"); return 2; }
    w = open(path, O_WRONLY); /* blocks until the reader opens it */
    make_chunk(chunk, 7000);
    write_all(w, chunk, sizeof(chunk));
    sleep_ms(30);
    bool read_late = tail_is_chunk(7000, got, sizeof(got));
    snprintf(why, sizeof(why), "%.0f ms of CPU in 300 ms waiting, silent %d, %s",
             cpu * 1000, waited_silent, got);
    ok(cpu < 0.05 && waited_silent && read_late, "a FIFO that appears later is waited for, then read", why);
    audio.terminate = 1;
    pthread_join(thread, NULL);
    close(w);
    unlink(path);
    free(audio.source);

    /* The other sample formats and channel counts: every frame is 0.5 and -0.25 on the first two channels */
    static const struct { const char* name; int channels, bytes; unsigned char l[4], r[4]; } raw[] = {
        { "s16",    1, 2, { 0x00, 0x40 },             { 0 } },
        { "s16",    6, 2, { 0x00, 0x40 },             { 0x00, 0xe0 } },
        { "s24",    2, 3, { 0x00, 0x00, 0x40 },       { 0x00, 0x00, 0xe0 } },
        { "s24_32", 2, 4, { 0x00, 0x00, 0x40, 0x00 }, { 0x00, 0x00, 0xe0, 0x00 } }, /* the padding 0, */
        { "s24_32", 2, 4, { 0x00, 0x00, 0x40, 0x00 }, { 0x00, 0x00, 0xe0, 0xff } }, /* or the sign */
        { "s32",    2, 4, { 0x00, 0x00, 0x00, 0x40 }, { 0x00, 0x00, 0x00, 0xe0 } },
        { "float",  2, 4, { 0x00, 0x00, 0x00, 0x3f }, { 0x00, 0x00, 0x80, 0xbe } },
    };
    for (size_t t = 0; t < sizeof(raw) / sizeof(*raw); ++t) {
        static unsigned char bytes[FRAMES * 6 * 4];
        size_t stride = (size_t) (raw[t].bytes * raw[t].channels);
        memset(bytes, 0x11, sizeof(bytes)); /* what the channels after the second hold */
        for (size_t f = 0; f < FRAMES; ++f) {
            memcpy(bytes + f * stride, raw[t].l, (size_t) raw[t].bytes);
            if (raw[t].channels > 1) memcpy(bytes + f * stride + raw[t].bytes, raw[t].r, (size_t) raw[t].bytes);
        }
        if (mkfifo(path, 0600) == -1) { perror("mkfifo"); return 2; }
        audio.source        = strdup(path);
        audio.terminate     = 0;
        audio.format        = fifo_format(raw[t].name);
        audio.fifo_channels = raw[t].channels;
        pthread_create(&thread, NULL, impl->entry, &audio);
        w = open(path, O_WRONLY);
        write_all(w, bytes, FRAMES * stride);
        sleep_ms(30);
        float l[FRAMES], r[FRAMES], want_r = raw[t].channels > 1 ? -0.25F : 0.5F;
        tail(l, r);
        bool same = true;
        for (int f = 0; f < FRAMES; ++f) same &= l[f] == 0.5F && r[f] == want_r;
        snprintf(why, sizeof(why), "got %g/%g, want 0.5/%g", l[0], r[0], want_r);
        char name[80];
        snprintf(name, sizeof(name), "%s with %d channels is read", raw[t].name, raw[t].channels);
        ok(same, name, why);
        audio.terminate = 1;
        pthread_join(thread, NULL);
        close(w);
        unlink(path);
        free(audio.source);
    }

    /* 8. A source that is not a FIFO is refused at init, instead of being read through and then
          returning EOF in a busy loop */
    snprintf(path, sizeof(path), "%s/regular", dir);
    int reg = open(path, O_WRONLY | O_CREAT, 0600);
    write_all(reg, chunk, sizeof(chunk));
    close(reg);
    pid_t child = fork();
    if (child == 0) {
        audio.source = strdup(path);
        if (!freopen("/dev/null", "w", stderr))
            _exit(2);
        impl->init(&audio);
        _exit(0);
    }
    int wst = 0;
    waitpid(child, &wst, 0);
    snprintf(why, sizeof(why), "init exit status %d", WIFEXITED(wst) ? WEXITSTATUS(wst) : -1);
    ok(WIFEXITED(wst) && WEXITSTATUS(wst) == GLAVA_EXIT_CONFIG, "a regular file is refused as a FIFO source", why);
    unlink(path);

    rmdir(dir);
    return failures ? 1 : 0;
}

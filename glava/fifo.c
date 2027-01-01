#include <stdlib.h>
#include <stdio.h>
#include <stdbool.h>
#include <unistd.h>
#include <sys/types.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <string.h>
#include <errno.h>
#include <math.h>
#include <stdint.h>
#include <poll.h>
#include <time.h>

#include "fifo.h"
#include "glava.h"
#include "status.h"

/* Implementation struct storage */

typeof(*audio_impls) audio_impls[sizeof(audio_impls) / sizeof(struct audio_impl*)] = {};
size_t audio_impls_idx = 0;

/* FIFO backend */

/* while glava is idle, how often it looks for the end of that, and for a FIFO that is not there (ms) */
#define IDLE_WAIT 100

static void init(struct audio_data* audio) {
    if (!audio->source) {
        audio->source = strdup("/tmp/mpd.fifo");
    }
    /* A regular file or a device is always readable: it would be read through at once and then
       return EOF forever. Refuse it here, on the main thread; a path that does not exist yet (MPD
       not started) is waited for. */
    struct stat st;
    if (!stat(audio->source, &st) && !S_ISFIFO(st.st_mode)) {
        status_config_error("FIFO audio source \"%s\" is not a FIFO (create one with mkfifo)", audio->source);
        glava_config_abort(); /* on glava_entry's thread: where a soft reload can recover */
    }
}

/* Non-blocking, so the thread never waits in open() for a writer and still sees `terminate`.
   -1 when the FIFO cannot be opened (yet), or is not a FIFO; the caller retries, and the problem is
   reported once until an open succeeds. */
static int open_fifo(const char* path, bool* reported) {
    const char* why;
    int fd = open(path, O_RDONLY | O_NONBLOCK);
    if (fd != -1) {
        struct stat st;
        if (!fstat(fd, &st) && S_ISFIFO(st.st_mode)) {
            if (*reported)
                fprintf(stderr, "FIFO audio source \"%s\" opened\n", path);
            *reported = false;
            status_event("audio", "sss", "state", "opened", "backend", "fifo", "source", path);
            return fd;
        }
        close(fd);
        why = "not a FIFO";
    } else why = strerror(errno);
    if (!*reported) {
        fprintf(stderr, "waiting for FIFO audio source \"%s\": %s\n", path, why);
        status_event("audio", "ssss", "state", "waiting", "backend", "fifo", "source", path, "reason", why);
    }
    *reported = true;
    return -1;
}

static const struct { const char* name; size_t bytes; } formats[] = {
    [FIFO_S16]    = { "s16",    2 },
    [FIFO_S24]    = { "s24",    3 },
    [FIFO_S24_32] = { "s24_32", 4 },
    [FIFO_S32]    = { "s32",    4 },
    [FIFO_FLOAT]  = { "float",  4 },
};

int fifo_format(const char* name) {
    for (size_t t = 0; t < sizeof(formats) / sizeof(*formats); ++t)
        if (!strcmp(formats[t].name, name)) return (int) t;
    return -1;
}

/* One sample as a float, full scale to [-1, 1], as PulseAudio's are */
static float sample(const unsigned char* p, int format) {
    switch (format) {
        case FIFO_S24:
            return (float) ((int32_t) ((uint32_t) p[0] << 8 | (uint32_t) p[1] << 16 | (uint32_t) p[2] << 24)
                            / 2147483648.0);
        case FIFO_S24_32: { /* the upper byte is padding: some writers extend the sign into it, some leave it 0 */
            uint32_t v;
            memcpy(&v, p, sizeof(v));
            return (float) ((int32_t) (v << 8) / 2147483648.0);
        }
        case FIFO_S32: {
            int32_t v;
            memcpy(&v, p, sizeof(v));
            return (float) (v / 2147483648.0);
        }
        case FIFO_FLOAT: {
            float v;
            memcpy(&v, p, sizeof(v));
            return isfinite(v) ? v : 0.0F; /* one NaN would stay in the averages */
        }
        default: {
            int16_t v;
            memcpy(&v, p, sizeof(v));
            return v / 32768.0F;
        }
    }
}

/* Shift the buffers left by `frames` and append either the samples in `buf` or silence */
static void push(struct audio_data* audio, const unsigned char* buf, size_t frames) {
    float* bl = (float*) audio->audio_out_l;
    float* br = (float*) audio->audio_out_r;
    size_t keep = audio->audio_buf_sz - frames;
    size_t width = formats[audio->format].bytes, stride = width * (size_t) audio->fifo_channels;

    pthread_mutex_lock(&audio->mutex);

    memmove(bl, &bl[frames], keep * sizeof(float));
    memmove(br, &br[frames], keep * sizeof(float));

    for (size_t n = 0; n < frames; ++n) {
        float l = 0, r = 0;
        if (buf) {
            const unsigned char* at = buf + n * stride;
            l = r = sample(at, audio->format);
            if (audio->fifo_channels > 1)
                r = sample(at + width, audio->format);
            if (audio->channels == 1)
                l = r = (l + r) / 2;
        }
        bl[keep + n] = l;
        br[keep + n] = r;
    }

    audio->modified = true;

    pthread_mutex_unlock(&audio->mutex);
}

static void* entry(void* data) {
    struct audio_data* audio = (struct audio_data *) data;

    /* setsamplesize counts bytes of s16 stereo, whatever the FIFO's format: an update is sample_sz / 4 frames */
    size_t frames = audio->sample_sz / 4;
    size_t ssz    = frames * formats[audio->format].bytes * (size_t) audio->fifo_channels;
    /* on the heap: megabytes with a large setsamplesize, too much for the stack */
    unsigned char* buf = malloc(ssz);
    if (!buf) {
        fprintf(stderr, "FIFO backend: out of memory for a %zu-byte update\n", ssz);
        return NULL;
    }
    size_t have = 0; /* bytes of `buf` filled so far; reads can return part of an update */

    /* Silence handling. The FIFO carries no rate, so the expected time between updates comes from
       `setsamplerate`. Writers such as MPD send audio in bursts, so a gap shorter than `grace` is not
       silence; after it, silent updates are pushed once per period so the visualizer decays as it
       would with real input. */
    unsigned int rate = audio->rate ? audio->rate : 44100;
    int period = (int) (frames * 1000 / rate);
    if (period < 1) period = 1;
    int grace = period * 8 > 50 ? period * 8 : 50;
    bool silent = false;

    bool reported = false;
    struct pollfd pfd = { .fd = open_fifo(audio->source, &reported), .events = POLLIN };

    while (!audio->terminate) {
        /* poll() ignores a negative fd, so without a FIFO this waits out the timeout and pushes
           silence, then tries to open it again */
        if (pfd.fd < 0)
            pfd.fd = open_fifo(audio->source, &reported);
        /* poll() returns at once when audio comes, however long it may wait */
        bool resting = silent && audio->idle;
        switch (poll(&pfd, 1, resting && period < IDLE_WAIT ? IDLE_WAIT : silent ? period : grace)) {
            case -1:
                if (errno == EINTR) break;
                /* not fatal: Start over
                   with silence after a period, as when the FIFO is gone. */
                fprintf(stderr, "FIFO backend: poll() failed (%s)\n", strerror(errno));
                if (pfd.fd >= 0) close(pfd.fd);
                pfd.fd   = -1;
                have     = 0;
                reported = false;
                push(audio, NULL, frames);
                silent = true;
                nanosleep(&(struct timespec) { .tv_sec = period / 1000, .tv_nsec = (period % 1000) * 1000000L }, NULL);
                break;
            case 0:
                if (!resting) push(audio, NULL, frames);
                silent = true;
                break;
            default: {
                ssize_t n = read(pfd.fd, buf + have, ssz - have);
                if (n > 0) {
                    have += (size_t) n;
                    if (have == ssz) {
                        push(audio, buf, frames);
                        have   = 0;
                        silent = false;
                    }
                } else if (n == 0) {
                    /* Every writer closed it. Reading would return EOF at once forever, so reopen:
                       poll() then waits for the next writer instead of spinning. */
                    close(pfd.fd);
                    pfd.fd = open_fifo(audio->source, &reported);
                    have = 0;
                } else if (errno != EAGAIN && errno != EINTR) {
                    /* not fatal: reopen it, as after every writer closed it */
                    fprintf(stderr, "FIFO backend: read() failed (%s)\n", strerror(errno));
                    close(pfd.fd);
                    pfd.fd   = -1;
                    have     = 0;
                    reported = false;
                }
                break;
            }
        }
    }

    if (pfd.fd >= 0)
        close(pfd.fd);
    free(buf);
    return 0;
}

AUDIO_ATTACH(fifo);

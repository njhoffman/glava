#include <stdlib.h>
#include <stdio.h>
#include <stdbool.h>
#include <unistd.h>
#include <sys/types.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <string.h>
#include <errno.h>
#include <poll.h>

#include "fifo.h"

/* Implementation struct storage */

typeof(*audio_impls) audio_impls[sizeof(audio_impls) / sizeof(struct audio_impl*)] = {};
size_t audio_impls_idx = 0;

/* FIFO backend */

static void init(struct audio_data* audio) {
    if (!audio->source) {
        audio->source = strdup("/tmp/mpd.fifo");
    }
}

/* Non-blocking, so the thread never waits in open() for a writer and still sees `terminate` */
static int open_fifo(const char* path) {
    int fd = open(path, O_RDONLY | O_NONBLOCK);
    if (fd == -1) {
        fprintf(stderr, "failed to open FIFO audio source \"%s\": %s\n", path, strerror(errno));
        exit(EXIT_FAILURE);
    }
    return fd;
}

/* Shift the buffers left by `frames` and append either the samples in `buf` or silence */
static void push(struct audio_data* audio, const int16_t* buf, size_t frames) {
    float* bl = (float*) audio->audio_out_l;
    float* br = (float*) audio->audio_out_r;
    size_t keep = audio->audio_buf_sz - frames;

    pthread_mutex_lock(&audio->mutex);

    memmove(bl, &bl[frames], keep * sizeof(float));
    memmove(br, &br[frames], keep * sizeof(float));

    for (size_t n = 0; n < frames; ++n) {
        float l = 0, r = 0;
        if (buf) {
            if (audio->channels == 1) {
                l = r = ((buf[n * 2] + buf[n * 2 + 1]) / 2) / (float) 65535;
            } else {
                l = buf[n * 2]     / (float) 65535;
                r = buf[n * 2 + 1] / (float) 65535;
            }
        }
        bl[keep + n] = l;
        br[keep + n] = r;
    }

    audio->modified = true;

    pthread_mutex_unlock(&audio->mutex);
}

static void* entry(void* data) {
    struct audio_data* audio = (struct audio_data *) data;

    /* One update is `sample_sz` bytes of interleaved s16 stereo: sample_sz / 4 frames */
    size_t ssz    = audio->sample_sz;
    size_t frames = ssz / 4;
    int16_t buf[ssz / 2];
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

    struct pollfd pfd = { .fd = open_fifo(audio->source), .events = POLLIN };

    while (!audio->terminate) {
        switch (poll(&pfd, 1, silent ? period : grace)) {
            case -1:
                if (errno == EINTR) break;
                fprintf(stderr, "FIFO backend: poll() failed (%s)\n", strerror(errno));
                exit(EXIT_FAILURE);
            case 0:
                push(audio, NULL, frames);
                silent = true;
                break;
            default: {
                ssize_t n = read(pfd.fd, (char*) buf + have, sizeof(buf) - have);
                if (n > 0) {
                    have += (size_t) n;
                    if (have == sizeof(buf)) {
                        push(audio, buf, frames);
                        have   = 0;
                        silent = false;
                    }
                } else if (n == 0) {
                    /* Every writer closed it. Reading would return EOF at once forever, so reopen:
                       poll() then waits for the next writer instead of spinning. */
                    close(pfd.fd);
                    pfd.fd = open_fifo(audio->source);
                    have = 0;
                } else if (errno != EAGAIN && errno != EINTR) {
                    fprintf(stderr, "FIFO backend: read() failed (%s)\n", strerror(errno));
                    exit(EXIT_FAILURE);
                }
                break;
            }
        }
    }

    close(pfd.fd);
    return 0;
}

AUDIO_ATTACH(fifo);

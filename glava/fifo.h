
#ifndef FIFO_H
#define FIFO_H

#include <pthread.h>
#include <stdlib.h>
#include <stdbool.h>

/* setfifoformat's formats, in the machine's byte order (FIFO_S24, three bytes a sample, is little-endian) */
enum { FIFO_S16, FIFO_S24, FIFO_S24_32, FIFO_S32, FIFO_FLOAT };
#define FIFO_FORMAT_NAMES "s16, s24, s24_32, s32 or float"
#define FIFO_CHANNELS_MAX 8
/* the format of that name, or -1 */
int fifo_format(const char* name);

struct audio_data {
    volatile float* audio_out_r;
    volatile float* audio_out_l;
    bool modified;
    size_t audio_buf_sz, sample_sz;
    int format;        /* of the FIFO's samples: FIFO_* */
    int fifo_channels; /* interleaved in the FIFO: 1 is both sides, of more the first two are left and right */
    unsigned int rate;
    _Atomic unsigned int rate_used; /* the rate the backend captures at, when not `rate` (0: rate) */
    unsigned int latency_ms; /* PulseAudio fragment length (setlatency); 0: one sample_sz */
    char *source; // pulse source
    int channels;
    _Atomic int terminate; /* set by the main thread to end the audio thread */
    _Atomic int idle;      /* set by the main thread while it is idle: silence needs no more updates */
    _Atomic int failed;    /* set by the audio thread when it cannot go on: the main thread ends glava (glava_abort) */
    pthread_mutex_t mutex;
};

struct audio_impl {
    const char* name;
    void  (*init)(struct audio_data* data);
    void* (*entry)(void* data);
};

#define AUDIO_FUNC(F)                                   \
    .F = (typeof(((struct audio_impl*) NULL)->F)) &F

extern struct audio_impl* audio_impls[4];
extern size_t audio_impls_idx;

static inline void register_audio_impl(struct audio_impl* impl) { audio_impls[audio_impls_idx++] = impl; }

#define AUDIO_ATTACH(N)                                         \
    static struct audio_impl N##_var = {                        \
        .name = #N,                                             \
        AUDIO_FUNC(init),                                       \
        AUDIO_FUNC(entry),                                      \
    };                                                          \
    void __attribute__((constructor)) _##N##_construct(void) {  \
        register_audio_impl(&N##_var);                          \
    }

#endif

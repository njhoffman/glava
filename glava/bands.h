#ifndef GLAVA_BANDS_H
#define GLAVA_BANDS_H

#include <stdbool.h>
#include <stddef.h>

/* The `bass`, `mid`, `high` and `beat` uniforms: band levels from the newest samples, each scaled 0-1 against its
   own recent peak, and a beat onset (1 on a beat, decaying). Computed once a frame, for every module. */

#define BANDS_N 1024 /* FFT size: the newest samples analysed */

struct bands {
    float bass, mid, high; /* 0-1, smoothed */
    float beat;            /* 1 on an onset, decaying to 0 */

    /* state */
    float raw[3];          /* each band's newest level (amplitude) */
    float peak[3];         /* each band's slow peak follower */
    float bass_avg;        /* the bass level's slow average, for onsets */
    float since_beat;      /* seconds since the last onset */
    bool  has_raw;
    float re[BANDS_N], im[BANDS_N];
    float window[BANDS_N]; /* the Hann window for window_n samples, computed once (0: not yet) */
    size_t window_n;
};

void bands_reset(struct bands* b);

/* Analyse the newest samples of lb and rb (bsz each, newest last) when `modified`, then move the outputs on by
   dt seconds. rate is the sample rate in Hz. */
void bands_update(struct bands* b, const float* lb, const float* rb, size_t bsz, unsigned int rate, float dt,
                  bool modified);

#endif

#ifndef GLAVA_BANDS_H
#define GLAVA_BANDS_H

#include <stdbool.h>
#include <stddef.h>

/* The `bass`, `mid`, `high` and `beat` uniforms: band levels from the newest samples, each scaled 0-1 against its
   own recent peak, and a beat onset (1 on a beat, decaying); and the `vu_l`, `vu_r`, `peak_l` and `peak_r` uniforms:
   each channel's level in dBFS (a full-scale sine is 0) with a VU meter's ballistics (300 ms to 99%), and its peak,
   held 1.5 s then falling 20 dB a second, both of the audio as captured (before setautogain). Computed once a frame,
   for every module. */

#define BANDS_N 1024 /* FFT size: the newest samples analysed */
#define BANDS_SILENT_DB -120.0F /* vu_* and peak_* for silence */

struct bands {
    float bass, mid, high; /* 0-1, smoothed */
    float beat;            /* 1 on an onset, decaying to 0 */
    float vu_db[2];        /* left and right: VU level, dBFS (BANDS_SILENT_DB and up) */
    float peak_db[2];      /* left and right: held peak, dBFS */
    float input_gain;      /* set before bands_update: a gain the buffers carry (setautogain), divided out of the
                              levels so vu_db and peak_db are the captured level; 1 (bands_reset) for none */

    /* state */
    float raw[3];          /* each band's newest level (amplitude) */
    float peak[3];         /* each band's slow peak follower */
    float bass_avg;        /* the bass level's slow average, for onsets */
    float since_beat;      /* seconds since the last onset */
    float raw_ms[2];       /* each channel's newest mean square, and peak (absolute) */
    float raw_peak[2];
    float vu_ms[2];        /* the mean square through the VU ballistics */
    float peak_hold[2];    /* seconds the held peak stays before it falls */
    float vu_rate[2], peak_rate[2]; /* how fast vu_db and peak_db moved in the last update that took time, dB/s */
    float peak_now[2];     /* the newest samples' own peak, dBFS */
    bool  has_raw;
    float re[BANDS_N], im[BANDS_N];
    float window[BANDS_N]; /* the Hann window for window_n samples, computed once (0: not yet) */
    size_t window_n;
};

void bands_reset(struct bands* b);

/* Analyse the newest samples of lb and rb (bsz each, newest last) when `modified`, then move the outputs on by
   dt seconds. rate is the sample rate in Hz. */
/* Whether vu_db and peak_db have come to rest (neither moving 0.5 dB a second, whatever the frame rate, and no peak
   held above the newest samples' own, which would fall later): glava keeps drawing while idle until they have, so a meter does not
   freeze partway down. A steady signal (silence, a noise floor) re-holds its own peak and is at rest. */
bool bands_settled(const struct bands* b);

void bands_update(struct bands* b, const float* lb, const float* rb, size_t bsz, unsigned int rate, float dt,
                  bool modified);

#endif

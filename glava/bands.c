#include <math.h>
#include <string.h>

#include "bands.h"

#ifndef M_PI
    #define M_PI 3.14159265358979323846
#endif

/* Band edges in Hz: bass to 250, mid to 2000, high to 16000 (or the Nyquist frequency) */
static const float edges[4] = { 20.0F, 250.0F, 2000.0F, 16000.0F };

#define PEAK_RELEASE 4.0F  /* seconds for a band's peak follower to fall by 1/e */
#define FLOOR        0.02F /* a peak never counts below this (-34 dBFS), so quiet input stays low and silence 0 */
#define ATTACK       0.03F /* smoothing time constants, rising and falling */
#define RELEASE      0.2F
#define AVG_TIME     1.0F  /* the bass average onsets are measured against */
#define BEAT_RATIO   1.4F  /* an onset: bass this far over its average */
#define BEAT_GAP     0.2F  /* at most one onset per this many seconds */
#define BEAT_RISE    0.1F  /* and only while the bass rises, by this much of its peak since the analysis before */
#define BEAT_DECAY   0.12F
#define VU_TAU       0.0651F /* a VU meter reaches 99% of a step in 300 ms: 0.3 / ln(100) */
#define PEAK_HOLD    1.5F    /* seconds a peak is held, */
#define PEAK_FALL    20.0F   /* then dB a second it falls */

void bands_reset(struct bands* b) {
    memset(b, 0, sizeof(*b));
    b->since_beat = BEAT_GAP;
    b->input_gain = 1.0F;
    for (int c = 0; c < 2; ++c) b->peak_now[c] = BANDS_SILENT_DB;
    for (int c = 0; c < 2; ++c)
        b->vu_db[c] = b->peak_db[c] = BANDS_SILENT_DB;
}

/* In-place radix-2 FFT of n (a power of 2) complex values */
static void fft(float* re, float* im, size_t n) {
    for (size_t i = 1, j = 0; i < n; ++i) {
        size_t bit = n >> 1;
        for (; j & bit; bit >>= 1) j ^= bit;
        j |= bit;
        if (i < j) {
            float t = re[i]; re[i] = re[j]; re[j] = t;
            t = im[i]; im[i] = im[j]; im[j] = t;
        }
    }
    for (size_t len = 2; len <= n; len <<= 1) {
        double ang = -2.0 * M_PI / (double) len;
        float wr = (float) cos(ang), wi = (float) sin(ang);
        for (size_t i = 0; i < n; i += len) {
            float cr = 1.0F, ci = 0.0F;
            for (size_t k = 0; k < len / 2; ++k) {
                size_t a = i + k, c = i + k + len / 2;
                float tr = re[c] * cr - im[c] * ci, ti = re[c] * ci + im[c] * cr;
                re[c] = re[a] - tr; im[c] = im[a] - ti;
                re[a] += tr;        im[a] += ti;
                float ncr = cr * wr - ci * wi;
                ci = cr * wi + ci * wr;
                cr = ncr;
            }
        }
    }
}

/* Each band's level, as the amplitude of a sine that carries its energy */
static void analyse(struct bands* b, const float* lb, const float* rb, size_t bsz, unsigned int rate) {
    size_t n = BANDS_N;
    while (n > bsz && n > 64) n >>= 1;
    if (n > bsz) return;
    const float* l = lb + (bsz - n), * r = rb + (bsz - n);
    for (int c = 0; c < 2; ++c) {
        const float* x = c ? r : l;
        float ms = 0.0F, pk = 0.0F;
        for (size_t i = 0; i < n; ++i) {
            ms += x[i] * x[i];
            pk = fmaxf(pk, fabsf(x[i]));
        }
        float g = b->input_gain > 0.0F ? b->input_gain : 1.0F;
        b->raw_ms[c]   = ms / (float) n / (g * g);
        b->raw_peak[c] = pk / g;
    }
    if (b->window_n != n) {
        for (size_t i = 0; i < n; ++i)
            b->window[i] = 0.5F - 0.5F * (float) cos(2.0 * M_PI * (double) i / (double) (n - 1));
        b->window_n = n;
    }
    for (size_t i = 0; i < n; ++i) {
        b->re[i] = 0.5F * (l[i] + r[i]) * b->window[i];
        b->im[i] = 0.0F;
    }
    fft(b->re, b->im, n);
    float energy[3] = { 0.0F, 0.0F, 0.0F };
    float hz = (float) rate / (float) n;
    for (size_t k = 1; k < n / 2; ++k) {
        float f = (float) k * hz;
        /* one-sided, over the Hann window's coherent gain (0.5): a sine of amplitude A peaks at A */
        float mag = sqrtf(b->re[k] * b->re[k] + b->im[k] * b->im[k]) * 4.0F / (float) n;
        for (int band = 0; band < 3; ++band)
            if (f >= edges[band] && f < edges[band + 1])
                energy[band] += mag * mag;
    }
    /* the window spreads a sine over three bins: A, A/2 and A/2, 1.5 A^2 in all */
    for (int band = 0; band < 3; ++band)
        b->raw[band] = sqrtf(energy[band] / 1.5F);
    b->has_raw = true;
}

/* dB a second below which vu_db and peak_db count as at rest */
#define SETTLED_RATE 0.5F

static float follow(float out, float target, float dt) {
    float tau = target > out ? ATTACK : RELEASE;
    return out + (target - out) * (1.0F - expf(-dt / tau));
}

void bands_update(struct bands* b, const float* lb, const float* rb, size_t bsz, unsigned int rate, float dt,
                  bool modified) {
    if (!(dt >= 0.0F)) dt = 0.0F;
    if (dt > 0.5F) dt = 0.5F;
    float bass_before = b->raw[0];
    bool analysed = modified && lb && rb && rate;
    if (analysed) analyse(b, lb, rb, bsz, rate);
    if (!b->has_raw) return;

    float* out[3] = { &b->bass, &b->mid, &b->high };
    float fall = expf(-dt / PEAK_RELEASE);
    for (int band = 0; band < 3; ++band) {
        b->peak[band] *= fall;
        if (b->raw[band] > b->peak[band]) b->peak[band] = b->raw[band];
        float target = b->raw[band] / fmaxf(b->peak[band], FLOOR);
        *out[band] = follow(*out[band], fminf(target, 1.0F), dt);
    }

    b->beat *= expf(-dt / BEAT_DECAY);
    b->since_beat += dt;
    /* an onset: bass well over its average and rising, so a sustained sound is one onset rather than one each
       BEAT_GAP until the average catches up */
    bool rising = b->raw[0] - bass_before > BEAT_RISE * fmaxf(b->peak[0], FLOOR);
    if (analysed && rising && b->raw[0] > FLOOR && b->raw[0] > BEAT_RATIO * b->bass_avg
        && b->since_beat >= BEAT_GAP) {
        b->beat = 1.0F;
        b->since_beat = 0.0F;
    }
    b->bass_avg += (b->raw[0] - b->bass_avg) * (1.0F - expf(-dt / AVG_TIME));

    for (int c = 0; c < 2; ++c) {
        float vu_before = b->vu_db[c], peak_before = b->peak_db[c];
        b->vu_ms[c] += (b->raw_ms[c] - b->vu_ms[c]) * (1.0F - expf(-dt / VU_TAU));
        /* a sine's mean square is half its peak's square: 2 ms is 0 dB for a full-scale sine */
        float ms = 2.0F * b->vu_ms[c];
        b->vu_db[c] = ms > 1e-12F ? fmaxf(10.0F * log10f(ms), BANDS_SILENT_DB) : BANDS_SILENT_DB;
        float pk = b->raw_peak[c] > 1e-6F ? fmaxf(20.0F * log10f(b->raw_peak[c]), BANDS_SILENT_DB) : BANDS_SILENT_DB;
        b->peak_now[c] = pk;
        if (analysed && pk >= b->peak_db[c]) {
            b->peak_db[c]   = pk;
            b->peak_hold[c] = PEAK_HOLD;
        } else if (b->peak_hold[c] > 0.0F) {
            b->peak_hold[c] -= dt;
        } else {
            b->peak_db[c] = fmaxf(b->peak_db[c] - PEAK_FALL * dt, BANDS_SILENT_DB);
        }
        /* per second, not per update: at 1500 frames a second a peak falling 20 dB/s moves 0.013 dB a frame */
        if (dt > 0.0F) {
            b->vu_rate[c]   = fabsf(b->vu_db[c] - vu_before) / dt;
            b->peak_rate[c] = fabsf(b->peak_db[c] - peak_before) / dt;
        }
    }
}

bool bands_settled(const struct bands* b) {
    for (int c = 0; c < 2; ++c)
        if ((b->peak_hold[c] > 0.0F && b->peak_db[c] - b->peak_now[c] >= 0.05F)
            || b->vu_rate[c] >= SETTLED_RATE || b->peak_rate[c] >= SETTLED_RATE)
            return false;
    return true;
}

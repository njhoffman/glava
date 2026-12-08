#include <math.h>

#include "autogain.h"

void autogain_reset(struct autogain* g) {
    g->level = 0.0F;
    g->gain  = 1.0F;
}

float autogain_apply(struct autogain* g, float* l, float* r, size_t n, float dt,
                     float target, float attack, float release) {
    float peak = 0.0F;
    for (size_t t = 0; t < n; ++t) {
        float a = fabsf(l[t]), b = fabsf(r[t]);
        if (a > peak) peak = a;
        if (b > peak) peak = b;
    }
    if (peak >= AUTOGAIN_FLOOR) {
        if (g->level <= 0.0F) {
            g->level = peak; /* the first sound sets the level at once */
        } else {
            float tc = peak > g->level ? attack : release;
            float k  = tc > 0.0F ? 1.0F - expf(-dt / tc) : 1.0F;
            g->level += (peak - g->level) * k;
        }
    }
    float gain = g->level > 0.0F ? target / g->level : 1.0F;
    if (gain < AUTOGAIN_MIN) gain = AUTOGAIN_MIN;
    if (gain > AUTOGAIN_MAX) gain = AUTOGAIN_MAX;
    g->gain = gain;
    for (size_t t = 0; t < n; ++t) {
        l[t] *= gain;
        r[t] *= gain;
    }
    return gain;
}

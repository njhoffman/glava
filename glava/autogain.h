#ifndef GLAVA_AUTOGAIN_H
#define GLAVA_AUTOGAIN_H

#include <stddef.h>

/* setautogain: scale the captured buffers so their peak follows a target level, for every module at once. A slow
   peak follower (attack and release in seconds) sets the gain, target / level, kept within AUTOGAIN_MIN and
   AUTOGAIN_MAX; buffers below AUTOGAIN_FLOOR (silence, a pause) hold the level, so the gain does not climb into the
   noise between tracks. */

#define AUTOGAIN_MIN   0.05F
#define AUTOGAIN_MAX   20.0F
#define AUTOGAIN_FLOOR 1e-3F /* -60 dBFS */

struct autogain {
    float level; /* the followed peak, 0 until the first sound */
    float gain;  /* the last gain applied */
};

void autogain_reset(struct autogain* g);

/* Follow the peak of l and r (n samples each) over dt seconds, scale both by the gain, and return it */
float autogain_apply(struct autogain* g, float* l, float* r, size_t n, float dt,
                     float target, float attack, float release);

#endif

/* Tests for setautogain's peak follower (glava/autogain.c). Prints TAP. */

#include <math.h>
#include <stdbool.h>
#include <stdio.h>

#include "autogain.h"

#define BSZ    2048
#define DT     0.01F /* seconds between updates */
#define TARGET 0.5F

static int failures = 0, test_no = 0;

static void ok(bool pass, const char* name, float got) {
    ++test_no;
    printf("%sok %d - %s (%g)\n", pass ? "" : "not ", test_no, name, (double) got);
    if (!pass) ++failures;
}

/* run `seconds` of a sine at `amp` through g; return the peak of the last scaled buffer */
static float feed(struct autogain* g, float amp, float seconds, float attack, float release) {
    static float l[BSZ], r[BSZ];
    float peak = 0.0F;
    for (int u = 0; u < (int) (seconds / DT); ++u) {
        for (int t = 0; t < BSZ; ++t)
            l[t] = r[t] = amp * sinf((float) (u * BSZ + t) * 0.05F);
        autogain_apply(g, l, r, BSZ, DT, TARGET, attack, release);
        peak = 0.0F;
        for (int t = 0; t < BSZ; ++t)
            if (fabsf(l[t]) > peak) peak = fabsf(l[t]);
    }
    return peak;
}

static bool near(float a, float b, float tol) { return fabsf(a - b) <= tol; }

int main(void) {
    struct autogain g;
    float v;

    autogain_reset(&g);
    v = feed(&g, 0.05F, 0.01F, 0.1F, 4.0F);
    ok(near(v, TARGET, 0.02F), "the first sound sets the gain at once", v);

    autogain_reset(&g);
    feed(&g, 0.05F, 2.0F, 0.1F, 4.0F);
    v = feed(&g, 0.05F, 1.0F, 0.1F, 4.0F);
    ok(near(v, TARGET, 0.02F), "a quiet track is raised to the target", v);

    float loud = feed(&g, 0.5F, 0.05F, 0.1F, 4.0F);
    ok(loud > TARGET * 1.5F, "a jump in loudness shows before the attack catches it", loud);
    v = feed(&g, 0.5F, 1.0F, 0.1F, 4.0F);
    ok(near(v, TARGET, 0.02F), "the attack brings it back within a second", v);

    float slow = feed(&g, 0.1F, 1.0F, 0.1F, 4.0F);
    ok(slow < TARGET * 0.6F, "a drop recovers only at the release's pace", slow);
    v = feed(&g, 0.1F, 30.0F, 0.1F, 4.0F);
    ok(near(v, TARGET, 0.02F), "and reaches the target after it", v);

    float before = g.gain;
    feed(&g, 0.0F, 10.0F, 0.1F, 4.0F);
    ok(g.gain == before, "silence holds the gain instead of raising it into the noise", g.gain);
    feed(&g, AUTOGAIN_FLOOR * 0.5F, 10.0F, 0.1F, 4.0F);
    ok(g.gain == before, "and so does sound under the floor", g.gain);

    autogain_reset(&g);
    feed(&g, 0.002F, 5.0F, 0.1F, 4.0F);
    ok(g.gain == AUTOGAIN_MAX, "the gain stops at AUTOGAIN_MAX", g.gain);
    autogain_reset(&g);
    feed(&g, 40.0F, 5.0F, 0.1F, 4.0F);
    ok(g.gain == AUTOGAIN_MIN, "and at AUTOGAIN_MIN", g.gain);

    autogain_reset(&g);
    feed(&g, 0.1F, 1.0F, 0.0F, 0.0F);
    v = feed(&g, 0.4F, DT, 0.0F, 0.0F);
    ok(near(v, TARGET, 0.02F), "attack and release 0 follow at once", v);

    printf("1..%d\n", test_no);
    return failures ? 1 : 0;
}

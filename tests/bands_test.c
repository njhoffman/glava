/* Tests for the band levels and beat onsets behind the bass/mid/high/beat uniforms (glava/bands.c). Prints TAP. */

#include <math.h>
#include <stdbool.h>
#include <stdio.h>
#include <string.h>

#include "bands.h"

#define RATE 44100
#define BSZ  4096
#define FPS  60

static int failures = 0, test_no = 0;

static void ok(bool pass, const char* name) {
    ++test_no;
    printf("%sok %d - %s\n", pass ? "" : "not ", test_no, name);
    if (!pass) ++failures;
}

/* A capture buffer (newest samples last) fed by a signal, frame by frame */
struct sim {
    float l[BSZ], r[BSZ];
    double t;          /* seconds of signal so far */
    struct bands b;
    int beats;         /* onsets seen */
    int fps;           /* frames a second (0: FPS) */
};

typedef float (*signal_fn)(double t);

static void sim_init(struct sim* s) {
    memset(s, 0, sizeof(*s));
    bands_reset(&s->b);
}

/* Run `seconds` of `sig` at s->fps (or FPS) frames a second; count the onsets */
static void run(struct sim* s, signal_fn sig, double seconds) {
    const int fps = s->fps ? s->fps : FPS;
    const size_t per = RATE / fps;
    for (int f = 0; f < (int) (seconds * fps); ++f) {
        memmove(s->l, s->l + per, (BSZ - per) * sizeof(float));
        memmove(s->r, s->r + per, (BSZ - per) * sizeof(float));
        for (size_t i = 0; i < per; ++i) {
            float v = sig(s->t);
            s->l[BSZ - per + i] = v;
            s->r[BSZ - per + i] = v;
            s->t += 1.0 / RATE;
        }
        float before = s->b.beat;
        bands_update(&s->b, s->l, s->r, BSZ, RATE, 1.0F / (float) fps, true);
        if (s->b.beat == 1.0F && before != 1.0F) ++s->beats;
    }
}

static float silence(double t)  { (void) t; return 0.0F; }
static float bass_loud(double t) { return 0.5F * (float) sin(2.0 * M_PI * 60.0 * t); }
static float bass_quiet(double t) { return 0.05F * (float) sin(2.0 * M_PI * 60.0 * t); }
static float treble(double t)   { return 0.5F * (float) sin(2.0 * M_PI * 5000.0 * t); }
static float voice(double t)    { return 0.5F * (float) sin(2.0 * M_PI * 800.0 * t); }
/* a 60 Hz kick of 100 ms every half second, over a faint 800 Hz tone */
static float kicks(double t) {
    double in = fmod(t, 0.5);
    float kick = in < 0.1 ? 0.6F * (float) sin(2.0 * M_PI * 60.0 * t) : 0.0F;
    return kick + 0.02F * (float) sin(2.0 * M_PI * 800.0 * t);
}

int main(void) {
    struct sim s;

    sim_init(&s);
    run(&s, silence, 1.0);
    ok(s.b.bass == 0.0F && s.b.mid == 0.0F && s.b.high == 0.0F && s.beats == 0, "silence: every band 0, no beat");

    sim_init(&s);
    run(&s, bass_loud, 1.0);
    ok(s.b.bass > 0.95F && s.b.mid < 0.1F && s.b.high < 0.1F, "a 60 Hz tone fills bass alone");
    ok(fabsf(s.b.raw[0] - 0.5F) < 0.05F, "bass level is the tone's amplitude");

    sim_init(&s);
    run(&s, voice, 1.0);
    ok(s.b.mid > 0.95F && s.b.bass < 0.1F && s.b.high < 0.1F, "an 800 Hz tone fills mid alone");

    sim_init(&s);
    run(&s, treble, 1.0);
    ok(s.b.high > 0.95F && s.b.bass < 0.1F && s.b.mid < 0.1F, "a 5 kHz tone fills high alone");

    sim_init(&s);
    run(&s, bass_quiet, 2.0);
    ok(s.b.bass > 0.95F, "a quiet tone (-26 dBFS) still reaches 1: each band against its own peak");

    sim_init(&s);
    run(&s, bass_loud, 4.0);
    run(&s, bass_quiet, 0.5);
    ok(s.b.bass < 0.2F, "after a loud passage, a quiet one shows low at first");
    run(&s, bass_quiet, 10.0);
    ok(s.b.bass > 0.9F, "and rises as the peak falls back");

    sim_init(&s);
    run(&s, bass_loud, 1.0);
    run(&s, silence, 1.0);
    ok(s.b.bass < 0.01F, "silence after sound falls to 0 within a second");

    sim_init(&s);
    run(&s, kicks, 2.0);
    ok(s.beats == 4, "four kicks in two seconds are four beats");
    if (s.beats != 4) printf("# beats: %d\n", s.beats);

    sim_init(&s);
    run(&s, bass_loud, 3.0);
    ok(s.beats == 1 && s.b.beat < 0.01F, "a steady tone is one onset, which decays");
    if (s.beats != 1 || s.b.beat >= 0.01F) printf("# beats: %d, beat %f\n", s.beats, (double) s.b.beat);

    /* a buffer smaller than the FFT size uses the largest power of two that fits */
    struct bands small;
    bands_reset(&small);
    float l[600], r[600];
    for (int i = 0; i < 600; ++i) l[i] = r[i] = 0.5F * (float) sin(2.0 * M_PI * 5000.0 * i / RATE);
    for (int f = 0; f < 60; ++f) bands_update(&small, l, r, 600, RATE, 1.0F / FPS, true);
    ok(small.high > 0.95F && small.bass < 0.2F, "a 600-sample buffer is analysed (512 points)");

    /* VU levels and peaks, dBFS: a sine of amplitude 0.5 is -6.02 */
    sim_init(&s);
    run(&s, silence, 0.5);
    ok(s.b.vu_db[0] <= BANDS_SILENT_DB + 1.0F && s.b.peak_db[0] <= BANDS_SILENT_DB + 1.0F, "silence: vu and peak at the floor");
    run(&s, voice, 0.05);
    float early = s.b.vu_db[0];
    run(&s, voice, 0.25);
    /* 1 - e^(-50 / 65) of the mean square at 50 ms: -8.7 dB */
    ok(early < -8.0F && fabsf(s.b.vu_db[0] + 6.02F) < 0.3F,
       "the VU level rises over 300 ms: below -8 dB at 50 ms, within 0.3 dB of -6.02 at 300 ms");
    if (!(early < -8.0F && fabsf(s.b.vu_db[0] + 6.02F) < 0.3F))
        printf("# vu at 50 ms %f, at 300 ms %f\n", (double) early, (double) s.b.vu_db[0]);
    run(&s, voice, 1.0);
    ok(fabsf(s.b.peak_db[0] + 6.02F) < 0.2F && fabsf(s.b.vu_db[1] - s.b.vu_db[0]) < 0.01F,
       "the peak is the amplitude (-6.02 dBFS), and both channels read the same signal alike");
    run(&s, silence, 1.0);
    ok(fabsf(s.b.peak_db[0] + 6.02F) < 0.2F && s.b.vu_db[0] < -60.0F, "after it stops, the peak holds for 1.5 s while the VU falls");
    run(&s, silence, 1.5);
    /* 0.5 s more of holding, then 1 s of falling: -26 dB */
    ok(s.b.peak_db[0] < -24.0F && s.b.peak_db[0] > -28.0F, "then the peak falls 20 dB a second");
    if (!(s.b.peak_db[0] < -24.0F && s.b.peak_db[0] > -28.0F)) printf("# peak %f\n", (double) s.b.peak_db[0]);

    /* one channel: the other stays silent */
    struct bands one;
    bands_reset(&one);
    float ll[BSZ], rr[BSZ];
    for (int i = 0; i < BSZ; ++i) {
        ll[i] = 0.25F * (float) sin(2.0 * M_PI * 1000.0 * i / RATE);
        rr[i] = 0.0F;
    }
    for (int f = 0; f < 60; ++f) bands_update(&one, ll, rr, BSZ, RATE, 1.0F / FPS, true);
    ok(fabsf(one.vu_db[0] + 12.04F) < 0.3F && one.vu_db[1] <= BANDS_SILENT_DB + 1.0F && one.peak_db[1] <= BANDS_SILENT_DB + 1.0F,
       "left alone: -12.04 dB on the left, the right at the floor");

    /* buffers carrying setautogain's gain (4x): the levels are of the audio as captured */
    struct bands gained;
    bands_reset(&gained);
    for (int i = 0; i < BSZ; ++i) ll[i] *= 4.0F;
    gained.input_gain = 4.0F;
    for (int f = 0; f < 60; ++f) bands_update(&gained, ll, ll, BSZ, RATE, 1.0F / FPS, true);
    ok(fabsf(gained.vu_db[0] + 12.04F) < 0.3F && fabsf(gained.peak_db[0] + 12.04F) < 0.3F,
       "input_gain is divided out: a 0.25 sine gained 4x reads -12.04 dB, VU and peak");

    /* settling, for idle: not while the peak is held or falling, then at rest in silence */
    struct sim st;
    sim_init(&st);
    run(&st, voice, 0.05);
    bool loud = bands_settled(&st.b); /* still rising */
    run(&st, voice, 0.45);
    run(&st, silence, 1.0);
    bool held = bands_settled(&st.b);
    run(&st, silence, 1.5);
    bool falling = bands_settled(&st.b);
    run(&st, silence, 6.0);
    ok(!loud && !held && !falling && bands_settled(&st.b),
       "bands_settled: not while the VU rises, the peak is held or falls; yes once both rest in silence");
    if (!(!loud && !held && !falling && bands_settled(&st.b)))
        printf("# loud %d held %d falling %d rest %d (vu %f peak %f)\n", loud, held, falling, bands_settled(&st.b),
               (double) st.b.vu_db[0], (double) st.b.peak_db[0]);
    /* the same at 1000 frames a second (llvmpipe without vsync): a frame moves the levels far less than at 60 */
    struct sim fast;
    sim_init(&fast);
    fast.fps = 1000;
    run(&fast, voice, 0.5);
    run(&fast, silence, 1.0);
    bool fast_held = bands_settled(&fast.b);
    run(&fast, silence, 1.5);
    bool fast_falling = bands_settled(&fast.b);
    run(&fast, silence, 6.0);
    ok(!fast_held && !fast_falling && bands_settled(&fast.b),
       "bands_settled at 1000 frames a second: not while the peak is held or falls; yes once at rest");
    if (!(!fast_held && !fast_falling && bands_settled(&fast.b)))
        printf("# held %d falling %d rest %d (vu %f peak %f)\n", fast_held, fast_falling, bands_settled(&fast.b),
               (double) fast.b.vu_db[0], (double) fast.b.peak_db[0]);
    if (!(fabsf(gained.vu_db[0] + 12.04F) < 0.3F)) printf("# vu %f peak %f\n", (double) gained.vu_db[0], (double) gained.peak_db[0]);

    printf("1..%d\n", test_no);
    return failures ? 1 : 0;
}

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
};

typedef float (*signal_fn)(double t);

static void sim_init(struct sim* s) {
    memset(s, 0, sizeof(*s));
    bands_reset(&s->b);
}

/* Run `seconds` of `sig` at FPS frames a second; count the onsets */
static void run(struct sim* s, signal_fn sig, double seconds) {
    const size_t per = RATE / FPS;
    for (int f = 0; f < (int) (seconds * FPS); ++f) {
        memmove(s->l, s->l + per, (BSZ - per) * sizeof(float));
        memmove(s->r, s->r + per, (BSZ - per) * sizeof(float));
        for (size_t i = 0; i < per; ++i) {
            float v = sig(s->t);
            s->l[BSZ - per + i] = v;
            s->r[BSZ - per + i] = v;
            s->t += 1.0 / RATE;
        }
        float before = s->b.beat;
        bands_update(&s->b, s->l, s->r, BSZ, RATE, 1.0F / FPS, true);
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
    printf("1..12\n");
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

    return failures ? 1 : 0;
}

/* Colors computed in the shader: include after the module's settings, which define COLOR_MODE, PALETTE (one to eight
   colors, comma separated) and PALETTE_PERIOD (seconds). palette_color(height, spectrum, level) gives the color of a
   fragment from its place in the bar (0 at the base, 1 at GRADIENT), the bar's place in the spectrum (0 low to 1 high)
   and the bar's own height on the height scale:

     HEIGHT    a gradient along each bar, as the modules always had
     SPECTRUM  each bar one color, across the palette from low to high frequencies
     LEVEL     each bar one color, by how high it is
     CYCLE     every bar the same color, moving through the palette (and back to the first) once a PALETTE_PERIOD
     HUE       the HEIGHT gradient with its hue turned through every color once a PALETTE_PERIOD
     DRIFT     every bar the same color, easing to a new random one each PALETTE_PERIOD: vivid random hues, or with
               DRIFT_STOPS 1 the PALETTE stops in a shuffled order (each once a round, never one twice in a row).
               Seeded by the period's number, so instances with the same period drift alike
     FLOW      across the spectrum as SPECTRUM, the palette moving along it (and back to the first) once a
               PALETTE_PERIOD; what has one color (the wave, halo's ring) moves through the palette as CYCLE
     PULSE     every bar the same color, from the first when there is no bass to the last at full bass
     CHANNELS  the HEIGHT gradient, the left channel through the first half of the palette and the right through the
               second: one color each of two, two each of four (of three, the middle one is in both). The module sets
               palette_right; HEIGHT where setmirror has mixed the channels

   BEAT_FLASH (0 to 1, 0 when the module's settings lack it) mixes every mode's color toward white by that much on a
   beat (the `beat` uniform), fading out after it. */

#ifndef _PALETTE_GLSL
#define _PALETTE_GLSL

#define HEIGHT   0
#define SPECTRUM 1
#define LEVEL    2
#define DRIFT    5
#define CYCLE    3
#define HUE      4
#define FLOW     6
#define PULSE    7
#define CHANNELS 8

#request uniform "time" time
uniform float time;      /* seconds (CYCLE, HUE), wrapping every timecycle */
#request uniform "cycles" cycles
uniform float cycles;    /* how many times time has wrapped */
#request uniform "timecycle" timecycle
uniform float timecycle; /* its wrap length */

/* How far through PALETTE_PERIOD the clock is, 0-1, running on smoothly where time wraps (a period that does not
   divide timecycle): the whole wraps' share of a period is taken first, so the float error stays small */
float palette_phase() {
    float p = float(PALETTE_PERIOD);
    if (p == 0.0) return 0.0; /* standing still */
    return fract(time / p + fract(cycles * fract(timecycle / p)));
}

#ifndef BEAT_FLASH
#define BEAT_FLASH 0.0
#endif
#request uniform "beat" beat
uniform float beat; /* 1 on a beat, decaying to 0 */
/* PULSE's bass, under a name of its own: modules declare `bass` themselves */
#request uniform "bass" palette_bass
uniform float palette_bass;

/* The palette, declared in each function that reads it: PALETTE's colors may be --pipe bindings (`@fg:#3366b2`),
   which are uniforms, and a global initializer must be constant. The local array's length is still constant. */
#define _PALETTE_ARRAY vec4 _palette[] = vec4[](PALETTE)

/* Every index is kept inside the array, even on a path a one-color palette never takes: a compiler that folds the
   constant length (NVIDIA's) rejects an index it can prove out of bounds, such as _palette[-1] */
#define _PALETTE_LAST (_palette.length() - 1)

/* along the palette, t in [0, 1] from the first color to the last */
vec4 palette_at(float t) {
    _PALETTE_ARRAY;
    float f = clamp(t, 0.0, 1.0) * float(_PALETTE_LAST);
    int i = clamp(int(f), 0, max(_PALETTE_LAST - 1, 0));
    return mix(_palette[i], _palette[min(i + 1, _PALETTE_LAST)], clamp(f - float(i), 0.0, 1.0));
}

/* CHANNELS: whether what is colored now is the right channel's; modules set it before they take a color */
bool palette_right = false;

/* along that channel's half of the palette, t in [0, 1] */
vec4 palette_half(float t) {
    _PALETTE_ARRAY;
    int n = (_palette.length() + 1) / 2, first = palette_right ? _palette.length() - n : 0;
    float f = clamp(t, 0.0, 1.0) * float(n - 1);
    int i = clamp(int(f), 0, max(n - 2, 0));
    return mix(_palette[clamp(first + i, 0, _PALETTE_LAST)], _palette[clamp(first + min(i + 1, n - 1), 0, _PALETTE_LAST)],
               clamp(f - float(i), 0.0, 1.0));
}

/* around the palette, t in [0, 1): the last color leads back to the first */
vec4 palette_loop(float t) {
    _PALETTE_ARRAY;
    float f = fract(t) * float(_palette.length());
    int i = clamp(int(f), 0, _PALETTE_LAST);
    return mix(_palette[i], _palette[(i + 1) % _palette.length()], f - floor(f));
}

/* turn the hue of c by angle radians (in YIQ, keeping its brightness) */
vec4 palette_hue(vec4 c, float angle) {
    const mat3 to_yiq   = mat3(0.299, 0.596, 0.211, 0.587, -0.274, -0.523, 0.114, -0.322, 0.312);
    const mat3 from_yiq = mat3(1.0, 1.0, 1.0, 0.956, -0.272, -1.106, 0.621, -0.647, 1.703);
    vec3 yiq = to_yiq * c.rgb;
    float s = sin(angle), co = cos(angle);
    yiq.yz = mat2(co, s, -s, co) * yiq.yz;
    return vec4(clamp(from_yiq * yiq, 0.0, 1.0), c.a);
}

#ifndef DRIFT_STOPS
#define DRIFT_STOPS 0
#endif

/* The clock in periods: how many whole PALETTE_PERIODs have passed, and how far into this one (0-1) */
void palette_periods(out float k, out float f) {
    float p = float(PALETTE_PERIOD);
    if (p == 0.0) { k = f = 0.0; return; }
    float x = cycles * (timecycle / p) + time / p;
    k = floor(x);
    f = x - k;
}

uint palette_hash(uint x) {
    x ^= x >> 16; x *= 0x7feb352dU;
    x ^= x >> 15; x *= 0x846ca68bU;
    x ^= x >> 16;
    return x;
}

/* Round r's order of the first n stops (Fisher-Yates, seeded by r) */
void palette_shuffle(float r, int n, out int order[8]) {
    uint seed = palette_hash(uint(int(r)) * 2654435761U + 1U);
    for (int i = 0; i < 8; ++i) order[i] = i;
    for (int i = n - 1; i > 0; --i) {
        seed = palette_hash(seed + uint(i));
        int j = int(seed % uint(i + 1));
        int t = order[i]; order[i] = order[j]; order[j] = t;
    }
}

/* The stops shown in periods k and k + 1: the stops shuffled once a round of n periods; a round that would start
   with the stop the last one ended with swaps its first two (which leaves its own last stop as it was, n > 2). The
   first 8 stops of a longer PALETTE (`order` holds 8: a constant index past it is a compile error on some drivers).
   Two shuffles, three when k + 1 starts the next round */
void palette_drift_stops(float k, out int a, out int b) {
    _PALETTE_ARRAY;
    int n = min(_palette.length(), 8);
    if (n == 1) { a = 0; b = 0; return; }
    if (n == 2) {
        a = int(mod(k + float(palette_hash(7U) & 1U), 2.0));
        b = 1 - a;
        return;
    }
    float round_ = floor(k / float(n));
    int pos = int(k - round_ * float(n));
    int before[8], cur[8];
    palette_shuffle(round_ - 1.0, n, before);
    palette_shuffle(round_, n, cur);
    int prev_last = before[n - 1], cur_last = cur[n - 1];
    if (cur[0] == prev_last) { int t = cur[0]; cur[0] = cur[1]; cur[1] = t; }
    a = cur[pos];
    if (pos + 1 < n) {
        b = cur[pos + 1];
    } else {
        int next[8];
        palette_shuffle(round_ + 1.0, n, next);
        b = next[0] == cur_last ? next[1] : next[0];
    }
}

/* a vivid random color for period k: the hue moves on by about a golden-ratio turn, so two in a row never look alike */
vec4 palette_drift_hue(float k) {
    float h = fract(k * 0.618034 + 0.25 * (float(palette_hash(uint(int(k)) * 747796405U) & 0xffffU) / 65535.0));
    vec3 c = clamp(abs(mod(h * 6.0 + vec3(0.0, 4.0, 2.0), 6.0) - 3.0) - 1.0, 0.0, 1.0);
    return vec4(mix(vec3(1.0), c, 0.75), 1.0);
}

vec4 palette_drift() {
    float k, f;
    palette_periods(k, f);
    #if DRIFT_STOPS == 1
    _PALETTE_ARRAY;
    int sa, sb;
    palette_drift_stops(k, sa, sb);
    vec4 a = _palette[sa], b = _palette[sb];
    #else
    vec4 a = palette_drift_hue(k), b = palette_drift_hue(k + 1.0);
    #endif
    return mix(a, b, smoothstep(0.0, 1.0, f));
}

vec4 palette_mode(float height, float spectrum, float level) {
    #if COLOR_MODE == SPECTRUM
    return palette_at(spectrum);
    #elif COLOR_MODE == LEVEL
    return palette_at(level);
    #elif COLOR_MODE == CYCLE
    return palette_loop(palette_phase());
    #elif COLOR_MODE == FLOW
    return palette_loop(spectrum + 1.0 - palette_phase());
    #elif COLOR_MODE == PULSE
    return palette_at(palette_bass);
    #elif COLOR_MODE == DRIFT
    return palette_drift();
    #elif COLOR_MODE == CHANNELS && _CHANNELS != 1
    return palette_half(height);
    #elif COLOR_MODE == HUE
    return palette_hue(palette_at(height), 6.28318530718 * palette_phase());
    #else
    return palette_at(height);
    #endif
}

vec4 palette_color(float height, float spectrum, float level) {
    vec4 c = palette_mode(height, spectrum, level);
    return vec4(mix(c.rgb, vec3(1.0), clamp(beat * float(BEAT_FLASH), 0.0, 1.0)), c.a);
}

#endif

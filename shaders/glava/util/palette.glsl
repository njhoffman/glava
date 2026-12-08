/* Colors computed in the shader: include after the module's settings, which define COLOR_MODE, PALETTE (one to eight
   colors, comma separated) and PALETTE_PERIOD (seconds). palette_color(height, spectrum, level) gives the color of a
   fragment from its place in the bar (0 at the base, 1 at GRADIENT), the bar's place in the spectrum (0 low to 1 high)
   and the bar's own height on the height scale:

     HEIGHT    a gradient along each bar, as the modules always had
     SPECTRUM  each bar one color, across the palette from low to high frequencies
     LEVEL     each bar one color, by how high it is
     CYCLE     every bar the same color, moving through the palette (and back to the first) once a PALETTE_PERIOD
     HUE       the HEIGHT gradient with its hue turned through every color once a PALETTE_PERIOD

   BEAT_FLASH (0 to 1, 0 when the module's settings lack it) mixes every mode's color toward white by that much on a
   beat (the `beat` uniform), fading out after it. */

#ifndef _PALETTE_GLSL
#define _PALETTE_GLSL

#define HEIGHT   0
#define SPECTRUM 1
#define LEVEL    2
#define CYCLE    3
#define HUE      4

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
    return fract(time / p + fract(cycles * fract(timecycle / p)));
}

#ifndef BEAT_FLASH
#define BEAT_FLASH 0.0
#endif
#request uniform "beat" beat
uniform float beat; /* 1 on a beat, decaying to 0 */

const vec4 _palette[] = vec4[](PALETTE);

/* Every index is kept inside the array, even on a path a one-color palette never takes: a compiler that folds the
   constant length (NVIDIA's) rejects an index it can prove out of bounds, such as _palette[-1] */
#define _PALETTE_LAST (_palette.length() - 1)

/* along the palette, t in [0, 1] from the first color to the last */
vec4 palette_at(float t) {
    float f = clamp(t, 0.0, 1.0) * float(_PALETTE_LAST);
    int i = clamp(int(f), 0, max(_PALETTE_LAST - 1, 0));
    return mix(_palette[i], _palette[min(i + 1, _PALETTE_LAST)], clamp(f - float(i), 0.0, 1.0));
}

/* around the palette, t in [0, 1): the last color leads back to the first */
vec4 palette_loop(float t) {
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

vec4 palette_mode(float height, float spectrum, float level) {
    #if COLOR_MODE == SPECTRUM
    return palette_at(spectrum);
    #elif COLOR_MODE == LEVEL
    return palette_at(level);
    #elif COLOR_MODE == CYCLE
    return palette_loop(palette_phase());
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

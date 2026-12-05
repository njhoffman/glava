/* Colors computed in the shader: include after the module's settings, which define COLOR_MODE, PALETTE (one to eight
   colors, comma separated) and PALETTE_PERIOD (seconds). palette_color(height, spectrum, level) gives the color of a
   fragment from its place in the bar (0 at the base, 1 at GRADIENT), the bar's place in the spectrum (0 low to 1 high)
   and the bar's own height on the height scale:

     HEIGHT    a gradient along each bar, as the modules always had
     SPECTRUM  each bar one color, across the palette from low to high frequencies
     LEVEL     each bar one color, by how high it is
     CYCLE     every bar the same color, moving through the palette (and back to the first) once a PALETTE_PERIOD
     HUE       the HEIGHT gradient with its hue turned through every color once a PALETTE_PERIOD */

#ifndef _PALETTE_GLSL
#define _PALETTE_GLSL

#define HEIGHT   0
#define SPECTRUM 1
#define LEVEL    2
#define CYCLE    3
#define HUE      4

#request uniform "time" time
uniform float time; /* seconds (CYCLE, HUE) */

const vec4 _palette[] = vec4[](PALETTE);

/* along the palette, t in [0, 1] from the first color to the last */
vec4 palette_at(float t) {
    if (_palette.length() == 1)
        return _palette[0];
    float f = clamp(t, 0.0, 1.0) * float(_palette.length() - 1);
    int i = min(int(f), _palette.length() - 2);
    return mix(_palette[i], _palette[i + 1], f - float(i));
}

/* around the palette, t in [0, 1): the last color leads back to the first */
vec4 palette_loop(float t) {
    float f = fract(t) * float(_palette.length());
    int i = int(f) % _palette.length();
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

vec4 palette_color(float height, float spectrum, float level) {
    #if COLOR_MODE == SPECTRUM
    return palette_at(spectrum);
    #elif COLOR_MODE == LEVEL
    return palette_at(level);
    #elif COLOR_MODE == CYCLE
    return palette_loop(time / float(PALETTE_PERIOD));
    #elif COLOR_MODE == HUE
    return palette_hue(palette_at(height), 6.28318530718 * fract(time / float(PALETTE_PERIOD)));
    #else
    return palette_at(height);
    #endif
}

#endif

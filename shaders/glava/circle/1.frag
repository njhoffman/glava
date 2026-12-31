layout(pixel_center_integer) in vec4 gl_FragCoord;

#request uniform "screen" screen
uniform ivec2 screen;

#request uniform "audio_sz" audio_sz
uniform int audio_sz;

#include ":util/smooth.glsl"
#include "@circle.glsl"
#include ":circle.glsl"
#include ":util/palette.glsl"
#include ":util/ring.glsl"

#ifndef BASS_PULSE
#define BASS_PULSE 0.0
#endif
#ifndef CENTER_OFFSET_X
#define CENTER_OFFSET_X 0
#endif
#ifndef CENTER_OFFSET_Y
#define CENTER_OFFSET_Y 0
#endif
#request uniform "bass" bass
uniform float bass; /* 0-1 */

#request uniform "audio_l" audio_l
#request transform audio_l "fft"
uniform sampler1D audio_l;

#request uniform "audio_r" audio_r
#request transform audio_r "fft"
uniform sampler1D audio_r;

#include ":util/ringfx.glsl"

out vec4 fragment;

#define TWOPI 6.28318530718
#define PI 3.14159265359

/* This shader is based on radial.glsl, refer to it for more commentary */

/* the signed angle from the rotation's start, -PI to PI: positive is the left channel */
float circle_idx(float theta) {
    float idx = ring_index(theta, ROTATE);
    if (INVERT > 0)
        idx = -idx;
    return idx;
}

/* OUTLINE's place on the spectrum and level, for palette_color */
float c_pos, c_level;

float apply_smooth(float theta) {
    float idx = circle_idx(theta);
    float pos = abs(idx) / (PI + 0.001F);
    #define smooth_f(tex) smooth_audio(tex, audio_sz, pos)
    float v;
    if (idx > 0) v = smooth_f(audio_l);
    else         v = smooth_f(audio_r);
    v *= AMPLIFY * (1.0 + bass * max(float(BASS_SWELL), 0.0));
    #undef smooth_f
    return v;
}

/* The line's thickness: at least a pixel (setreference in a small window makes it less), or it breaks into dots;
   0 stays off */
#define LINE (float(C_LINE) > 0.0F ? max(float(C_LINE), 1.0F) : 0.0F)

void main() {
    fragment = vec4(0, 0, 0, 0);
    float
        dx = gl_FragCoord.x - (screen.x / 2) + CENTER_OFFSET_X,
        dy = gl_FragCoord.y - (screen.y / 2) + CENTER_OFFSET_Y;
    float theta = atan(dy, dx);
    fx_side(theta);
    float d = sqrt((dx * dx) + (dy * dy));
    float adv = (1.0F / d) * (LINE * 0.5);
    float
        adj0 = theta + adv,
        adj1 = theta - adv;
    float radius = C_RADIUS + bass * float(BASS_PULSE); /* the center, grown with the bass */
    float from_center = d;
    d -= radius;
    if (d < -(LINE / 2.0F)) {
        fragment = INNER;
        #if CENTER != NONE
        fragment = over(fx_center(vec2(dx, dy), from_center, radius), fragment);
        #endif
    } else {
        float v = apply_smooth(theta);
        c_pos   = abs(circle_idx(theta)) / (PI + 0.001F);
        c_level = clamp(v / max(float(AMPLIFY), 1.0F), 0.0F, 1.0F);
        
        adj0 = apply_smooth(adj0) - v;
        adj1 = apply_smooth(adj1) - v;
        
        float
            dmax = max(adj0, adj1),
            dmin = min(adj0, adj1);
        
        d -= v;
        #if C_FILL > 0
        #define BOUNDS (d < (LINE / 2.0F))
        #else
        #define BOUNDS (d > -(LINE / 2.0F) && d < (LINE / 2.0F)) || (d <= dmax && d >= dmin)
        #endif
        if (BOUNDS)  {
            fragment = OUTLINE;
        }
        #if BEAT_RING > 0
        fragment = over(fragment, fx_beat_ring(from_center, radius));
        #endif
    }
}

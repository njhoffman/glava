layout(pixel_center_integer) in vec4 gl_FragCoord;

#request uniform "screen" screen
uniform ivec2 screen;

#request uniform "audio_sz" audio_sz
uniform int audio_sz;

#include ":util/smooth.glsl"
#include "@halo.glsl"
#include ":halo.glsl"
#include ":util/palette.glsl"
#include ":util/ring.glsl"

#request uniform "bass" bass
uniform float bass; /* 0-1 */

#request uniform "audio_l" audio_l
#request transform audio_l "fft"
uniform sampler1D audio_l;

#request uniform "audio_r" audio_r
#request transform audio_r "fft"
uniform sampler1D audio_r;

out vec4 fragment;

#ifndef RING_AMPLIFY
#define RING_AMPLIFY 0.0
#endif
/* the module's names for what the effects take */
#define FX_COLOR(h, pos, level) halo_color(h, pos, level)
#define FX_LIFT RING_AMPLIFY
#define PARTICLE_GAIN AMPLIFY
vec4 halo_color(float h, float pos, float level) { return COLOR; }
#include ":util/ringfx.glsl"

void main() {
    vec2 at = vec2(gl_FragCoord.x - float(screen.x) / 2.0 + float(CENTER_OFFSET_X),
                   gl_FragCoord.y - float(screen.y) / 2.0 + float(CENTER_OFFSET_Y));
    fx_side(atan(at.y, at.x));
    float unit = 1.0; /* a pixel, in the ring's own measure */
    #if FIT > 0
    /* a window too small for the ring and the particles' whole rise draws them all smaller, by one factor, so they
       keep their proportions and stay on it; one that holds them draws them as set */
    {
        #if RISE == INWARD
        float extent = float(C_RADIUS) + float(BASS_PULSE);
        #else
        float extent = float(C_RADIUS) + float(BASS_PULSE) + float(SPREAD) * (1.0 + max(float(BASS_SWELL), 0.0));
        #endif
        extent += 0.4 * float(RING_AMPLIFY) + float(PARTICLE_SIZE) * (1.0 + float(BEAT_SWELL));
        /* from the center to the nearest edge; a center so far out that less than half of what a centered ring has is
           left is meant to be cut off, and keeps half the centered size */
        vec2 side = 0.5 * vec2(screen) - abs(vec2(float(CENTER_OFFSET_X), float(CENTER_OFFSET_Y)));
        float room = max(min(side.x, side.y), 0.25 * float(min(screen.x, screen.y)));
        unit = 1.0 / clamp(room / max(extent, 1.0), 0.05, 1.0);
        at *= unit;
    }
    #endif
    float d = length(at);
    float radius = float(C_RADIUS) + bass * float(BASS_PULSE);
    vec4 result = vec4(0.0);

    #if SMOKE > 0
    result = fx_smoke(at, d, radius);
    #endif
    #if CENTER != NONE
    result = over(fx_center(at, d, radius - float(C_LINE) * 0.5), result);
    #endif
    #if BEAT_RING > 0
    result = over(fx_beat_ring(d, radius), result);
    #endif
    #if PARTICLES > 0
    result = over(fx_particles(at, d, radius, RISE, float(SPREAD), PARTICLES), result);
    #endif

    /* the ring on top: a circle, or pushed out by the spectrum at each angle */
    float dist = abs(d - radius);
    if (float(RING_AMPLIFY) > 0.0 && d > 0.5) {
        float theta = atan(at.y, at.x), step_ = unit / d, pos;
        float here = fx_raw(theta, pos), prev = fx_raw(theta - step_, pos), next = fx_raw(theta + step_, pos);
        /* between its heights half a pixel either side, so a steep part stays one line */
        float lo = radius + float(RING_AMPLIFY) * min(here, 0.5 * (here + min(prev, next)));
        float hi = radius + float(RING_AMPLIFY) * max(here, 0.5 * (here + max(prev, next)));
        dist = max(max(lo - d, d - hi), 0.0);
    }
    /* shrunk to fit, it stays a pixel wide (or as thin as C_LINE has it), with a pixel's soft edge */
    float line = 0.5 * max(float(C_LINE), min(float(C_LINE), 1.0) * unit);
    float ring = 1.0 - smoothstep(line, line + unit, dist);
    if (ring > 0.0) {
        vec4 c = RING;
        result = over(vec4(c.rgb, c.a * ring), result);
    }
    fragment = result;
}

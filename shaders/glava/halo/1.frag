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

#define TWOPI 6.28318530718
#define PI 3.14159265359

float hash(float n) {
    return fract(sin(n * 12.9898) * 43758.5453);
}

/* The spectrum at a screen angle: the low end is at the angle -ROTATE (the bottom, by default), and from there round
   one way is the left channel and the other way the right, up to the high end opposite. pos is the place on the
   spectrum, 0 to 1. Any angle works: a particle's runs from 0 past 2 PI, outside atan's -PI to PI */
float spectrum_at(float angle, out float pos) {
    float idx = ring_index(angle, ROTATE);
    #if INVERT > 0
    idx = -idx;
    #endif
    pos = abs(idx) / (PI + 0.001);
    float v = idx > 0.0 ? smooth_audio(audio_l, audio_sz, pos) : smooth_audio(audio_r, audio_sz, pos);
    return clamp(v * float(AMPLIFY), 0.0, 1.0);
}

/* How far through its rise a particle with this life (seconds) and offset is: time wraps every timecycle seconds
   (cycles counts the wraps), so the phase is built from both and runs on smoothly across a wrap */
float rise_phase(float life, float offset) {
    return fract(cycles * fract(timecycle / life) + time / life + offset);
}

/* A continuous clock with period seconds, 0 to 1, built like rise_phase so it runs on across time's wrap */
float clock(float period) {
    return fract(cycles * fract(timecycle / period) + time / period);
}

/* Value noise and three octaves of it, for the smoke */
float noise(vec2 p) {
    vec2 i = floor(p), f = fract(p);
    f = f * f * (3.0 - 2.0 * f);
    float a = hash(dot(i, vec2(1.0, 57.0)));
    float b = hash(dot(i + vec2(1.0, 0.0), vec2(1.0, 57.0)));
    float c = hash(dot(i + vec2(0.0, 1.0), vec2(1.0, 57.0)));
    float d = hash(dot(i + vec2(1.0, 1.0), vec2(1.0, 57.0)));
    return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}
float fbm(vec2 p) {
    return 0.5 * noise(p) + 0.3 * noise(p * 2.03 + 17.0) + 0.2 * noise(p * 4.01 + 41.0);
}

/* src over dst, straight alpha */
vec4 over(vec4 src, vec4 dst) {
    float a = src.a + dst.a * (1.0 - src.a);
    if (a <= 0.0) return vec4(0.0);
    return vec4((src.rgb * src.a + dst.rgb * dst.a * (1.0 - src.a)) / a, a);
}

void main() {
    vec2 at = vec2(gl_FragCoord.x - float(screen.x) / 2.0 + float(CENTER_OFFSET_X),
                   gl_FragCoord.y - float(screen.y) / 2.0 + float(CENTER_OFFSET_Y));
    float d = length(at);
    float radius = float(C_RADIUS) + bass * float(BASS_PULSE);
    vec4 result = vec4(0.0);

    #if SMOKE > 0
    if (d > radius) {
        /* noise carried outward along the radius as time goes, thinning with the distance from the ring */
        float out_ = (d - radius) / float(SPREAD);
        vec2 dir = at / max(d, 1.0);
        /* two copies of the field, half a period apart, each carried outward through one 20 s period and faded
           in and out, so the drift loops without a jump (the raw time wraps every timecycle seconds) */
        float a = clock(20.0), b = fract(a + 0.5);
        vec2 p = at / float(PX(46.0));
        float field = mix(fbm(p - dir * a * 7.0), fbm(p - dir * b * 7.0 + 31.0), abs(2.0 * a - 1.0));
        float density = smoothstep(0.35, 0.85, field) * exp(-out_ * 1.8) * (0.4 + 0.6 * bass) * float(SMOKE) / 100.0;
        vec4 smoke = SMOKE_COLOR;
        result = vec4(smoke.rgb, smoke.a * clamp(density, 0.0, 1.0));
    }
    #endif

    /* the particles of this pixel's place on the ring and the places either side; none reach a pixel well inside the
       ring or past their rise, most of the window, which skips the loop */
    float sector_angle = TWOPI / float(SECTORS);
    float reach = float(PARTICLE_SIZE) * (1.0 + float(BEAT_SWELL));
    vec4 particles = vec4(0.0);
    float theta = d > 0.5 ? atan(at.y, at.x) : 0.0; /* atan(0, 0) is undefined */
    float here = floor(mod(theta, TWOPI) / sector_angle);
    if (d > radius - reach && d < radius + float(SPREAD) + reach)
    for (int s = -1; s <= 1; ++s) {
        float sector = mod(here + float(s), float(SECTORS));
        for (int k = 0; k < PARTICLES; ++k) {
            float id = sector * float(PARTICLES) + float(k);
            float life = max(float(PARTICLE_LIFE), 0.05) * (0.65 + 0.7 * hash(id + 0.31));
            float h = rise_phase(life, hash(id + 0.73));
            /* its angle on the ring, drifting a little sideways as it rises (under half a place, so the three
               places a pixel looks at still hold it) */
            float angle = (sector + hash(id + 0.17)) * sector_angle + (hash(id + 0.59) - 0.5) * h * sector_angle * 0.8;
            float r = radius + h * float(SPREAD);
            vec2 centre = vec2(cos(angle), sin(angle)) * r;
            /* no wider than 0.6 of a place at its distance: a particle drifts up to 0.4 of one sideways, and a pixel
               looks only one place either side, so a larger one would be cut off straight */
            float size = min(float(PARTICLE_SIZE) * (1.0 - 0.6 * h) * (1.0 + beat * float(BEAT_SWELL)),
                             0.6 * sector_angle * r);
            float cover = 1.0 - smoothstep(size * 0.45, size, distance(at, centre));
            if (cover <= 0.0) continue;
            float pos;
            float level = spectrum_at(angle, pos);
            float alpha = cover * sqrt(level) * (1.0 - h * h);
            if (alpha <= particles.a) continue;
            vec4 c = COLOR;
            particles = vec4(c.rgb, c.a * alpha);
        }
    }
    result = over(particles, result);

    /* the ring on top */
    float ring = 1.0 - smoothstep(float(C_LINE) * 0.5, float(C_LINE) * 0.5 + 1.0, abs(d - radius));
    if (ring > 0.0) {
        vec4 c = RING;
        result = over(vec4(c.rgb, c.a * ring), result);
    }
    fragment = result;
}

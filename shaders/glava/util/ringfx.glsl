/* Effects for the modules drawn round a ring (halo, radial, circle): particles and smoke off the ring, what fills its
   inside (CENTER), and a ring thrown off it on each beat (BEAT_RING). Include after the module's settings,
   util/smooth.glsl, util/palette.glsl, util/ring.glsl and its audio_l, audio_r, audio_sz and bass uniforms. Every
   effect is off unless the settings turn it on, and costs nothing then. Before it, a module may define

     FX_COLOR(h, pos, level)  a particle's color                     (palette_color)
     FX_LIFT                  how far the spectrum lifts the particles' start off the ring, pixels (0)
     FX_LEFT                  the sign of ring_index that is the left channel: 1.0, or radial's -1.0

   `at` is the pixel from the ring's center, d its length, radius the ring's: all in pixels. */

#ifndef _RINGFX_GLSL
#define _RINGFX_GLSL

/* settings a configuration copied from an older module file lacks */
#ifndef CENTER
#define CENTER NONE
#endif
#ifndef CENTER_COLOR
#define CENTER_COLOR palette_color(h, pos, level)
#endif
#ifndef CENTER_OPACITY
#define CENTER_OPACITY 0.8
#endif
#ifndef CENTER_AMPLIFY
#define CENTER_AMPLIFY 1.0
#endif
#ifndef BEAT_RING
#define BEAT_RING 0
#endif
#ifndef PARTICLES
#define PARTICLES 0
#endif
#ifndef SECTORS
#define SECTORS 72
#endif
#ifndef SPREAD
#define SPREAD 120.0
#endif
#ifndef PARTICLE_SIZE
#define PARTICLE_SIZE 5.5
#endif
#ifndef PARTICLE_LIFE
#define PARTICLE_LIFE 2.4
#endif
#ifndef PARTICLE_GAIN
#define PARTICLE_GAIN 10.0
#endif
#ifndef PARTICLE_SHAPE
#define PARTICLE_SHAPE DOT
#endif
#ifndef RISE
#define RISE OUTWARD
#endif
#ifndef BEAT_SWELL
#define BEAT_SWELL 0.6
#endif
#ifndef BASS_SWELL
#define BASS_SWELL 0.0
#endif
#ifndef SMOKE
#define SMOKE 0
#endif
#ifndef SMOKE_COLOR
#define SMOKE_COLOR palette_color(1.0, 1.0, 1.0)
#endif
#ifndef SMOKE_SPEED
#define SMOKE_SPEED 1.0
#endif
#ifndef SMOKE_SCALE
#define SMOKE_SCALE 46.0
#endif
#ifndef FX_COLOR
#define FX_COLOR(h, pos, level) palette_color(h, pos, level)
#endif
#ifndef FX_LIFT
#define FX_LIFT 0.0
#endif
#ifndef FX_LEFT
#define FX_LEFT 1.0
#endif

/* RISE, PARTICLE_SHAPE and CENTER values */
#define OUTWARD 1
#define INWARD -1
#define DOT 0
#define STREAK 1
#define NONE 0
#define ORB 1
#define RIPPLES 2
#define WAVE 3
#define SCOPE 4
#define MIST 5
#define SPARKS 6
#define MINIBARS 7

/* for ROTATE's (PI / 2); util/smooth.glsl undefines its own */
#ifndef PI
#define PI 3.14159265359
#endif
#define FX_PI 3.14159265359
#define FX_TWOPI 6.28318530718

float hash(float n) {
    return fract(sin(n * 12.9898) * 43758.5453);
}

/* The channel at a screen angle, for COLOR_MODE CHANNELS: modules set it for their pixel before they take a color */
void fx_side(float angle) {
    float idx = ring_index(angle, ROTATE) * float(FX_LEFT);
    #if INVERT > 0
    idx = -idx;
    #endif
    palette_right = idx <= 0.0;
}

/* The spectrum at a screen angle, as the modules draw it: the low end is at the angle -ROTATE (the bottom, by
   default), and from there round one way is the left channel and the other way the right, up to the high end
   opposite. pos is the place on the spectrum, 0 to 1. Any angle works: a particle's runs from 0 past 2 PI, outside
   atan's -PI to PI */
float fx_raw(float angle, out float pos) {
    float idx = ring_index(angle, ROTATE) * float(FX_LEFT);
    #if INVERT > 0
    idx = -idx;
    #endif
    pos = abs(idx) / (FX_PI + 0.001);
    palette_right = idx <= 0.0; /* COLOR_MODE CHANNELS: a color taken next is this channel's */
    return idx > 0.0 ? smooth_audio(audio_l, audio_sz, pos) : smooth_audio(audio_r, audio_sz, pos);
}

/* A continuous clock with period seconds, 0 to 1. time wraps every timecycle seconds (cycles counts the wraps), so
   the phase is built from both and runs on smoothly across a wrap */
float clock(float period) {
    return fract(cycles * fract(timecycle / period) + time / period);
}

/* Value noise and three octaves of it */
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

#if SMOKE > 0
/* Smoke drifting off the ring */
vec4 fx_smoke(vec2 at, float d, float radius) {
    if (d <= radius) return vec4(0.0);
    /* noise carried outward along the radius as time goes, thinning with the distance from the ring */
    float out_ = (d - radius) / max(float(SPREAD), 1.0);
    vec2 dir = at / max(d, 1.0);
    /* two copies of the field, half a period apart, each carried outward through one 20 s period and faded
       in and out, so the drift loops without a jump (the raw time wraps every timecycle seconds) */
    float a = clock(20.0), b = fract(a + 0.5);
    vec2 p = at / max(float(SMOKE_SCALE), 1.0);
    float run = 7.0 * max(float(SMOKE_SPEED), 0.0); /* noise cells a copy is carried in its period */
    float field = mix(fbm(p - dir * a * run), fbm(p - dir * b * run + 31.0), abs(2.0 * a - 1.0));
    float density = smoothstep(0.35, 0.85, field) * exp(-out_ * 1.8) * (0.4 + 0.6 * bass) * float(SMOKE) / 100.0;
    vec4 smoke = SMOKE_COLOR;
    return vec4(smoke.rgb, smoke.a * clamp(density, 0.0, 1.0));
}
#endif

/* Particles rising from places round the ring, way OUTWARD or INWARD, `spread` pixels, `each` at a place. Nothing is
   kept between frames: every particle's path comes from the time alone, so it runs on any driver. A particle is as
   bright as the spectrum at its angle; the beat swells it and the bass (BASS_SWELL) sends it further. */
vec4 fx_particles(vec2 at, float d, float radius, int way, float spread, int each) {
    float sector_angle = FX_TWOPI / float(SECTORS);
    float reach = float(PARTICLE_SIZE) * (1.0 + float(BEAT_SWELL));
    #if PARTICLE_SHAPE == STREAK
    reach *= 3.0;
    #endif
    spread *= 1.0 + bass * max(float(BASS_SWELL), 0.0);
    float lift = way == OUTWARD ? float(FX_LIFT) : 0.0;
    vec4 particles = vec4(0.0);
    /* none reach a pixel well inside the ring or past their rise, most of the window */
    if (way == INWARD ? d >= radius + reach : (d <= radius - reach || d >= radius + spread + lift + reach))
        return particles;
    float theta = d > 0.5 ? atan(at.y, at.x) : 0.0; /* atan(0, 0) is undefined */
    float here = floor(mod(theta, FX_TWOPI) / sector_angle);
    /* the particles of this pixel's place on the ring and the places either side */
    for (int s = -1; s <= 1; ++s) {
        float sector = mod(here + float(s), float(SECTORS));
        for (int k = 0; k < each; ++k) {
            float id = sector * float(each) + float(k);
            float life = max(float(PARTICLE_LIFE), 0.05) * (0.65 + 0.7 * hash(id + 0.31));
            float h = fract(cycles * fract(timecycle / life) + time / life + hash(id + 0.73)); /* how far it has risen */
            /* its angle on the ring, drifting a little sideways as it rises (under half a place, so the three
               places a pixel looks at still hold it) */
            float angle = (sector + hash(id + 0.17)) * sector_angle + (hash(id + 0.59) - 0.5) * h * sector_angle * 0.8;
            float pos;
            float r = way == INWARD ? radius - h * min(spread, radius) /* at most to the center, as it fades */
                                    : radius + h * spread;
            if (lift > 0.0)
                r += lift * min(fx_raw(angle, pos), 1.0);
            vec2 dir = vec2(cos(angle), sin(angle)); /* the direction it rises in, from the center */
            vec2 centre = dir * r;
            /* no wider than 0.6 of a place at its distance: a particle drifts up to 0.4 of one sideways, and a pixel
               looks only one place either side, so a larger one would be cut off straight */
            float size = min(float(PARTICLE_SIZE) * (1.0 - 0.6 * h) * (1.0 + beat * float(BEAT_SWELL)),
                             0.6 * sector_angle * r);
            #if PARTICLE_SHAPE == STREAK
            /* along the way it goes the distance counts a third: three times as long as wide */
            vec2 off = at - centre;
            float along  = dot(off, dir);
            float across = length(off - dir * along);
            float dist   = length(vec2(across, along / 3.0));
            #else
            float dist = distance(at, centre);
            #endif
            float cover = 1.0 - smoothstep(size * 0.45, size, dist);
            if (cover <= 0.0) continue;
            float level = clamp(fx_raw(angle, pos) * float(PARTICLE_GAIN), 0.0, 1.0);
            float alpha = cover * sqrt(level) * (1.0 - h * h);
            if (alpha <= particles.a) continue;
            vec4 c = FX_COLOR(h, pos, level);
            particles = vec4(c.rgb, c.a * alpha);
        }
    }
    fx_side(theta); /* back to the pixel's own channel */
    return particles;
}

#if BEAT_RING > 0
/* A ring thrown off on each beat, fading as it goes SPREAD pixels. The beat uniform falls from 1 to 0, so it is the
   clock: its fourth root makes the fall of a tenth of a second last long enough to see */
vec4 fx_beat_ring(float d, float radius) {
    if (beat <= 0.001) return vec4(0.0);
    float left = sqrt(sqrt(beat));
    float r = radius + (1.0 - left) * float(SPREAD) * 1.2;
    float line = 1.0 - smoothstep(1.0, 4.0 + 10.0 * (1.0 - left), abs(d - r));
    vec4 c = FX_COLOR(1.0 - left, 0.0, 1.0);
    return vec4(c.rgb, c.a * line * left * left * float(BEAT_RING) / 100.0);
}
#endif

#if CENTER != NONE
#if CENTER == WAVE || CENTER == SCOPE
#request uniform "wave_l" wave_l
uniform sampler1D wave_l;
#request uniform "wave_r" wave_r
uniform sampler1D wave_r;

/* how far pixel-sized y is from a curve through lo and hi (its heights half a pixel either side) */
float fx_curve(float y, float a, float b) {
    return max(max(min(a, b) - y, y - max(a, b)), 0.0);
}
#endif

#if CENTER == WAVE
float fx_wave(float x) {
    float s = texture(wave_l, x * 0.5 + 0.5).r + texture(wave_r, x * 0.5 + 0.5).r - 1.0;
    return clamp(s * float(CENTER_AMPLIFY), -1.0, 1.0) * 0.75 * (1.0 - x * x);
}
#elif CENTER == SCOPE
/* the left channel round one side, the right round the other, pinched to nothing where they meet */
float fx_scope(float angle) {
    float idx = ring_index(angle, ROTATE) * float(FX_LEFT);
    #if INVERT > 0
    idx = -idx;
    #endif
    float t = abs(idx) / FX_PI;
    float s = (idx > 0.0 ? texture(wave_l, t).r : texture(wave_r, t).r) * 2.0 - 1.0;
    float pinch = min(1.0, 8.0 * min(t, 1.0 - t));
    return 0.5 + 0.12 * bass + clamp(s * float(CENTER_AMPLIFY), -1.0, 1.0) * 0.32 * pinch;
}
#endif

/* The inside of the ring */
vec4 fx_center(vec2 at, float d, float radius) {
    if (d >= radius || radius < 1.0) return vec4(0.0);
    #if CENTER == SPARKS
    vec4 sparks = fx_particles(at, d, radius, INWARD, radius, 3);
    return vec4(sparks.rgb, sparks.a * float(CENTER_OPACITY));
    #else
    vec2  u = at / radius;    /* the pixel with the ring at 1 */
    float q = d / radius;     /* how far out it is, 0 to 1 */
    float px = 1.0 / radius;  /* a pixel */
    float a = 0.0, h = q, level = bass;
    float theta = d > 0.5 ? atan(at.y, at.x) : 0.0;
    float pos = abs(ring_index(theta, ROTATE)) / FX_PI;
    #if CENTER == ORB
    /* a glowing ball the bass and the beat swell */
    float r0 = 0.36 + 0.36 * bass + 0.14 * beat;
    a = exp(-2.0 * q * q / (r0 * r0)) * (0.55 + 0.45 * bass);
    h = clamp(q / (2.0 * r0), 0.0, 1.0);
    #elif CENTER == RIPPLES
    /* rings sent out from the middle, bright with the bass, and one more on a beat */
    a = pow(0.5 + 0.5 * cos(FX_TWOPI * (q * 3.0 - 6.0 * clock(8.0))), 8.0) * (1.0 - 0.5 * q) * (0.12 + 0.88 * bass);
    float left = sqrt(sqrt(beat));
    a = max(a, left * (1.0 - smoothstep(0.02, 0.08, abs(q - (1.0 - left)))));
    #elif CENTER == WAVE
    /* the waveform across the ring, both channels mixed */
    float dist = fx_curve(u.y, fx_wave(u.x - px), fx_wave(u.x + px)) * radius;
    a = max(1.0 - smoothstep(0.6, 2.0, dist), 0.35 * exp(-dist / 6.0));
    pos = abs(u.x);
    h = abs(u.y);
    #elif CENTER == SCOPE
    /* the waveform bent round a smaller ring */
    float dist = fx_curve(q, fx_scope(theta - 1.0 / max(d, 1.0)), fx_scope(theta + 1.0 / max(d, 1.0))) * radius;
    a = max(1.0 - smoothstep(0.6, 2.0, dist), 0.35 * exp(-dist / 6.0));
    #elif CENTER == MIST
    /* smoke turning inside the ring, thicker with the bass; whole turns a period, so it loops without a jump */
    float turn = FX_TWOPI * clock(48.0) + (1.0 - q) * 1.6;
    vec2  p = mat2(cos(turn), sin(turn), -sin(turn), cos(turn)) * u * 2.4 + 20.0;
    float way = FX_TWOPI * clock(19.0);
    vec2  off = 1.2 * vec2(cos(way), sin(way));
    float f = fbm(p + off + 1.8 * fbm(p * 1.3 - off.yx));
    a = smoothstep(0.30, 0.75, f) * (0.40 + 0.60 * bass);
    h = f;
    #elif CENTER == MINIBARS
    /* a small spectrum, lows in the middle, each channel on the side the ring has it (ROTATE's PI / 2, INVERT); each
       bar both ways from the middle */
    float cell = u.x * 11.0;
    float bar = (floor(cell) + 0.5) / 11.0;
    pos = min(abs(bar), 0.999);
    float left_side = bar * float(FX_LEFT);
    #if INVERT > 0
    left_side = -left_side;
    #endif
    palette_right = left_side <= 0.0;
    float v = left_side > 0.0 ? smooth_audio(audio_l, audio_sz, pos) : smooth_audio(audio_r, audio_sz, pos);
    float top = max(v * 1.6 * float(CENTER_AMPLIFY) * (1.0 + bass * max(float(BASS_SWELL), 0.0)), 0.015);
    top = min(top, 0.85 * sqrt(max(1.0 - bar * bar, 0.0)));
    float inside = 0.5 - abs(fract(cell) - 0.5); /* from the cell's edge */
    a = smoothstep(0.10, 0.10 + 11.0 * px, inside) * (1.0 - smoothstep(top, top + px, abs(u.y)));
    h = abs(u.y);
    level = clamp(v, 0.0, 1.0);
    #endif
    a *= 1.0 - smoothstep(0.90, 0.99, q); /* off before the ring */
    vec4 c = CENTER_COLOR;
    return vec4(c.rgb, c.a * clamp(a * float(CENTER_OPACITY), 0.0, 1.0));
    #endif
}
#endif

#endif

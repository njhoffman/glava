in vec4 gl_FragCoord;

#request uniform "screen" screen
uniform ivec2 screen;

#request uniform "audio_sz" audio_sz
uniform int audio_sz;

#include ":util/smooth.glsl"
#include "@radial.glsl"
#include ":radial.glsl"
#include ":util/palette.glsl"
#include ":util/ring.glsl"

#ifndef BASS_PULSE
#define BASS_PULSE 0.0
#endif
#request uniform "bass" bass
uniform float bass; /* 0-1 */

#request uniform "audio_l" audio_l
#request transform audio_l "fft"
uniform sampler1D audio_l;

#request uniform "audio_r" audio_r
#request transform audio_r "fft"
uniform sampler1D audio_r;

/* the module's names for what the effects take */
#define FX_COLOR(h, pos, level) radial_particle_color(h, pos, level)
#define FX_LEFT -1.0
#ifndef PARTICLE_LIFT
#define PARTICLE_LIFT 0.6
#endif
/* with the bars' own BASS_SWELL, so PARTICLE_LIFT 1 stays at their tips */
#define FX_LIFT (float(AMPLIFY) * float(PARTICLE_LIFT) * (1.0 + bass * max(float(BASS_SWELL), 0.0)))
#ifndef PARTICLE_COLOR
#define PARTICLE_COLOR palette_color(h, pos, level)
#endif
vec4 radial_particle_color(float h, float pos, float level) { return PARTICLE_COLOR; }
#include ":util/ringfx.glsl"

out vec4 fragment;

#define TWOPI 6.28318530718
#define PI 3.14159265359

/* Below a pixel and a half (setreference in a small window) the soft edges leave gaps in the ring and the bars;
   0 stays off */
#define WHOLE(v) (float(v) > 0.0F ? max(float(v), 1.5F) : 0.0F)
#define LINE WHOLE(C_LINE)
#define WIDTH WHOLE(BAR_WIDTH)

void radial() {
    
    #if _USE_ALPHA > 0
    #define APPLY_FRAG(f, c) f = vec4(f.rgb * f.a + c.rgb * (1 - clamp(f.a, 0, 1)), max(c.a, f.a))
    fragment = #00000000;
    #else
    #define APPLY_FRAG(f, c) f = c
    fragment = vec4(0.0);
    #endif
    
    /* To handle jagged edges, we alias in the shader by using alpha layer blending.
       Alpha layer blending is only applied when `xroot` transparency is enabled. */
    
    float /* translate (x, y) to use (0, 0) as the center of the screen */
        dx = gl_FragCoord.x - (screen.x / 2) + CENTER_OFFSET_X,
        dy = gl_FragCoord.y - (screen.y / 2) + CENTER_OFFSET_Y;
    float theta = atan(dy, dx); /* fragment angle with the center of the screen as the origin */
    fx_side(theta);
    float d = sqrt((dx * dx) + (dy * dy)); /* distance */
    float radius = C_RADIUS + bass * float(BASS_PULSE); /* the center, grown with the bass */
    if (d > radius - (LINE / 2.0F) && d < radius + (LINE / 2.0F)) {
        APPLY_FRAG(fragment, OUTLINE);
        #if _USE_ALPHA > 0
        fragment.a *= clamp(((LINE / 2.0) - abs(radius - d)) * C_ALIAS_FACTOR, 0, 1);
        #else
        return; /* return immediately if there is no alpha blending available */
        #endif
    }
    if (d > radius) {
        const int side = max(int(NBARS) / 2, 1);       /* bars on each side, a whole number: an odd NBARS is one less */
        const float section = PI / float(side);        /* range (radians) for each bar */
        const float center = section / 2.0F;           /* center line angle */
        float idx = ring_index(theta, ROTATE);         /* position (radians) in texture, [-pi, pi) */
        float m = mod(idx, section);                   /* position in section (radians); of idx, so ROTATE turns the
                                                          bars with their values and never cuts one in two */
        float ym = d * sin(center - m);                /* distance from center line (cartesian coords) */
        if (abs(ym) < WIDTH / 2.0) {        /* if within width, draw audio */
            #if INVERT == 0
            idx = -idx;                                /* Invert if needed */
            #endif
            float pos = min(int(abs(idx) / section), side - 1) / float(side); /* bar position, [0, 1) */
            #define smooth_f(tex) smooth_audio(tex, audio_sz, pos)         /* smooth function format */
            float v;
            if (idx > 0) v = smooth_f(audio_l);                            /* left buffer */
            else         v = smooth_f(audio_r);                            /* right buffer */
            v *= AMPLIFY * (1.0 + bass * max(float(BASS_SWELL), 0.0)); /* amplify */
            #undef smooth_f
            /* offset to fragment distance from inner circle */
            #if _USE_ALPHA > 0
            #define ALIAS_FACTOR clamp(((WIDTH / 2.0) - abs(ym)) * BAR_ALIAS_FACTOR, 0.0, 1.0)
            d -= radius; /* start bar overlapping the inner circle for blending */
            #else
            #define ALIAS_FACTOR 1
            d -= radius + (LINE / 2.0F); /* start bar after circle */
            #endif
            if (d <= v - BAR_OUTLINE_WIDTH) {
                vec4 r;
                #if BAR_OUTLINE_WIDTH > 0
                if (abs(ym) < (WIDTH / 2.0) - BAR_OUTLINE_WIDTH)
                    r = COLOR;
                else
                    r = BAR_OUTLINE;
                #else
                r = COLOR;
                #endif
                #if _USE_ALPHA > 0
                r.a *= ALIAS_FACTOR;
                #endif
                APPLY_FRAG(fragment, r);
                return;
            }
            #if BAR_OUTLINE_WIDTH > 0
            if (d <= v) {
                #if _USE_ALPHA > 0
                vec4 r = BAR_OUTLINE;
                r.a *= ALIAS_FACTOR;
                APPLY_FRAG(fragment, r);
                #else
                APPLY_FRAG(fragment, BAR_OUTLINE);
                #endif
                return;
            }
            #endif
        }
    }
}

void main() {
    radial();

    /* the effects, under the bars and the ring */
    #if CENTER != NONE || BEAT_RING > 0 || PARTICLES > 0 || SMOKE > 0
    vec2 at = vec2(gl_FragCoord.x - (screen.x / 2) + CENTER_OFFSET_X, gl_FragCoord.y - (screen.y / 2) + CENTER_OFFSET_Y);
    float d = length(at);
    float radius = C_RADIUS + bass * float(BASS_PULSE);
    vec4 under = vec4(0.0);
    #if SMOKE > 0
    under = fx_smoke(at, d, radius);
    #endif
    #if BEAT_RING > 0
    under = over(fx_beat_ring(d, radius), under);
    #endif
    #if CENTER != NONE
    under = over(fx_center(at, d, radius - LINE * 0.5), under);
    #endif
    #if PARTICLES > 0
    under = over(fx_particles(at, d, radius, OUTWARD, float(SPREAD), PARTICLES), under);
    #endif
    fragment = over(fragment, under);
    #endif
}

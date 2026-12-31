in vec4 gl_FragCoord;

#request uniform "screen" screen
uniform ivec2 screen;

#request uniform "audio_sz" audio_sz
uniform int audio_sz;

#include "@bars.glsl"
#include ":bars.glsl"
#include ":util/palette.glsl"
#include ":util/orient.glsl"

#ifndef BASS_SWELL
#define BASS_SWELL 0.0
#endif
#request uniform "bass" bass
uniform float bass; /* 0-1 */

#request uniform "audio_l" audio_l
#request transform audio_l "fft"
uniform sampler1D audio_l;

#request uniform "audio_r" audio_r
#request transform audio_r "fft"
uniform sampler1D audio_r;

out vec4 fragment;
#include ":util/smooth.glsl"

#define TWOPI 6.28318530718
#define PI 3.14159265359

#if DISABLE_MONO == 1
#define _CHANNELS 2
#endif

void main() {

    #if _CHANNELS == 2
    float dx = (AREA_POS.x - (AREA.x / 2));
    #else
    #if INVERT == 1
    float dx = AREA.x - AREA_POS.x;
    #else
    float dx = AREA_POS.x;
    #endif
    #endif
    #if FLIP == 0
    float d = AREA_POS.y;
    #else
    float d = AREA.y - AREA_POS.y;
    #endif
    /* whole pixels, both: with setreference they are fractions, and a bar rounded alone would cover its gap */
    float bar = max(floor(float(BAR_WIDTH) + 0.5F), 1.0F);
    float gap = float(BAR_GAP) > 0.0F ? max(floor(float(BAR_GAP) + 0.5F), 1.0F) : 0.0F;
    float section = bar + gap;              /* size of section for each bar (including gap) */
    float center =  section / 2.0F;         /* half section, distance to center             */
    float m = abs(mod(dx, section));        /* position in section                          */
    float md = m - center;                  /* position in section from center line         */
    float nbars = max(floor((AREA.x * 0.5F) / section), 1.0F) * 2; /* at least one a side, cut off by a narrow window */
    float p, s;
    if (md < ceil(bar / 2) && md >= -floor(bar / 2)) {  /* if not in gap */
        s = dx / section;
        p = (sign(s) == 1.0 ? ceil(s) : floor(s));                    /* bar number: 1..N, or -1..-N */
        /* index the center of the bar: (k - 0.5) / N keeps the outermost bar inside [-1, 1]; adding an
           offset to k / N pushed it past 1, so it was culled and left a gap at the edges (upstream #215) */
        p -= sign(p) * 0.5F;
        #if _CHANNELS == 2
        p /= float(nbars / 2);
        #else
        p /= float(nbars);
        #endif
        /* Apply smooth function and index texture */
        #define smooth_f(tex, p) smooth_audio(tex, audio_sz, p)
        float v;
        /* ignore out of bounds values */
        if (p > 1.0F || p < -1.0F) {
            fragment = vec4(0, 0, 0, 0);
            return;
        }
        /* handle user options and store result of indexing in 'v' */
        if (p > 0.0F) {
            #if DIRECTION == 1
            p = 1.0F - p;
            #endif
            #if _CHANNELS == 1
            v = smooth_f(audio_l, p);
            #elif INVERT > 0 
            v = smooth_f(audio_l, p);
            #else
            v = smooth_f(audio_r, p);
            palette_right = true;
            #endif
        } else {
            p = abs(p);
            #if DIRECTION == 1
            p = 1.0F - p;
            #endif
            #if _CHANNELS == 1
            v = smooth_f(audio_l, p);
            #elif INVERT > 0
            v = smooth_f(audio_r, p);
            palette_right = true;
            #else
            v = smooth_f(audio_l, p);
            #endif
        }
        #undef smooth_f

        v *= AMPLIFY * (1.0 + bass * max(float(BASS_SWELL), 0.0)); /* amplify result */
        if (d < v - BAR_OUTLINE_WIDTH) { /* if within range of the reported frequency, draw */
            #if BAR_OUTLINE_WIDTH > 0
            if (md < ceil(bar / 2) - BAR_OUTLINE_WIDTH && md >= -floor(bar / 2) + BAR_OUTLINE_WIDTH)
                fragment = COLOR;
            else
                fragment = BAR_OUTLINE;
            #else
            fragment = COLOR;
            #endif
            return;
        }
        
        #if BAR_OUTLINE_WIDTH > 0
        if (d <= v) {
            fragment = BAR_OUTLINE;
            return;
        }
        #endif
    }
    fragment = vec4(0, 0, 0, 0); /* default frag color */
}

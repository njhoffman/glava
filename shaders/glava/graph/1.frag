
layout(pixel_center_integer) in vec4 gl_FragCoord;

#request uniform "screen" screen
uniform ivec2 screen; /* screen dimensions */

#request uniform "audio_sz" audio_sz
uniform int audio_sz;

/* When we transform our audio, it goes through the following steps. Requesting the
   "fft" transform applies all of them; requesting "window", "gravity" or "avg"
   explicitly is deprecated (a no-op with a warning).
   
   "window"
       First, apply a window function to taper off the ends of the spectrum, helping
       avoid artifacts in the FFT output.
   
   "fft"
       Apply the Fast Fourier Transform algorithm to separate raw audio data (waves)
       into their respective spectrums.
   
   "fft"
       As part of the FFT process, we return spectrum magnitude on a log(n) scale,
       as this is how the (decibel) dB scale functions.
       
   "gravity"
       To help make our data more pleasing to look at, we apply our data received over
       time to a buffer, taking the max of either the existing value in the buffer or
       the data from the input. We then reduce the data by the 'gravity step', and
       return the storage buffer.
       
       This makes frequent and abrupt changes in frequency less distracting, and keeps
       short frequency responses on the screen longer.
       
   "avg"
       As a final step, we take the average of several data frames (specified by
       'setavgframes') and return the result to further help smooth the resulting
       animation. In order to mitigate abrupt changes to the average, the values
       at each end of the average buffer can be weighted less with a window function
       (the same window function used at the start of this step!). It can be disabled
       with 'setavgwindow'.
*/

#include ":util/smooth.glsl"
#include "@graph.glsl"
#include ":graph.glsl"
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

/* distance from center */
#define CDIST (abs((AREA.x / 2) - AREA_POS.x) / AREA.x)
/* distance from sides (far) */
#define FDIST (min(AREA_POS.x, AREA.x - AREA_POS.x) / AREA.x)

#if DIRECTION < 0
#define LEFT_IDX (AREA_POS.x)
#define RIGHT_IDX (-AREA_POS.x + AREA.x)
/* distance from base frequencies */
#define BDIST FDIST
/* distance from high frequencies */
#define HDIST CDIST
#else
#define LEFT_IDX (half_w - AREA_POS.x)
#define RIGHT_IDX (AREA_POS.x - half_w)
#define BDIST CDIST
#define HDIST FDIST
#endif

#define TWOPI 6.28318530718

#ifndef DISABLE_MONO
#define DISABLE_MONO 0
#endif
/* setmirror's mono (both channels mixed): one spectrum across the whole width, lows on the left, as bars */
#if _CHANNELS == 1 && DISABLE_MONO == 0
#define _MONO 1
#else
#define _MONO 0
#endif

float half_w;
float middle;
highp float pixel; /* 1 / AREA.x, set in main: a global's initializer must be constant (GLSL 3.30) */

float get_line_height(in sampler1D tex, float idx) {
    float s = smooth_audio_adj(tex, audio_sz, idx / half_w, pixel);
    /* scale the data upwards so we can see it */
    s *= VSCALE * (1.0 + bass * max(float(BASS_SWELL), 0.0));
    /* clamp far ends of the screen down to make the ends of the graph smoother */

    #if _MONO == 1
    float fact = 1.0F; /* no middle, where two halves would meet */
    #else
    float fact = clamp((abs((AREA.x / 2) - AREA_POS.x) / AREA.x) * 48, 0.0F, 1.0F);
    #endif
    #if JOIN_CHANNELS > 0
    fact = -2 * pow(fact, 3) + 3 * pow(fact, 2);    /* To avoid spikes */
    s = fact * s + (1 - fact) * middle;
    #else
    s *= fact;
    #endif

    s *= clamp((min(AREA_POS.x, AREA.x - AREA_POS.x) / AREA.x) * 48, 0.0F, 1.0F);

    return s;
}

void render_side(in sampler1D tex, float idx) {
    float s = get_line_height(tex, idx);

    /* and finally set fragment color if we are in range */
    #if INVERT > 0
    float d = float(AREA.y) - AREA_POS.y;
    #else
    float d = AREA_POS.y;
    #endif
    #define pos d
    if (pos + 1.5 <= s) {
        fragment = COLOR;
    } else {
        fragment = vec4(0, 0, 0, 0);
    }
}

void main() {
    half_w = (AREA.x / 2);
    pixel  = 1.0F / float(AREA.x);

    #if JOIN_CHANNELS > 0 && _MONO == 0
    /* the bin both channels show at the center: the lows, or with DIRECTION -1 the highs */
    #if DIRECTION < 0
    #define _JOIN_AT 1.0
    #else
    #define _JOIN_AT 0.0
    #endif
    middle = VSCALE * (1.0 + bass * max(float(BASS_SWELL), 0.0)) * (smooth_audio_adj(audio_l, audio_sz, _JOIN_AT, pixel)
                       + smooth_audio_adj(audio_r, audio_sz, _JOIN_AT, pixel)) / 2;
    #endif

    #if _MONO == 1
    /* idx / half_w: lows at the left edge to highs at the right; DIRECTION -1 the other way, as bars' DIRECTION 1 */
    #if DIRECTION < 0
    render_side(audio_l, (AREA.x - AREA_POS.x) * 0.5);
    #else
    render_side(audio_l, AREA_POS.x * 0.5);
    #endif
    #else
    if (AREA_POS.x < half_w) {
        render_side(audio_l, LEFT_IDX);
    } else {
        palette_right = true;
        render_side(audio_r, RIGHT_IDX);
    }
    #endif
}

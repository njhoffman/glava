
layout(pixel_center_integer) in vec4 gl_FragCoord;

#request uniform "screen" screen
uniform ivec2     screen; /* screen dimensions */

#request uniform "audio_l" audio_l
#request transform audio_l "wrange"
uniform sampler1D audio_l;

out vec4 fragment;

#include "@wave.glsl"
#include ":wave.glsl"
#include ":util/palette.glsl"
#include ":util/orient.glsl"

/* the sample under a column; the first and last columns' neighbours stay inside the window, where the texture would
   wrap to the other end and draw a line across */
#define index(offset) ((texture(audio_l, clamp(AREA_POS.x + offset, 0.0, AREA.x - 1.0) / AREA.x).r - 0.5) * AMPLIFY) + 0.5F

void main() {
    float
        os   = index(0),
        adj0 = index(-1),
        adj1 = index(1);
    float
        s0 = adj0 - os,
        s1 = adj1 - os;
    float
        dmax = max(s0, s1),
        dmin = min(s0, s1);
    
    float s = (os + (AREA.y * 0.5F) - 0.5F); /* center to screen coords */
    float diff = AREA_POS.y - s;
    if (abs(diff) < clamp(abs(s - (AREA.y * 0.5)) * 6, MIN_THICKNESS, MAX_THICKNESS)
        || (diff <= dmax && diff >= dmin)) {
        /* brighter away from the center line; the color's alpha stays its own */
        vec4 base = BASE_COLOR;
        fragment = vec4(base.rgb + abs((AREA.y * 0.5F) - s) * 0.02, base.a);
    } else {
        fragment = vec4(0, 0, 0, 0);
    }
}

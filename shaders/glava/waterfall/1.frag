/* The history: this pass's own output of the frame before (`last`), with the rows of time that have passed since
   written over the oldest. The rows are a ring, so nothing moves and nothing blurs; 2.frag turns it the right way
   round. Row 0 holds which row is the newest; the others the left and right channel's level, across the spectrum. */

in vec4 gl_FragCoord;
out vec4 fragment;

#request uniform "screen" screen
uniform ivec2 screen;

#request uniform "last" last
uniform sampler2D last;

#request uniform "time" time
uniform float time;
#request uniform "cycles" cycles
uniform float cycles;
#request uniform "timecycle" timecycle
uniform float timecycle;

#request uniform "audio_sz" audio_sz
uniform int audio_sz;
#request uniform "audio_l" audio_l
#request transform audio_l "fft"
uniform sampler1D audio_l;
#request uniform "audio_r" audio_r
#request transform audio_r "fft"
uniform sampler1D audio_r;

#define LEFT  0
#define RIGHT 1
#define MIX   2

#include ":util/smooth.glsl"
#include "@waterfall.glsl"
#include ":waterfall.glsl"
#include ":util/orient.glsl"

void main() {
    ivec2 p = ivec2(AREA_POS);
    int rows = max(AREA.y - 1, 1);
    float n = float(rows), speed = max(float(SCROLL_SPEED), 0.0);

    /* the newest row by the clock, whatever the frame rate: time wraps every timecycle seconds, cycles counts them */
    int head = int(mod(mod(cycles * mod(timecycle * speed, n), n) + time * speed, n)) % rows;
    vec4 state = texelFetch(last, AREA_TEXEL(vec2(p.x, 0)), 0);
    int before = (int(round(state.r * 255.0)) + 256 * int(round(state.g * 255.0))) % rows;
    int passed = (head - before + rows) % rows;
    if (rows > 4 && passed == rows - 1) { /* rounding at a wrap of the clock: a row back is no time at all */
        head = before;
        passed = 0;
    }

    if (p.y == 0) {
        fragment = vec4(float(head % 256) / 255.0, float(head / 256) / 255.0, 0.0, 1.0);
        return;
    }
    int age = (head - (p.y - 1) + rows) % rows; /* 0 is the newest */
    if (age > 0 && age >= passed) {
        fragment = texelFetch(last, AREA_TEXEL(p), 0);
        return;
    }
    /* nothing was drawn for a while (hidden, idle): that time is left empty, rather than filled with this moment */
    if (age > 0 && float(passed) > max(speed * 0.25, 2.0)) {
        fragment = vec4(0.0, 0.0, 0.0, 1.0);
        return;
    }
    float pos = (float(p.x) + 0.5) / float(AREA.x);
    #if DIRECTION == 1
    pos = 1.0 - pos;
    #endif
    fragment = vec4(clamp(smooth_audio(audio_l, audio_sz, pos), 0.0, 1.0),
                    clamp(smooth_audio(audio_r, audio_sz, pos), 0.0, 1.0), 0.0, 1.0);
}

/* Draws the history 1.frag keeps, the newest row at the top */

in vec4 gl_FragCoord;
out vec4 fragment;

#request uniform "screen" screen
uniform ivec2 screen;

#request uniform "prev" history
uniform sampler2D history;

#define LEFT  0
#define RIGHT 1
#define MIX   2

#include "@waterfall.glsl"
#include ":waterfall.glsl"
#include ":util/palette.glsl"
#include ":util/orient.glsl"

void main() {
    ivec2 p = ivec2(AREA_POS);
    int rows = max(AREA.y - 1, 1);
    #if FLIP == 1
    int age = p.y;
    #else
    int age = AREA.y - 1 - p.y;
    #endif
    if (age >= rows) { /* the history is a row shorter than the window */
        fragment = vec4(0.0);
        return;
    }
    vec4 state = texelFetch(history, AREA_TEXEL(vec2(p.x, 0)), 0);
    int head = int(round(state.r * 255.0)) + 256 * int(round(state.g * 255.0));
    vec2 both = texelFetch(history, AREA_TEXEL(vec2(p.x, (head - age + 2 * rows) % rows + 1)), 0).rg;
    #if CHANNEL == RIGHT
    float heard = both.y;
    palette_right = true;
    #elif CHANNEL == MIX
    float heard = 0.5 * (both.x + both.y);
    #else
    float heard = both.x;
    #endif

    float level = clamp(heard * float(GAIN), 0.0, 1.0);
    float pos = (float(p.x) + 0.5) / float(AREA.x);
    #if DIRECTION == 1
    pos = 1.0 - pos;
    #endif
    float floor_ = clamp(float(LEVEL_FLOOR) / 100.0, 0.0, 1.0);
    float cover = smoothstep(floor_, floor_ + 0.15, level)
        * (1.0 - clamp(float(FADE) / 100.0, 0.0, 1.0) * float(age) / float(rows));
    vec4 c = COLOR;
    fragment = vec4(c.rgb, c.a * cover);
}

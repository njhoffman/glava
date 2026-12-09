
in vec4 gl_FragCoord;

#request uniform "screen" screen
uniform ivec2 screen; /* screen dimensions */

#request uniform "prev" tex
uniform sampler2D tex;    /* screen texture    */

out vec4 fragment; /* output */

#include "@graph.glsl"
#include ":graph.glsl"
#include ":util/orient.glsl"

#if ANTI_ALIAS == 0
#error __disablestage
#endif

/* Moves toward the border of the graph, gives the
   y coordinate of the last colored pixel */
float get_col_height_up(float x, float oy) {
    float y = oy;
    #if INVERT > 0
    while (y >= 0) {
    #else
    while (y < AREA.y) {
    #endif
        vec4 f = texelFetch(tex, AREA_TEXEL(vec2(x, y)), 0);
        if (f.a <= 0) {
            #if INVERT > 0
            y += 1;
            #else
            y -= 1;
            #endif
            break;
        }
        #if INVERT > 0
        y -= 1;
        #else
        y += 1;
        #endif
    }

    return y;
}

/* Moves toward the base of the graph, gives the
   y coordinate of the first colored pixel */
float get_col_height_down(float x, float oy) {
    float y = oy;
    #if INVERT > 0
    while (y < AREA.y) {
    #else
    while (y >= 0) {
    #endif
        vec4 f = texelFetch(tex, AREA_TEXEL(vec2(x, y)), 0);
        if (f.a > 0) {
            break;
        }
        #if INVERT > 0
        y += 1;
        #else
        y -= 1;
        #endif
    }

    return y;
}

void main() {
    fragment = texelFetch(tex, ivec2(gl_FragCoord.xy), 0);

    #if ANTI_ALIAS > 0

    if (fragment.a <= 0) {
        bool left_done = false;
        float h2;
        float a_fact = 0;

        if (texelFetch(tex, AREA_TEXEL(vec2(AREA_POS.x - 1, AREA_POS.y)), 0).a > 0) {
            float h1 = get_col_height_up(AREA_POS.x - 1, AREA_POS.y);
            h2 = get_col_height_down(AREA_POS.x, AREA_POS.y);
            fragment = texelFetch(tex, AREA_TEXEL(vec2(AREA_POS.x, h2)), 0);

            a_fact = clamp(abs((h1 - AREA_POS.y) / (h2 - h1)), 0.0, 1.0);

            left_done = true;
        }
        if (texelFetch(tex, AREA_TEXEL(vec2(AREA_POS.x + 1, AREA_POS.y)), 0).a > 0) {
            if (!left_done) {
                h2 = get_col_height_down(AREA_POS.x, AREA_POS.y);
                fragment = texelFetch(tex, AREA_TEXEL(vec2(AREA_POS.x, h2)), 0);
            }
            float h3 = get_col_height_up(AREA_POS.x + 1, AREA_POS.y);

            a_fact = max(a_fact, clamp(abs((h3 - AREA_POS.y) / (h2 - h3)), 0.0, 1.0));
        }
        
        fragment.a *= a_fact;

    }

    #endif
}

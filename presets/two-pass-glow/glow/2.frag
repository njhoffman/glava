/* The first pass, with a glow: the average of its neighbourhood, brightened, added to the sharp image.

   1.frag's output is straight alpha (its colors are not multiplied by their alpha). Averaging straight colors would
   darken the glow toward the transparent black around them, so each tap is premultiplied before it is summed.
   _PREMULTIPLY_ALPHA (set by GLava) says what the window expects of the last stage: 1 (native transparency)
   premultiplied colors, 0 straight ones, so the sum is divided back by its alpha there.

   The stage textures repeat: a tap past one edge would read the far edge, so taps outside the window are skipped. */
#request uniform "prev" tex
uniform sampler2D tex;

#request uniform "screen" screen
uniform ivec2 screen;

out vec4 fragment;

vec4 premultiplied(vec2 at) {
    vec4 t = texture(tex, at);
    return vec4(t.rgb * t.a, t.a);
}

void main() {
    vec2 px = 1.0 / vec2(screen);
    vec2 uv = gl_FragCoord.xy * px;
    vec4 glow = vec4(0.0);
    for (int i = -4; i <= 4; ++i) {
        for (int j = -4; j <= 4; ++j) {
            vec2 at = uv + vec2(i, j) * px * 3.0;
            /* 1.0 is the far edge's outer side: it would wrap to the first texel */
            if (any(lessThan(at, vec2(0.0))) || any(greaterThanEqual(at, vec2(1.0)))) continue;
            glow += premultiplied(at);
        }
    }
    fragment = min(premultiplied(uv) + glow / 81.0 * 0.8, vec4(1.0));
    #if _PREMULTIPLY_ALPHA == 0
    if (fragment.a > 0.0) fragment.rgb /= fragment.a;
    #endif
}

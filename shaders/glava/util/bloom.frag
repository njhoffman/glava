/* Bloom: a glow around what the module's stages drew, added on top. A module's last stage includes this after
   its settings, which define BLOOM (the glow's strength in percent; 0, the default, disables the stage),
   BLOOM_RADIUS (how far it reaches, pixels) and BLOOM_REACT (the percent of it that follows the music's level:
   0 glows steadily, 100 only while the music is loud). BLOOM is tested with #if, so it is a whole number.
   BLOOM_COLOR tints the glow, by its alpha: vec4(0.0), the default, keeps the colors drawn; #00ffff a cyan glow
   as bright as theirs would be; #00ffff80 halfway.

   With native transparency the stage before this one premultiplied the image, as the window's blend expects; without
   it (setopacity "xroot" or "none") the image is straight alpha, so the glow is summed premultiplied and turned back.
   Taps that fall outside the window are skipped: the stage textures repeat, and would glow with the far edge. */

#ifndef BLOOM
#define BLOOM 0
#endif
#if BLOOM == 0
#error __disablestage
#endif
#ifndef BLOOM_RADIUS
#define BLOOM_RADIUS 14.0
#endif
#ifndef BLOOM_REACT
#define BLOOM_REACT 60
#endif
#ifndef BLOOM_COLOR
#define BLOOM_COLOR vec4(0.0)
#endif

#request uniform "prev" tex
uniform sampler2D tex;

#request uniform "screen" screen
uniform ivec2 screen;

#request uniform "bass" _bloom_bass
uniform float _bloom_bass;
#request uniform "mid" _bloom_mid
uniform float _bloom_mid;
#request uniform "high" _bloom_high
uniform float _bloom_high;

in vec4 gl_FragCoord;
out vec4 fragment;

#define _BLOOM_TAPS 32

void main() {
    vec2 px = 1.0 / vec2(screen);
    vec2 uv = gl_FragCoord.xy * px;
    vec4 base = texture(tex, uv);
    #if _PREMULTIPLY_ALPHA == 0
    base.rgb *= base.a;
    #endif
    /* a disc of taps on a golden-angle spiral, weighted toward the middle, turned by a different angle at each pixel
       (interleaved gradient noise): the same taps everywhere would draw faint copies of a thin line */
    float turn = 6.28318530718 * fract(52.9829189 * fract(dot(gl_FragCoord.xy, vec2(0.06711056, 0.00583715))));
    /* one rotation for the pixel; each tap's own angle is a constant the compiler can fold */
    mat2 rot = mat2(cos(turn), sin(turn), -sin(turn), cos(turn));
    vec4 glow = vec4(0.0);
    float wsum = 0.0;
    for (int i = 0; i < _BLOOM_TAPS; ++i) {
        float r = sqrt((float(i) + 0.5) / float(_BLOOM_TAPS));
        float a = float(i) * 2.39996323;
        float w = 1.0 - 0.7 * r;
        vec2 at = uv + rot * vec2(cos(a), sin(a)) * r * float(BLOOM_RADIUS) * px;
        wsum += w;
        /* 1.0 is the far edge's outer side: it would wrap to the first texel */
        if (any(lessThan(at, vec2(0.0))) || any(greaterThanEqual(at, vec2(1.0)))) continue;
        vec4 t = texture(tex, at);
        #if _PREMULTIPLY_ALPHA == 0
        t.rgb *= t.a;
        #endif
        glow += t * w;
    }
    glow /= wsum;
    vec4 tint = BLOOM_COLOR;
    glow.rgb = mix(glow.rgb, tint.rgb * max(glow.r, max(glow.g, glow.b)), clamp(tint.a, 0.0, 1.0));
    float level = clamp(max(_bloom_bass, max(_bloom_mid, _bloom_high)), 0.0, 1.0);
    float k = float(BLOOM) / 100.0 * mix(1.0 - float(BLOOM_REACT) / 100.0, 1.0, level);
    fragment = min(base + glow * k, vec4(1.0));
    #if _PREMULTIPLY_ALPHA == 0
    if (fragment.a > 0.0) fragment.rgb /= fragment.a;
    #endif
}

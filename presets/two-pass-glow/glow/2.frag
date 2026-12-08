/* The first pass, with a glow: the average of its neighbourhood, brightened, under the sharp image */
#request uniform "prev" tex
uniform sampler2D tex;

#request uniform "screen" screen
uniform ivec2 screen;

out vec4 fragment;

void main() {
    vec2 px = 1.0 / vec2(screen);
    vec2 uv = gl_FragCoord.xy * px;
    vec4 glow = vec4(0.0);
    for (int i = -4; i <= 4; ++i)
        for (int j = -4; j <= 4; ++j)
            glow += texture(tex, uv + vec2(i, j) * px * 3.0);
    fragment = max(texture(tex, uv), glow / 81.0 * 1.8);
}

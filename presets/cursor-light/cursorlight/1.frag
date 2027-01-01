/* A grid of dots, each column a frequency and each dot as large as it is loud there, lit by the pointer. */
#request uniform "screen" screen
uniform ivec2 screen;

/* the pointer in pixels, from the bottom left as gl_FragCoord; outside the window it has negative or larger values */
#request uniform "cursor" cursor
uniform vec2 cursor;

#request uniform "audio_sz" audio_sz
uniform int audio_sz;

#request uniform "audio_l" audio_l
#request transform audio_l "fft"
uniform sampler1D audio_l;

#request uniform "bass" bass
uniform float bass;

#include ":util/smooth.glsl"

in vec4 gl_FragCoord;
out vec4 fragment;

#define CELL 20.0

void main() {
    vec2 size = vec2(screen), mid = (floor(gl_FragCoord.xy / CELL) + 0.5) * CELL;
    vec2 light = all(greaterThanEqual(cursor, vec2(0.0))) && all(lessThan(cursor, size)) ? cursor : 0.5 * size;
    float v = clamp(smooth_audio(audio_l, audio_sz, clamp(mid.x / size.x, 0.0, 0.999)), 0.0, 1.0);

    float near = exp(-distance(mid, light) / (90.0 + 90.0 * bass));
    float level = smoothstep(0.0, 0.25, v * 1.6 - mid.y / size.y);      /* a column filled up to its level */
    float radius = CELL * (0.08 + 0.34 * max(level, near));
    float dot_ = 1.0 - smoothstep(radius - 1.0, radius + 1.0, distance(gl_FragCoord.xy, mid));

    vec3 color = mix(vec3(0.15, 0.3, 0.7), vec3(1.0, 0.35, 0.6), mid.y / size.y);
    color = mix(color, vec3(1.0, 0.95, 0.8), near);
    float alpha = dot_ * clamp(0.15 + 0.85 * max(level, near), 0.0, 1.0);
    #if _PREMULTIPLY_ALPHA == 1
    color *= alpha;
    #endif
    fragment = vec4(color, alpha);
}

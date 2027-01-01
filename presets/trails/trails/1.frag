/* The waveform over this pass's own last frame, which is drawn a little larger and dimmer each time: trails.
   The last pass of a module cannot read `last` (the window keeps nothing), so 2.frag copies this to the window. */
#request uniform "screen" screen
uniform ivec2 screen;

#request uniform "last" last
uniform sampler2D last;

#request uniform "audio_l" audio_l
#request transform audio_l "wrange"
uniform sampler1D audio_l;

#request uniform "bass" bass
uniform float bass;

#request uniform "time" time
uniform float time;

in vec4 gl_FragCoord;
out vec4 fragment;

float wave(float x) {
    return float(screen.y) * (0.5 + 0.8 * (texture(audio_l, clamp(x / float(screen.x), 0.001, 0.999)).r - 0.5));
}

void main() {
    vec2 size = vec2(screen), from = (gl_FragCoord.xy - 0.5 * size) / (1.012 + 0.02 * bass) + 0.5 * size;
    /* a whole step down each time, as well as the share: 8 bits would round the last of a trail back up forever */
    vec4 trail = max(texelFetch(last, ivec2(from), 0) * 0.965 - 1.0 / 255.0, 0.0);

    /* the line from this column's sample to the next one's, two pixels thick */
    float a = wave(gl_FragCoord.x), b = wave(gl_FragCoord.x + 1.0);
    float away = max(min(a, b) - gl_FragCoord.y, gl_FragCoord.y - max(a, b));
    float line = 1.0 - smoothstep(1.0, 2.5, away);
    vec3 color = 0.6 + 0.4 * cos(time * 0.5 + vec3(0.0, 2.1, 4.2) + gl_FragCoord.x / size.x * 2.0);

    /* premultiplied: a color never brighter than its alpha, so trail and line add up as light */
    fragment = max(trail, vec4(color, 1.0) * line);
}

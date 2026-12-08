/* A spectrum of the left channel: one column per pixel, lit up to its level */
#request uniform "screen" screen
uniform ivec2 screen;

#request uniform "audio_sz" audio_sz
uniform int audio_sz;

#request uniform "audio_l" audio_l
#request transform audio_l "fft"
uniform sampler1D audio_l;

#include ":util/smooth.glsl"

out vec4 fragment;

void main() {
    float x = gl_FragCoord.x / float(screen.x);
    float v = smooth_audio(audio_l, audio_sz, x) * 0.5 * float(screen.y);
    fragment = gl_FragCoord.y < v ? vec4(0.3 + 0.7 * x, 0.6, 1.0 - 0.6 * x, 1.0) : vec4(0.0);
}

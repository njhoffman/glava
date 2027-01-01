/* 1.frag's frame on the window: its colors are premultiplied, as native transparency wants them; without it
   (_PREMULTIPLY_ALPHA 0, set by GLava) the window wants them straight */
#request uniform "prev" tex
uniform sampler2D tex;

in vec4 gl_FragCoord;
out vec4 fragment;

void main() {
    fragment = texelFetch(tex, ivec2(gl_FragCoord.xy), 0);
    #if _PREMULTIPLY_ALPHA == 0
    if (fragment.a > 0.0) fragment.rgb /= fragment.a;
    #endif
}

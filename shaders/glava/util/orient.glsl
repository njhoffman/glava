/* Orientation for modules that draw along the window's width (bars, graph, wave): with MIRROR_YX 1 they draw along
   its height instead (the window's left side; the module's vertical flip puts it on the right). A stage works in
   "area" coordinates, AREA the size and AREA_POS the fragment's position, and reads the previous stage's texture with
   AREA_TEXEL(p): the textures stay in window coordinates, so the stages agree without knowing the orientation.
   Include it after the module's settings. */

#ifndef MIRROR_YX
#define MIRROR_YX 0
#endif

#if MIRROR_YX == 0
#define AREA screen
#define AREA_POS (gl_FragCoord.xy)
#define AREA_TEXEL(p) ivec2(p)
#else
#define AREA ivec2(screen.y, screen.x)
#define AREA_POS (gl_FragCoord.yx)
#define AREA_TEXEL(p) ivec2((p).yx)
#endif

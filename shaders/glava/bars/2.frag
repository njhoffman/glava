/* Premultiply alpha for "native" transparency, like the other modules (disabled otherwise by premultiply.frag).
   USE_ALPHA in older copies of bars.glsl no longer matters (upstream #198). */
#include ":util/premultiply.frag"

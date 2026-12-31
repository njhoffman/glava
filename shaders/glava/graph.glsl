/* A setting written @name:default can also change while glava runs: --pipe=name:float, then lines
   of name = value on standard input (see glava(1), MODULES). */


/* Vertical scale, larger values will amplify output */
#define VSCALE PX(@vscale:300)
/* Rendering direction, either -1 (outwards) or 1 (inwards). */
#define DIRECTION 1

/* Color gradient scale, (optionally) used in `COLOR` macro */
#define GRADIENT PX(@gradient:75)
/* Color definition: by default from PALETTE as COLOR_MODE says. `pos` is the pixel's distance from the baseline,
   `idx / half_w` its column's place in the spectrum (0 to 1), `s` the graph's height there. */
#define COLOR palette_color(pos / GRADIENT, idx / half_w, s / GRADIENT)
/* How COLOR takes its colors from PALETTE (see util/palette.glsl): HEIGHT, a gradient up from the baseline;
   SPECTRUM, each column by its frequency, low to high; LEVEL, each column by the graph's height there; CYCLE, the
   whole graph one color moving through the palette; HUE, the HEIGHT gradient with its hue turning; DRIFT, the whole
   graph one color easing to a new random one each period; FLOW, SPECTRUM's colors moving
   along it; PULSE, the palette's first color to its last with the bass; CHANNELS, the left channel in the palette's
   first half and the right in its second. A copied config with its own COLOR keeps it. */
#define COLOR_MODE HEIGHT
/* One to eight colors, comma separated, in order. The first two are --pipe bindings, fg and fg2: piped fg alone is
   one color (fg2 follows fg until it has a value of its own), fg and fg2 a two-color palette */
#define PALETTE @fg:#802A2A, @fg2:(@fg:#4F4F92)
/* Seconds for CYCLE, HUE and FLOW to come round, and DRIFT's seconds per color */
#define PALETTE_PERIOD 30
/* DRIFT: 0 drifts between vivid random colors, 1 between the PALETTE colors in a shuffled order */
#define DRIFT_STOPS 0
/* How far colors flash toward white on a beat (0 to 1; 0 is off) */
#define BEAT_FLASH 0.0
/* 1 to draw outline, 0 to disable */
#define DRAW_OUTLINE 0
/* 1 to draw edge highlight, 0 to disable */
#define DRAW_HIGHLIGHT 1
/* Whether to anti-alias the border of the graph, creating a smoother curve.
   This may have a small impact on performance.
   Note: requires `xroot` or `none` opacity to be set */
#define ANTI_ALIAS 0
/* outline color */
#define OUTLINE @bg:#262626
/* 1 to join the two channels together in the middle, 0 to clamp both down to zero */
#define JOIN_CHANNELS 0
/* 1 to invert (vertically), 0 otherwise */
#define INVERT 0
/* Whether to keep two halves when `#request setmirror true` is set in `rc.glsl` (1); 0 draws one spectrum across
   the window, as bars does */
#define DISABLE_MONO 0
/* 1 to draw along the window's height instead of its width, on its left side (with `INVERT 1`, on its right):
   a vertical graph, as bars' MIRROR_YX */
#define MIRROR_YX 0
/* How much taller the graph grows at full bass (0.5 is half again; 0 is off) */
#define BASS_SWELL @bass_swell:0.0
/* Bloom: a glow around what the module draws, BLOOM percent strong (a whole number, 0 to 100; 0 is off, and on it
   costs one more pass), reaching BLOOM_RADIUS pixels; BLOOM_REACT percent of it follows the music's level (0 glows
   steadily) */
#define BLOOM 0
#define BLOOM_RADIUS PX(@bloom_radius:14)
#define BLOOM_REACT @bloom_react:60
/* A color to tint the glow with, by its alpha (#00ffff all cyan, #00ffff80 halfway); vec4(0.0) keeps the
   colors drawn */
#define BLOOM_COLOR vec4(0.0)

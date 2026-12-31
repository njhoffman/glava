/* A setting written @name:default can also change while glava runs: --pipe=name:float, then lines
   of name = value on standard input (see glava(1), MODULES). */

/* Note: to only render a single channel, see `setmirror` in `rc.glsl`. */

/* Width (in pixels) of each bar */
#define BAR_WIDTH PX(@bar_width:5)
/* Width (in pixels) of each bar gap */
#define BAR_GAP PX(@bar_gap:1)
/* Outline width (in pixels, set to 0 to disable outline drawing). A plain
   number, not PX(): the shader tests it with #if, so setreference does not
   scale it */
#define BAR_OUTLINE_WIDTH 1
/* Amplify magnitude of the results each bar displays */
#define AMPLIFY PX(@amplify:300)
/* How quickly the gradient transitions, in pixels */
#define GRADIENT PX(@gradient:80)
/* Bar color. By default this provides a blue-white gradient. */
#define COLOR palette_color(d / GRADIENT, p, v / GRADIENT)
/* How COLOR takes its colors from PALETTE (see util/palette.glsl): HEIGHT, a gradient along each bar;
   SPECTRUM, each bar by its frequency, low to high; LEVEL, each bar by its height; CYCLE, all bars one
   color moving through the palette; HUE, the HEIGHT gradient with its hue turning; DRIFT, all bars one
   color easing to a new random one each period; FLOW, SPECTRUM's colors moving
   along it; PULSE, the palette's first color to its last with the bass; CHANNELS, the left channel in the palette's
   first half and the right in its second. A copied config with
   its own COLOR keeps it. */
#define COLOR_MODE HEIGHT
/* One to eight colors, comma separated, in order. The first two are --pipe bindings, fg and fg2: piped fg alone is
   one color (fg2 follows fg until it has a value of its own), fg and fg2 a two-color palette */
#define PALETTE @fg:#3366b2, @fg2:(@fg:#a0a0b2)
/* Seconds for CYCLE, HUE and FLOW to come round, and DRIFT's seconds per color */
#define PALETTE_PERIOD 30
/* DRIFT: 0 drifts between vivid random colors, 1 between the PALETTE colors in a shuffled order */
#define DRIFT_STOPS 0
/* How far colors flash toward white on a beat (0 to 1; 0 is off) */
#define BEAT_FLASH 0.0
/* Outline color. By default this provides a 'glint' outline based on the bar color */
#define BAR_OUTLINE @bg:vec4(COLOR.rgb * 1.5, COLOR.a)
/* Direction that the bars are facing, 0 for inward, 1 for outward */
#define DIRECTION 0
/* Whether to switch left/right audio buffers */
#define INVERT 0
/* Whether to flip the output vertically */
#define FLIP 0
/* Whether to mirror output along `Y = X`, causing output to render on the left side of the window */
/* Use with `FLIP 1` to render on the right side */
#define MIRROR_YX 0
/* Whether to disable mono rendering when `#request setmirror true` is set in `rc.glsl`. */
#define DISABLE_MONO 0

/* How much taller the bars grow at full bass (0.5 is half again; 0 is off) */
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

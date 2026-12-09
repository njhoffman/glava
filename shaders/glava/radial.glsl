/* A setting written @name:default can also change while glava runs: --pipe=name:float, then lines
   of name = value on standard input (see glava(1), MODULES). */


/* center radius (pixels) */
#define C_RADIUS PX(@c_radius:128)
/* how far the center radius grows with the bass (pixels at full bass; 0 is still) */
#define BASS_PULSE PX(@bass_pulse:0)
/* center line thickness (pixels) */
#define C_LINE PX(@c_line:2)
/* outline color */
#define OUTLINE @bg:#333333
/* number of bars (use even values for best results) */
#define NBARS 160
/* width (in pixels) of each bar*/
#define BAR_WIDTH PX(@bar_width:4.5)
/* Amplify magnitude of the results each bar displays */
#define AMPLIFY PX(@amplify:300)
/* How quickly the gradient transitions, in pixels */
#define GRADIENT PX(@gradient:95)
/* Bar color. This is a gradient by default. */
#define COLOR palette_color(d / GRADIENT, pos, v / GRADIENT)
/* How COLOR takes its colors from PALETTE (see util/palette.glsl): HEIGHT, a gradient along each bar;
   SPECTRUM, each bar by its frequency, low to high; LEVEL, each bar by its height; CYCLE, all bars one
   color moving through the palette; HUE, the HEIGHT gradient with its hue turning; DRIFT, all bars one
   color easing to a new random one each period. A copied config with
   its own COLOR keeps it. */
#define COLOR_MODE HEIGHT
/* One to eight colors, comma separated, in order. The first two are --pipe bindings, fg and fg2: piped fg alone is
   one color (fg2 follows fg until it has a value of its own), fg and fg2 a two-color palette */
#define PALETTE @fg:#cc3333, @fg2:(@fg:#cca0a0)
/* Seconds for CYCLE and HUE to come round, and DRIFT's seconds per color */
#define PALETTE_PERIOD 30
/* DRIFT: 0 drifts between vivid random colors, 1 between the PALETTE colors in a shuffled order */
#define DRIFT_STOPS 0
/* How far colors flash toward white on a beat (0 to 1; 0 is off) */
#define BEAT_FLASH 0.0
/* Angle (in radians) for how much to rotate the visualizer */
#define ROTATE @rotate:(PI / 2)
/* Whether to swap left/right audio buffers, set to 1 to enable */
#define INVERT 0
/* Aliasing factors. Higher values mean more defined and jagged lines.
   Note: aliasing does not have a notable impact on performance. */
#define BAR_ALIAS_FACTOR @bar_alias_factor:1.2
#define C_ALIAS_FACTOR @c_alias_factor:1.8
/* Offset (Y) of the visualization */
#define CENTER_OFFSET_Y @center_offset_y:0
/* Offset (X) of the visualization */
#define CENTER_OFFSET_X @center_offset_x:0

/* (DEPRECATED) outline color */
#define BAR_OUTLINE OUTLINE
/* (DEPRECATED) outline width (in pixels, set to 0 to disable outline drawing) */
#define BAR_OUTLINE_WIDTH 0
/* Bloom: a glow around what the module draws, BLOOM percent strong (a whole number, 0 to 100; 0 is off, and on it
   costs one more pass), reaching BLOOM_RADIUS pixels; BLOOM_REACT percent of it follows the music's level (0 glows
   steadily) */
#define BLOOM 0
#define BLOOM_RADIUS PX(@bloom_radius:14)
#define BLOOM_REACT @bloom_react:60
/* A color to tint the glow with, by its alpha (#00ffff all cyan, #00ffff80 halfway); vec4(0.0) keeps the
   colors drawn */
#define BLOOM_COLOR vec4(0.0)

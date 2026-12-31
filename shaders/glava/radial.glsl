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
/* number of bars, half on each side (an odd number draws one less) */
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
   color easing to a new random one each period; FLOW, SPECTRUM's colors moving
   along it; PULSE, the palette's first color to its last with the bass; CHANNELS, the left channel in the palette's
   first half and the right in its second. A copied config with
   its own COLOR keeps it. */
#define COLOR_MODE HEIGHT
/* One to eight colors, comma separated, in order. The first two are --pipe bindings, fg and fg2: piped fg alone is
   one color (fg2 follows fg until it has a value of its own), fg and fg2 a two-color palette */
#define PALETTE @fg:#cc3333, @fg2:(@fg:#cca0a0)
/* Seconds for CYCLE, HUE and FLOW to come round, and DRIFT's seconds per color */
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
#define CENTER_OFFSET_Y PX(@center_offset_y:0)
/* Offset (X) of the visualization */
#define CENTER_OFFSET_X PX(@center_offset_x:0)

/* (DEPRECATED) outline color */
#define BAR_OUTLINE OUTLINE
/* (DEPRECATED) outline width (in pixels, set to 0 to disable outline drawing) */
#define BAR_OUTLINE_WIDTH 0
/* How much taller the bars grow, and further the particles go, at full bass (0.5 is half again; 0 is off) */
#define BASS_SWELL @bass_swell:0.0
/* What fills the inside of the ring: NONE; ORB, a glowing ball that swells with the bass and the beat; RIPPLES, rings
   sent out from the middle, brighter with the bass; WAVE, the waveform across it; SCOPE, the waveform bent round a
   smaller ring; MIST, slowly turning smoke that thickens with the bass; SPARKS, particles falling toward the middle;
   MINIBARS, a small spectrum */
#define CENTER NONE
/* The fill's color: h runs from 0 in the middle to 1 at the ring (with WAVE and MINIBARS, up from the middle line),
   pos is the place on the spectrum (0 low, 1 high), level the bass (with MINIBARS, the bar's own) */
#define CENTER_COLOR palette_color(h, pos, level)
/* How solid the fill is (0 to 1) */
#define CENTER_OPACITY @center_opacity:0.8
/* How tall WAVE, SCOPE and MINIBARS are (1 the usual) */
#define CENTER_AMPLIFY @center_amplify:1.0
/* A ring thrown off on each beat, in percent of full strength (a whole number, 0 to 100; 0 is off) */
#define BEAT_RING 0
/* Sparks off the ring, as halo's: how many at each of SECTORS places round it (a whole number each; 0 PARTICLES is
   off and costs nothing). They are bright with the spectrum at their angle, and the beat swells them by BEAT_SWELL */
#define PARTICLES 0
#define SECTORS 72
/* Where they start: 0 on the ring, 1 at the tips of the bars */
#define PARTICLE_LIFT @particle_lift:0.6
/* How far they rise before they are gone, and their size there (pixels); the seconds they take */
#define SPREAD PX(@spread:140)
#define PARTICLE_SIZE PX(@particle_size:5)
#define PARTICLE_LIFE @particle_life:2.0
/* How bright the spectrum makes them */
#define PARTICLE_GAIN @particle_gain:10
#define BEAT_SWELL @beat_swell:0.6
/* DOT, or STREAK, drawn out along the way they go */
#define PARTICLE_SHAPE DOT
/* Their color: h is how far one has risen (0 to 1), pos its place on the spectrum, level the spectrum there */
#define PARTICLE_COLOR palette_color(h, pos, level)
/* Smoke drifting off the ring, as halo's: percent of full strength (a whole number, 0 to 100; 0 is off), its color,
   its pace and the size of its puffs (pixels) */
#define SMOKE 0
#define SMOKE_COLOR palette_color(1.0, 1.0, 1.0)
#define SMOKE_SPEED @smoke_speed:1.0
#define SMOKE_SCALE PX(@smoke_scale:46)
/* Bloom: a glow around what the module draws, BLOOM percent strong (a whole number, 0 to 100; 0 is off, and on it
   costs one more pass), reaching BLOOM_RADIUS pixels; BLOOM_REACT percent of it follows the music's level (0 glows
   steadily) */
#define BLOOM 0
#define BLOOM_RADIUS PX(@bloom_radius:14)
#define BLOOM_REACT @bloom_react:60
/* A color to tint the glow with, by its alpha (#00ffff all cyan, #00ffff80 halfway); vec4(0.0) keeps the
   colors drawn */
#define BLOOM_COLOR vec4(0.0)

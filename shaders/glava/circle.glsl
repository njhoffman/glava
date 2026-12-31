/* A setting written @name:default can also change while glava runs: --pipe=name:float, then lines
   of name = value on standard input (see glava(1), MODULES). */

/* center radius (pixels) */
#define C_RADIUS PX(@c_radius:128)
/* how far the center radius grows with the bass (pixels at full bass; 0 is still), as radial's */
#define BASS_PULSE PX(@bass_pulse:0)
/* Offset (Y) of the visualization, as radial's */
#define CENTER_OFFSET_Y PX(@center_offset_y:0)
/* Offset (X) of the visualization */
#define CENTER_OFFSET_X PX(@center_offset_x:0)
/* center line thickness (pixels) */
#define C_LINE PX(@c_line:1.5)
/* outline color: c_pos is the line's place on the spectrum (0 low, 1 high, by angle), c_level its height (0-1
   of AMPLIFY) */
#define OUTLINE palette_color(0.0, c_pos, c_level)
/* the inside of the ring (transparent by default); the --pipe binding bg */
#define INNER @bg:vec4(0.0)
/* How OUTLINE changes (see util/palette.glsl): HEIGHT keeps the first PALETTE color; SPECTRUM colors it by angle
   and LEVEL by how far the line reaches out; CYCLE moves through the palette and HUE turns the color's hue, once
   every PALETTE_PERIOD seconds; DRIFT eases to a new random color every PALETTE_PERIOD seconds; FLOW moves SPECTRUM's
   colors round it; PULSE goes from the first color to the last with the bass; CHANNELS draws
   the left channel in the first color and the right in the palette's second half */
#define COLOR_MODE HEIGHT
/* One to eight colors, comma separated, in order. The first is the --pipe binding fg */
#define PALETTE @fg:#333333
/* Seconds for CYCLE, HUE and FLOW to come round, and DRIFT's seconds per color */
#define PALETTE_PERIOD 30
/* DRIFT: 0 drifts between vivid random colors, 1 between the PALETTE colors in a shuffled order */
#define DRIFT_STOPS 0
/* How far colors flash toward white on a beat (0 to 1; 0 is off) */
#define BEAT_FLASH 0.0
/* Amplify magnitude of the results each bar displays */
#define AMPLIFY PX(@amplify:150)
/* Angle (in radians) for how much to rotate the visualizer */
#define ROTATE @rotate:(PI / 2)
/* Whether to switch left/right audio buffers */
#define INVERT 0
/* Whether to fill in the space between the line and inner circle */
#define C_FILL 0
/* Whether to apply a post-processing image smoothing effect
   1 to enable, 0 to disable. Improves performance if disabled. */
#define C_SMOOTH 1
/* How much further the line reaches out at full bass (0.5 is half again; 0 is off) */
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
/* How far BEAT_RING goes, and how large CENTER SPARKS's particles are (pixels) */
#define SPREAD PX(@spread:120)
#define PARTICLE_SIZE PX(@particle_size:5)
/* Bloom: a glow around what the module draws, BLOOM percent strong (a whole number, 0 to 100; 0 is off, and on it
   costs one more pass), reaching BLOOM_RADIUS pixels; BLOOM_REACT percent of it follows the music's level (0 glows
   steadily) */
#define BLOOM 0
#define BLOOM_RADIUS PX(@bloom_radius:14)
#define BLOOM_REACT @bloom_react:60
/* A color to tint the glow with, by its alpha (#00ffff all cyan, #00ffff80 halfway); vec4(0.0) keeps the
   colors drawn */
#define BLOOM_COLOR vec4(0.0)

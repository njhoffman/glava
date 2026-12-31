/* A setting written @name:default can also change while glava runs: --pipe=name:float, then lines
   of name = value on standard input (see glava(1), MODULES).

   halo: a ring with particles rising off it and smoke drifting outward (upstream #58). Each particle rises from
   its place on the ring and fades as it goes; how bright it is follows the spectrum at its angle (low
   frequencies at the start of the ring, left channel on one side, right on the other), and the beat swells it.
   It keeps nothing between frames: every particle's path comes from the time alone, so it runs on any driver the
   other modules do. */

/* ring radius (pixels) */
#define C_RADIUS PX(@c_radius:128)
/* how far the ring grows with the bass (pixels at full bass; 0 is still) */
#define BASS_PULSE PX(@bass_pulse:10)
/* ring line thickness (pixels) */
#define C_LINE PX(@c_line:2)
/* How far the spectrum pushes the ring's line out, as the circle module's (pixels; 0 is a plain ring). The particles
   rise from the line */
#define RING_AMPLIFY PX(@ring_amplify:0)
/* ring color */
#define RING palette_color(0.0, 0.0, 0.0)
/* How far a particle rises before it is gone (pixels) */
#define SPREAD PX(@spread:170)
/* A particle's size at the ring (pixels); it shrinks as it rises */
#define PARTICLE_SIZE PX(@particle_size:5.5)
/* Seconds a particle takes to rise (each varies around it) */
#define PARTICLE_LIFE @particle_life:2.4
/* Which way the particles go: OUTWARD, off the ring away from the center, or INWARD, toward it (they stop at the
   center) */
#define RISE OUTWARD
/* A particle's shape: DOT, round, or STREAK, drawn out three times as long along the way it goes */
#define PARTICLE_SHAPE DOT
/* Places on the ring particles rise from, and particles at each (a whole number each: their product is the
   particle count; each pixel looks at three places' particles) */
#define SECTORS 72
#define PARTICLES 4
/* How bright the spectrum makes the particles (the level at their angle, times this) */
#define AMPLIFY @amplify:10
/* How much the beat swells the particles (0 to 1; 0 is off) */
#define BEAT_SWELL @beat_swell:0.6
/* Smoke drifting off the ring, in percent of full strength (a whole number, 0 to 100; 0 is off and costs
   nothing). It thickens with the bass */
#define SMOKE 60
/* The smoke's color: the palette's last color, faint */
#define SMOKE_COLOR palette_color(1.0, 1.0, 1.0)
/* How fast the smoke drifts outward (1 the usual pace, 0 holds it still) */
#define SMOKE_SPEED @smoke_speed:1.0
/* The size of the smoke's puffs (pixels) */
#define SMOKE_SCALE PX(@smoke_scale:46)
/* particle color: h is how far it has risen (0 at the ring, 1 gone), pos its place on the spectrum (0 low, 1 high),
   level the spectrum there (0-1) */
#define COLOR palette_color(h, pos, level)
/* How COLOR takes its colors from PALETTE (see util/palette.glsl): HEIGHT, by how far a particle has risen;
   SPECTRUM, by its angle, low to high; LEVEL, by the spectrum there; CYCLE, all one color moving through the
   palette; HUE, the HEIGHT colors with their hue turning; DRIFT, all one color easing to a new random one each
   period; FLOW, SPECTRUM's colors moving round it; PULSE, the palette's first color to its last with the bass;
   CHANNELS, the left channel in the palette's first half and the right in its second */
#define COLOR_MODE HEIGHT
/* One to eight colors, comma separated, in order. The first two are --pipe bindings, fg and fg2: piped fg alone is
   one color (fg2 follows fg until it has a value of its own), fg and fg2 a two-color palette */
#define PALETTE @fg:#ffb347, @fg2:(@fg:#ff4f6d)
/* Seconds for CYCLE, HUE and FLOW to come round, and DRIFT's seconds per color */
#define PALETTE_PERIOD 30
/* DRIFT: 0 drifts between vivid random colors, 1 between the PALETTE colors in a shuffled order */
#define DRIFT_STOPS 0
/* How far colors flash toward white on a beat (0 to 1; 0 is off) */
#define BEAT_FLASH 0.0
/* Angle (in radians) the ring turns by: the spectrum's low end is at -ROTATE (PI / 2, the default, puts it at the
   bottom), the left channel to one side of it and the right to the other */
#define ROTATE @rotate:(PI / 2)
/* Whether to swap left/right audio buffers, set to 1 to enable */
#define INVERT 0
/* Whether the ring and the particles' rise shrink to fit a window too small for them, all by one factor (1), or
   run off its edges (0). A window that holds them draws them as set either way */
#define FIT 1
/* Offset of the ring's center (pixels) */
#define CENTER_OFFSET_Y PX(@center_offset_y:0)
#define CENTER_OFFSET_X PX(@center_offset_x:0)
/* How much further the particles go at full bass (0.5 is half again; 0 is off) */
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
/* Bloom: a glow around what the module draws, BLOOM percent strong (a whole number, 0 to 100; 0 is off, and on it
   costs one more pass), reaching BLOOM_RADIUS pixels; BLOOM_REACT percent of it follows the music's level (0 glows
   steadily) */
#define BLOOM 40
#define BLOOM_RADIUS PX(@bloom_radius:12)
#define BLOOM_REACT @bloom_react:60
/* A color to tint the glow with, by its alpha (#00ffff all cyan, #00ffff80 halfway); vec4(0.0) keeps the
   colors drawn */
#define BLOOM_COLOR vec4(0.0)

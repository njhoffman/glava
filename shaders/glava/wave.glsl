/* A setting written @name:default can also change while glava runs: --pipe=name:float, then lines
   of name = value on standard input (see glava(1), MODULES). */

/* Min (vertical) line thickness */
#define MIN_THICKNESS PX(@min_thickness:1)
/* Max (vertical) line thickness */
#define MAX_THICKNESS PX(@max_thickness:6)
/* Base color to use; BRIGHTEN adds to it away from the center line */
#define BASE_COLOR palette_color(0.0, 0.0, 0.0)
/* How BASE_COLOR changes (see util/palette.glsl): HEIGHT keeps the first PALETTE color; CYCLE moves
   through the palette and HUE turns the color's hue, once every PALETTE_PERIOD seconds; DRIFT eases to a
   new random color every PALETTE_PERIOD seconds; FLOW is CYCLE; PULSE goes from the
   first color to the last with the bass; CHANNELS gives CHANNEL RIGHT the first color of the palette's second half */
#define COLOR_MODE HEIGHT
/* One to eight colors, comma separated, in order. The first is the --pipe binding fg */
#define PALETTE @fg:vec4(0.7, 0.2, 0.45, 1)
/* Seconds for CYCLE, HUE and FLOW to come round, and DRIFT's seconds per color */
#define PALETTE_PERIOD 30
/* DRIFT: 0 drifts between vivid random colors, 1 between the PALETTE colors in a shuffled order */
#define DRIFT_STOPS 0
/* How far colors flash toward white on a beat (0 to 1; 0 is off) */
#define BEAT_FLASH 0.0
/* How much each pixel from the center line brightens the color (at 0.02, 50 pixels out is white; 0 keeps the
   PALETTE color everywhere) */
#define BRIGHTEN @brighten:0.02
/* Amplitude */
#define AMPLIFY PX(@amplify:500)
/* The channel drawn: LEFT, RIGHT, or MIX (both, averaged) */
#define CHANNEL LEFT
/* 1 to draw along the window's height instead of its width (a vertical wave), as bars' MIRROR_YX */
#define MIRROR_YX 0
/* Outline color */
#define OUTLINE @bg:vec4(0.15, 0.15, 0.15, 1)
/* How much taller the wave grows at full bass (0.5 is half again; 0 is off) */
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

/* A setting written @name:default can also change while glava runs: --pipe=name:float, then lines
   of name = value on standard input (see glava(1), MODULES). */

/* How fast the history moves, in pixels a second */
#define SCROLL_SPEED PX(@scroll_speed:60)
/* 0 has the newest sound at the top and the history falling; 1 has it at the bottom, rising */
#define FLIP 0
/* 1 to scroll sideways, with the frequencies along the window's height: a spectrogram, the newest sound on
   the right (FLIP 1: on the left) */
#define MIRROR_YX 0
/* 0 puts the low frequencies on the left (MIRROR_YX 1: at the bottom), 1 on the other side */
#define DIRECTION 0
/* The channel drawn: LEFT, RIGHT, or MIX (both, averaged) */
#define CHANNEL MIX
/* How loud the spectrum counts: higher values brighten quiet sounds */
#define GAIN @gain:1.5
/* Levels up to this many percent are left transparent */
#define LEVEL_FLOOR @level_floor:4
/* How many percent the oldest sound has faded by when it leaves the window (0 to 100) */
#define FADE @fade:40
/* Color definition: by default from PALETTE as COLOR_MODE says. `level` is how loud the frequency was, 0 to 1, and
   `pos` its place on the spectrum, 0 to 1 from low to high. Quiet sound is drawn more transparent */
#define COLOR palette_color(level, pos, level)
/* How COLOR takes its colors from PALETTE (see util/palette.glsl): HEIGHT and LEVEL, by how loud it was; SPECTRUM,
   across the frequencies; CYCLE, one color moving through the palette; HUE, HEIGHT with its hue turning; DRIFT, one
   color that eases to a new random one each period; FLOW, SPECTRUM's colors moving along it; PULSE, the palette's
   first color to its last with the bass; CHANNELS, HEIGHT in the palette's first half, or for CHANNEL RIGHT its
   second */
#define COLOR_MODE HEIGHT
/* One to eight colors, comma separated, in order. The first two are the --pipe bindings fg and fg2 (with fg alone
   piped, every level has that color) */
#define PALETTE @fg:#7030c0, @fg2:(@fg:#ffc070)
/* Seconds for CYCLE, HUE and FLOW to come round, and DRIFT's seconds per color */
#define PALETTE_PERIOD 30
/* DRIFT: 0 drifts between vivid random colors, 1 between the PALETTE colors in a shuffled order */
#define DRIFT_STOPS 0
/* How far colors flash toward white on a beat (0 to 1; 0 is off) */
#define BEAT_FLASH 0.0
/* Bloom: a glow around what the module draws, BLOOM percent strong (a whole number, 0 to 100; 0 is off, and on it
   costs one more pass), reaching BLOOM_RADIUS pixels; BLOOM_REACT percent of it follows the music's level (0 glows
   steadily) */
#define BLOOM 0
#define BLOOM_RADIUS PX(@bloom_radius:14)
#define BLOOM_REACT @bloom_react:60
/* A color to tint the glow with, by its alpha (#00ffff all cyan, #00ffff80 halfway); vec4(0.0) keeps the
   colors drawn */
#define BLOOM_COLOR vec4(0.0)

/* A setting written @name:default can also change while glava runs: --pipe=name:float, then lines
   of name = value on standard input (see glava(1), MODULES). */

/* Min (vertical) line thickness */
#define MIN_THICKNESS PX(@min_thickness:1)
/* Max (vertical) line thickness */
#define MAX_THICKNESS PX(@max_thickness:6)
/* Base color to use, distance from center will multiply the RGB components */
#define BASE_COLOR @fg:palette_color(0.0, 0.0, 0.0)
/* How BASE_COLOR changes (see util/palette.glsl): HEIGHT keeps the first PALETTE color; CYCLE moves
   through the palette and HUE turns the color's hue, once every PALETTE_PERIOD seconds; DRIFT eases to a
   new random color every PALETTE_PERIOD seconds */
#define COLOR_MODE HEIGHT
/* One to eight colors, comma separated, in order */
#define PALETTE vec4(0.7, 0.2, 0.45, 1)
/* Seconds for CYCLE and HUE to come round, and DRIFT's seconds per color */
#define PALETTE_PERIOD 30
/* DRIFT: 0 drifts between vivid random colors, 1 between the PALETTE colors in a shuffled order */
#define DRIFT_STOPS 0
/* How far colors flash toward white on a beat (0 to 1; 0 is off) */
#define BEAT_FLASH 0.0
/* Amplitude */
#define AMPLIFY PX(@amplify:500)
/* Outline color */
#define OUTLINE @bg:vec4(0.15, 0.15, 0.15, 1)

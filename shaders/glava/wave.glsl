/* A setting written @name:default can also change while glava runs: --pipe=name:float, then lines
   of name = value on standard input (see glava(1), MODULES). */

/* Min (vertical) line thickness */
#define MIN_THICKNESS PX(@min_thickness:1)
/* Max (vertical) line thickness */
#define MAX_THICKNESS PX(@max_thickness:6)
/* Base color to use, distance from center will multiply the RGB components */
#define BASE_COLOR @fg:vec4(0.7, 0.2, 0.45, 1)
/* Amplitude */
#define AMPLIFY PX(@amplify:500)
/* Outline color */
#define OUTLINE @bg:vec4(0.15, 0.15, 0.15, 1)

/* A setting written @name:default can also change while glava runs: --pipe=name:float, then lines
   of name = value on standard input (see glava(1), MODULES). */

/* center radius (pixels) */
#define C_RADIUS PX(@c_radius:128)
/* center line thickness (pixels) */
#define C_LINE PX(@c_line:1.5)
/* outline color */
#define OUTLINE @fg:#333333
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

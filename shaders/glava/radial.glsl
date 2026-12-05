/* A setting written @name:default can also change while glava runs: --pipe=name:float, then lines
   of name = value on standard input (see glava(1), MODULES). */


/* center radius (pixels) */
#define C_RADIUS PX(@c_radius:128)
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
#define COLOR @fg:mix(#cc3333, #cca0a0, clamp(d / GRADIENT, 0, 1))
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

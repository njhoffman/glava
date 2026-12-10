/* A setting written @name:default can also change while glava runs: --pipe=name:float, then lines
   of name = value on standard input (see glava(1), MODULES). */

/* Two VU meters, left and right channel, side by side (above each other in a window taller than wide). The
   levels come from GLava with a VU meter's ballistics (300 ms to 99%) and each channel's peak held 1.5 s
   (the vu_l, vu_r, peak_l and peak_r uniforms, dBFS). */

/* NEEDLE: analog dials with a red zone above 0 VU and a peak lamp; LEDS: segmented ladders with a peak segment */
#define STYLE NEEDLE
/* The level that reads 0 VU, in dBFS (-18 is the usual alignment for digital audio) */
#define VU_REFERENCE @vu_reference:-18
/* The peak lamp (NEEDLE) lights while a channel's held peak is at or over this, in dBFS */
#define PEAK_LAMP @peak_lamp:-1
/* AUTO: NEEDLE dials side by side in a window wider than tall, else above each other (left on top); LEDS the other
   way, so the ladders run the window's length (stacked in a wide window). SIDE or STACK always */
#define LAYOUT AUTO
/* With setmirror's mono (both channels mixed), one meter in the whole window; 1 keeps two */
#define DISABLE_MONO 0
/* The gap between the two meters, pixels */
#define METER_GAP PX(@meter_gap:12)

/* NEEDLE: the dial's face (0 alpha for none), its scale, the red zone and the needle */
#define FACE @bg:vec4(0.08, 0.08, 0.08, 0.85)
#define SCALE_COLOR #d8d8d8 /* palette_color(0.0, 0.0, 0.0) colors it from PALETTE */
#define RED_ZONE #e03030
#define NEEDLE_COLOR @fg:#f2f2f2
#define PEAK_COLOR #ff3030
/* NEEDLE: 1 adds a thin needle in PEAK_COLOR at the held peak */
#define PEAK_NEEDLE 0
/* NEEDLE: line widths of the scale and the needle, pixels */
#define SCALE_WIDTH PX(@scale_width:2)
#define NEEDLE_WIDTH PX(@needle_width:2.5)

/* LEDS: how many segments, the gap between them (pixels), the lowest level shown (VU), and how bright an unlit
   segment is (0 to 1) */
#define SEGMENTS 24
#define SEGMENT_GAP PX(@segment_gap:2)
#define LED_FLOOR @led_floor:-30
#define LED_OFF @led_off:0.12
/* LEDS: 1 runs the ladders the other way, from the top (or the right) */
#define FLIP 0

/* Colors from PALETTE (see util/palette.glsl), and BEAT_FLASH, apply to LEDS, and to NEEDLE's parts whose color is
   palette_color(...) (none by default). LEDS color each segment by its place on the ladder (HEIGHT, green
   to red by default; SPECTRUM is the same here, LEVEL colors each ladder by its channel's level). */
#define COLOR_MODE HEIGHT
/* One to eight colors, comma separated, in order */
#define PALETTE #30c050, #30c050, #30c050, #e0c030, #e03030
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

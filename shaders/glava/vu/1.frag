in vec4 gl_FragCoord;

#request uniform "screen" screen
uniform ivec2 screen;

#request uniform "vu_l" vu_l
uniform float vu_l;   /* dBFS, with VU ballistics */
#request uniform "vu_r" vu_r
uniform float vu_r;
#request uniform "peak_l" peak_l
uniform float peak_l; /* dBFS, held */
#request uniform "peak_r" peak_r
uniform float peak_r;

#define NEEDLE 0
#define LEDS   1
#define AUTO   0
#define SIDE   1
#define STACK  2

#include "@vu.glsl"
#include ":vu.glsl"
#include ":util/palette.glsl"

out vec4 fragment;

#define DEG (3.14159265 / 180.0)

/* src over dst, both straight alpha */
vec4 over(vec4 dst, vec4 src) {
    float a = src.a + dst.a * (1.0 - src.a);
    return a > 0.0 ? vec4((src.rgb * src.a + dst.rgb * dst.a * (1.0 - src.a)) / a, a) : vec4(0.0);
}

/* coverage of a band `w` wide around distance 0, with a pixel of anti-aliasing */
float band(float d, float w) {
    return clamp(w * 0.5 - abs(d) + 0.5, 0.0, 1.0);
}

/* a VU reading's place on the classic scale: deflection follows voltage, +3 VU at full scale */
float scale_pos(float vu) {
    return clamp(pow(10.0, (vu - 3.0) / 20.0), 0.0, 1.0);
}

vec4 needle_meter(vec2 p, vec2 size, float vu, float peak_db) {
    vec4 c = vec4(0.0);
    /* the face: a rounded rectangle */
    float r = min(size.x, size.y) * 0.06;
    vec2 q = abs(p - size * 0.5) - (size * 0.5 - r);
    float face = clamp(0.5 - (length(max(q, 0.0)) - r), 0.0, 1.0);
    vec4 fc = FACE;
    c = vec4(fc.rgb, fc.a * face);
    if (face <= 0.0) return c;

    /* the pivot under the face's bottom edge; the scale an arc of 100 degrees around it */
    float across_ = min(size.y * 0.95, size.x * 0.5 / sin(50.0 * DEG));
    float radius = across_ * 0.9;
    /* a face too tall for its width holds the dial of a lower one, in its middle */
    float high = across_ / 0.95;
    vec2 pivot = vec2(size.x * 0.5, (size.y - high) * 0.5 - high * 0.15);
    vec2 d = p - pivot;
    float dist = length(d);
    float ang = atan(d.x, d.y); /* 0 straight up, positive to the right */
    float span = 50.0 * DEG;
    float t = (ang + span) / (2.0 * span); /* 0 to 1 along the scale */

    if (t >= 0.0 && t <= 1.0) {
        float zero = scale_pos(0.0);
        bool red = t >= zero;
        float sw = red ? SCALE_WIDTH * 2.5 : SCALE_WIDTH;
        float arc = band(dist - radius, sw);
        vec4 sc = red ? RED_ZONE : SCALE_COLOR;
        c = over(c, vec4(sc.rgb, sc.a * arc));
        /* ticks at the classic marks, pointing inward from the arc */
        const float marks[11] = float[](-20.0, -10.0, -7.0, -5.0, -3.0, -2.0, -1.0, 0.0, 1.0, 2.0, 3.0);
        for (int i = 0; i < 11; ++i) {
            float ta = (scale_pos(marks[i]) * 2.0 - 1.0) * span;
            float off = dist * sin(ang - ta); /* distance across the tick's line */
            float len = marks[i] == 0.0 || marks[i] == -20.0 || marks[i] == -10.0 ? 0.14 : 0.08;
            if (dist <= radius && dist >= radius * (1.0 - len)) {
                vec4 tc = marks[i] >= 0.0 ? RED_ZONE : SCALE_COLOR;
                c = over(c, vec4(tc.rgb, tc.a * band(off, SCALE_WIDTH)));
            }
        }
    }

    #if PEAK_NEEDLE == 1
    /* a thin needle at the held peak, under the level's; none while it rests at the scale's left end */
    float pv = scale_pos(peak_db - float(VU_REFERENCE));
    if (pv > 0.01) {
        float pa = (pv * 2.0 - 1.0) * span;
        vec2 pdir = vec2(sin(pa), cos(pa));
        float palong = dot(d, pdir);
        if (palong > radius * 0.35 && palong < radius * 1.06) {
            vec4 pc = PEAK_COLOR;
            c = over(c, vec4(pc.rgb, pc.a * band(d.x * pdir.y - d.y * pdir.x, NEEDLE_WIDTH * 0.5)));
        }
    }
    #endif

    /* the needle: from the pivot to past the scale */
    float na = (scale_pos(vu) * 2.0 - 1.0) * span;
    vec2 dir = vec2(sin(na), cos(na));
    float along = dot(d, dir);
    float across = d.x * dir.y - d.y * dir.x;
    if (along > 0.0 && along < radius * 1.06) {
        vec4 nc = NEEDLE_COLOR;
        c = over(c, vec4(nc.rgb, nc.a * band(across, NEEDLE_WIDTH)));
    }

    /* the peak lamp, top right */
    float lr = min(size.x, size.y) * 0.045;
    float lamp = clamp(lr - length(p - vec2(size.x - lr * 2.5, size.y - lr * 2.5)) + 0.5, 0.0, 1.0);
    vec4 pc = PEAK_COLOR;
    float lit = peak_db >= float(PEAK_LAMP) ? 1.0 : 0.15;
    c = over(c, vec4(pc.rgb, pc.a * lamp * lit));
    return c;
}

vec4 led_meter(vec2 p, vec2 size, float vu, float peak_vu, float level) {
    /* the ladder runs along the longer side */
    bool vertical = size.y >= size.x;
    float along = vertical ? p.y : p.x, length_ = vertical ? size.y : size.x;
    #if FLIP == 1
    along = length_ - along; /* from the top, or from the right */
    #endif
    float seg = length_ / float(SEGMENTS);
    int i = int(floor(along / seg));
    if (i < 0 || i >= SEGMENTS) return vec4(0.0);
    float in_seg = along - float(i) * seg;
    float cover = clamp(in_seg - SEGMENT_GAP * 0.5 + 0.5, 0.0, 1.0)
        * clamp(seg - SEGMENT_GAP * 0.5 - in_seg + 0.5, 0.0, 1.0);
    float t = (float(i) + 0.5) / float(SEGMENTS);
    float lo = mix(float(LED_FLOOR), 3.0, float(i) / float(SEGMENTS));
    float hi = mix(float(LED_FLOOR), 3.0, float(i + 1) / float(SEGMENTS));
    bool lit = vu >= lo;
    /* a peak over the top of the ladder lights the top segment */
    bool peak = peak_vu >= lo && (peak_vu < hi || i == SEGMENTS - 1) && peak_vu > float(LED_FLOOR);
    vec4 col = palette_color(t, t, level);
    return vec4(col.rgb, col.a * cover * (lit || peak ? 1.0 : float(LED_OFF)));
}

void main() {
    vec2 s = vec2(screen);
    #if _CHANNELS == 1 && DISABLE_MONO == 0
    /* setmirror mixed the channels: one meter, the whole window */
    float mvu = vu_l - float(VU_REFERENCE);
    #if STYLE == NEEDLE
    fragment = needle_meter(gl_FragCoord.xy, s, mvu, peak_l);
    #else
    fragment = led_meter(gl_FragCoord.xy, s, mvu, peak_l - float(VU_REFERENCE), scale_pos(mvu));
    #endif
    return;
    #endif
    #if LAYOUT == SIDE
    bool side = true;
    #elif LAYOUT == STACK
    bool side = false;
    #elif STYLE == NEEDLE
    bool side = s.x >= s.y; /* dials keep near their shape */
    #else
    bool side = s.x < s.y;  /* LED ladders run along the longer side: stacked in a wide window, full length */
    #endif
    float gap = METER_GAP;
    /* each meter's rectangle */
    vec2 size = side ? vec2((s.x - gap) * 0.5, s.y) : vec2(s.x, (s.y - gap) * 0.5);
    vec2 p = gl_FragCoord.xy;
    bool right;
    if (side) {
        right = p.x >= size.x + gap;
        if (!right && p.x >= size.x) { fragment = vec4(0.0); return; }
        if (right) p.x -= size.x + gap;
    } else {
        /* left above right */
        right = p.y < size.y;
        if (!right && p.y < size.y + gap) { fragment = vec4(0.0); return; }
        if (!right) p.y -= size.y + gap;
    }
    float vu = (right ? vu_r : vu_l) - float(VU_REFERENCE);
    float peak_db = right ? peak_r : peak_l;
    palette_right = right;
    #if STYLE == NEEDLE
    fragment = needle_meter(p, size, vu, peak_db);
    #else
    fragment = led_meter(p, size, vu, peak_db - float(VU_REFERENCE), scale_pos(vu));
    #endif
}

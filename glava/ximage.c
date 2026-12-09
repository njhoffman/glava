#include <X11/Xutil.h>

#include "ximage.h"

/* the channel `mask` selects in `pixel`, scaled to 0-255 */
static uint8_t channel(unsigned long pixel, unsigned long mask) {
    if (!mask) return 0;
    int shift = 0;
    while (!(mask & 1UL)) { mask >>= 1; ++shift; }
    unsigned long v = (pixel >> shift) & mask;
    return (uint8_t) ((v * 255UL + mask / 2) / mask);
}

void ximage_to_rgba(XImage* image, unsigned long red_mask, unsigned long green_mask, unsigned long blue_mask,
                    const uint8_t (*cmap)[3], size_t cmap_n, uint8_t* out) {
    for (int y = 0; y < image->height; ++y) {
        for (int x = 0; x < image->width; ++x) {
            unsigned long p = XGetPixel(image, x, y);
            uint8_t*      o = out + ((size_t) y * (size_t) image->width + (size_t) x) * 4;
            if (cmap) {
                bool in = p < cmap_n;
                o[0] = in ? cmap[p][0] : 0;
                o[1] = in ? cmap[p][1] : 0;
                o[2] = in ? cmap[p][2] : 0;
            } else {
                o[0] = channel(p, red_mask);
                o[1] = channel(p, green_mask);
                o[2] = channel(p, blue_mask);
            }
            o[3] = 255;
        }
    }
}

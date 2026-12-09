#ifndef GLAVA_XIMAGE_H
#define GLAVA_XIMAGE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <X11/Xlib.h>

/* The colors of an XImage whose pixel format has no OpenGL type (8 bits a pixel, 24 packed, ...), as RGBA bytes:
   out holds width * height * 4, rows top down, alpha 255. With cmap NULL a pixel is decoded through the channel
   masks (a TrueColor or DirectColor visual); otherwise it indexes cmap, cmap_n entries of R, G, B (a PseudoColor
   visual's colormap), and a pixel past it is black. Needs no display: XGetPixel reads the image's own data. */
void ximage_to_rgba(XImage* image, unsigned long red_mask, unsigned long green_mask, unsigned long blue_mask,
                    const uint8_t (*cmap)[3], size_t cmap_n, uint8_t* out);

#endif

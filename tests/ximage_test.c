/* ximage_to_rgba: the colors of X images whose pixel format OpenGL cannot take, without a display (TAP) */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <X11/Xutil.h>

#include "ximage.h"

static int failures = 0, test_no = 0;

static void ok(bool pass, const char* name) {
    ++test_no;
    printf("%sok %d - %s\n", pass ? "" : "not ", test_no, name);
    if (!pass) ++failures;
}

/* a client-side image: w x h, `bpp` bits a pixel, LSB first */
static void make_image(XImage* im, char* data, int w, int h, int depth, int bpp) {
    memset(im, 0, sizeof(*im));
    im->width = w; im->height = h; im->format = ZPixmap; im->data = data;
    im->byte_order = LSBFirst; im->bitmap_unit = 32; im->bitmap_bit_order = LSBFirst; im->bitmap_pad = 8;
    im->depth = depth; im->bits_per_pixel = bpp; im->bytes_per_line = w * bpp / 8;
    XInitImage(im);
}

static bool rgb(const uint8_t* px, int r, int g, int b) {
    return px[0] == r && px[1] == g && px[2] == b && px[3] == 255;
}

int main(void) {
    uint8_t out[4 * 4];
    XImage  im;

    /* 24 bits packed (3 bytes a pixel), TrueColor 0xff0000 / 0xff00 / 0xff */
    char packed[] = { 0x00, 0x00, (char) 0xff,  0x00, (char) 0x80, 0x00,  (char) 0xff, 0x00, 0x00,
                      (char) 0xff, (char) 0xff, (char) 0xff };
    make_image(&im, packed, 2, 2, 24, 24);
    ximage_to_rgba(&im, 0xff0000, 0xff00, 0xff, NULL, 0, out);
    ok(rgb(out, 255, 0, 0) && rgb(out + 4, 0, 128, 0) && rgb(out + 8, 0, 0, 255) && rgb(out + 12, 255, 255, 255),
       "24 bits packed: red, green, blue and white through the masks");

    /* 8 bits, TrueColor 3-3-2: full red is 0xe0, full blue 0x03 */
    char rgb332[] = { (char) 0xe0, 0x1c, 0x03, 0x00 };
    make_image(&im, rgb332, 4, 1, 8, 8);
    ximage_to_rgba(&im, 0xe0, 0x1c, 0x03, NULL, 0, out);
    ok(rgb(out, 255, 0, 0) && rgb(out + 4, 0, 255, 0) && rgb(out + 8, 0, 0, 255) && rgb(out + 12, 0, 0, 0),
       "8 bits TrueColor 3-3-2: each channel scaled to 0-255");

    /* 8 bits, PseudoColor: pixels index the colormap; one past it is black */
    const uint8_t cmap[3][3] = { { 0, 0, 0 }, { 10, 20, 30 }, { 255, 128, 0 } };
    char indexed[] = { 2, 1, 0, 7 };
    make_image(&im, indexed, 4, 1, 8, 8);
    memset(out, 0x55, sizeof(out));
    ximage_to_rgba(&im, 0, 0, 0, cmap, 3, out);
    ok(rgb(out, 255, 128, 0) && rgb(out + 4, 10, 20, 30) && rgb(out + 8, 0, 0, 0) && rgb(out + 12, 0, 0, 0),
       "8 bits PseudoColor: the colormap's colors, black past its end");

    printf("1..%d\n", test_no);
    return failures ? 1 : 0;
}

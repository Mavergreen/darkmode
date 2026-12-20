/* Unit test of dm.statusitems.v1's pure part (ds_statusitems.c): which images
   are glyphs (drawn as white masks on the dark bar). Builds on the host and the VM.
   Last line: STATUSITEMS-UNIT OK / STATUSITEMS-UNIT FAIL. */
#include "ds_statusitems.h"
#include <stdio.h>

static int g_fail;
static void expect(const char *label, int ok) {
    printf("%-60s %s\n", label, ok ? "ok" : "FAIL");
    if (!ok) g_fail = 1;
}

/* a size x size image: transparent, with a disc of the colour in the middle */
static CGImageRef disc(size_t size, CGFloat r, CGFloat g, CGFloat b, CGFloat a) {
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef c = CGBitmapContextCreate(NULL, size, size, 8, 0, cs, kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(cs);
    CGContextSetRGBFillColor(c, r, g, b, a);
    CGContextFillEllipseInRect(c, CGRectMake(size * 0.2, size * 0.2, size * 0.6, size * 0.6));
    CGImageRef img = CGBitmapContextCreateImage(c);
    CGContextRelease(c);
    return img;
}
/* 10.9's menu extras: a black disc with a white engraving line under it */
static CGImageRef engraved(void) {
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef c = CGBitmapContextCreate(NULL, 16, 16, 8, 0, cs, kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(cs);
    CGContextSetRGBFillColor(c, 1, 1, 1, 1);
    CGContextFillRect(c, CGRectMake(3, 0, 10, 2));
    CGContextSetRGBFillColor(c, 0, 0, 0, 1);
    CGContextFillEllipseInRect(c, CGRectMake(3, 3, 10, 10));
    CGImageRef img = CGBitmapContextCreateImage(c);
    CGContextRelease(c);
    return img;
}
/* the mask's coverage at (x, y), y from the bottom: 0..255, or -1 */
static int coverage(CGImageRef mask, size_t x, size_t y) {
    if (!mask) return -1;
    unsigned char px[16 * 16];
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceGray();
    CGContextRef c = CGBitmapContextCreate(px, 16, 16, 8, 16, cs, kCGImageAlphaNone);
    CGColorSpaceRelease(cs);
    CGContextDrawImage(c, CGRectMake(0, 0, 16, 16), mask);
    CGContextRelease(c);
    return px[(15 - y) * 16 + x];
}
/* a 16x16 black square (4..11) with, around it, a faint anti-aliased edge
   whose 8-bit premultiplied pixels un-premultiply to a slight colour: alpha
   38/255 (0.15), rgb 2, 6, 2 -> 0.05, 0.16, 0.05 */
static CGImageRef faint_edge(void) {
    unsigned char px[16 * 16 * 4] = { 0 };
    for (int y = 3; y <= 12; y++) for (int x = 3; x <= 12; x++) {
        unsigned char *p = px + (y * 16 + x) * 4;
        int inner = x >= 4 && x <= 11 && y >= 4 && y <= 11;
        p[0] = inner ? 0 : 2; p[1] = inner ? 0 : 6; p[2] = inner ? 0 : 2; p[3] = inner ? 255 : 38;
    }
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef c = CGBitmapContextCreate(px, 16, 16, 8, 64, cs, kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(cs);
    CGImageRef img = CGBitmapContextCreateImage(c);
    CGContextRelease(c);
    return img;
}
/* a grey disc with a red accent dot */
static CGImageRef accent(void) {
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef c = CGBitmapContextCreate(NULL, 16, 16, 8, 0, cs, kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(cs);
    CGContextSetRGBFillColor(c, 0.3, 0.3, 0.3, 1);
    CGContextFillEllipseInRect(c, CGRectMake(2, 2, 12, 12));
    CGContextSetRGBFillColor(c, 0.9, 0.1, 0.1, 1);
    CGContextFillRect(c, CGRectMake(10, 10, 3, 3));
    CGImageRef img = CGBitmapContextCreateImage(c);
    CGContextRelease(c);
    return img;
}
static int glyph(CGImageRef img) { int r = ds_statusitems_is_glyph(img); CGImageRelease(img); return r; }

int main(void) {
    expect("a black glyph", glyph(disc(16, 0, 0, 0, 1)) == 1);
    expect("a black glyph at half alpha", glyph(disc(16, 0, 0, 0, 0.5)) == 1);
    expect("a grey glyph (Time Machine's dimmed look)", glyph(disc(16, 0.45, 0.45, 0.45, 1)) == 1);
    expect("a colour icon is not a glyph", glyph(disc(16, 0.9, 0.1, 0.2, 1)) == 0);
    expect("a black glyph with a white engraving (10.9's menu extras)", glyph(engraved()) == 1);
    CGImageRef e = engraved(), m = ds_statusitems_glyph_mask(e);
    expect("its mask: the glyph covered", coverage(m, 8, 8) > 240);
    expect("its mask: the engraving not", coverage(m, 8, 1) >= 0 && coverage(m, 8, 1) < 15);
    if (m) CGImageRelease(m);
    CGImageRelease(e);
    CGImageRef g = disc(16, 0.45, 0.45, 0.45, 1);
    m = ds_statusitems_glyph_mask(g);
    expect("a grey glyph's mask: partly covered", coverage(m, 8, 8) > 120 && coverage(m, 8, 8) < 160);
    if (m) CGImageRelease(m);
    CGImageRelease(g);
    CGImageRef red = disc(16, 0.9, 0.1, 0.2, 1);
    expect("a colour icon has no mask", ds_statusitems_glyph_mask(red) == NULL);
    CGImageRelease(red);
    expect("a glyph whose faint edge un-premultiplies to a slight colour", glyph(faint_edge()) == 1);
    expect("a grey icon with a colour accent is not a glyph", glyph(accent()) == 0);
    expect("a white image is not a glyph", glyph(disc(16, 1, 1, 1, 1)) == 0);
    expect("too big: not a glyph", glyph(disc(128, 0, 0, 0, 1)) == 0);
    expect("an empty image is not a glyph", glyph(disc(16, 0, 0, 0, 0)) == 0);
    expect("no image", ds_statusitems_is_glyph(NULL) == 0);
    puts(g_fail ? "STATUSITEMS-UNIT FAIL" : "STATUSITEMS-UNIT OK");
    return g_fail;
}

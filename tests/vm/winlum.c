/* platform: macOS-only -- 10.9 VM, Aqua session */
#include <ApplicationServices/ApplicationServices.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* winlum <owner-name> — on a 10.9 Mac: the mean brightness (0 black .. 1 white) of the body of
   that app's largest on-screen document window (the middle of it, below the title bar),
   printed as %.3f. Exit 1 if the app has no such window. */

int main(int argc, char **argv) {
    if (argc != 2) { fprintf(stderr, "usage: winlum owner-name\n"); return 2; }
    CFArrayRef list = CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, kCGNullWindowID);
    if (!list) return 1;
    CGRect best = CGRectZero;
    CGWindowID bestid = 0;
    for (CFIndex i = 0; i < CFArrayGetCount(list); i++) {
        CFDictionaryRef d = CFArrayGetValueAtIndex(list, i);
        char owner[256] = "";
        CFStringRef o = CFDictionaryGetValue(d, kCGWindowOwnerName);
        if (o) CFStringGetCString(o, owner, sizeof owner, kCFStringEncodingUTF8);
        int layer = -1;
        CFNumberRef l = CFDictionaryGetValue(d, kCGWindowLayer);
        if (l) CFNumberGetValue(l, kCFNumberIntType, &layer);
        if (strcmp(owner, argv[1]) || layer != 0) continue;
        CGRect r;
        if (!CGRectMakeWithDictionaryRepresentation(CFDictionaryGetValue(d, kCGWindowBounds), &r)) continue;
        if (r.size.width * r.size.height <= best.size.width * best.size.height) continue;
        int id = 0;
        CFNumberGetValue(CFDictionaryGetValue(d, kCGWindowNumber), kCFNumberIntType, &id);
        best = r; bestid = (CGWindowID)id;
    }
    CFRelease(list);
    if (!bestid) return 1;
    CGImageRef img = CGWindowListCreateImage(CGRectNull, kCGWindowListOptionIncludingWindow, bestid,
                                             kCGWindowImageBoundsIgnoreFraming);
    if (!img) return 1;
    size_t w = CGImageGetWidth(img), h = CGImageGetHeight(img);
    unsigned char *px = calloc(w * h, 4);
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef c = CGBitmapContextCreate(px, w, h, 8, w * 4, cs, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGContextDrawImage(c, CGRectMake(0, 0, w, h), img);
    double sum = 0; long n = 0;
    for (size_t y = h * 6 / 10; y < h * 9 / 10; y++)
        for (size_t x = w / 4; x < w * 3 / 4; x++) {
            unsigned char *p = px + y * w * 4 + x * 4;
            sum += (p[0] + p[1] + p[2]) / 3.0 / 255; n++;
        }
    printf("%.3f\n", n ? sum / n : 0);
    return 0;
}

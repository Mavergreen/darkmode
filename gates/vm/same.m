#import <Foundation/Foundation.h>
#import <ApplicationServices/ApplicationServices.h>
/* gates/vm/same <a.png> <b.png> — the switching run's watch asks whether a
   window changed between two captures, as gates/analyze --diff scores it:
   changed when the pixels with a channel more than 2/255 apart are a
   fraction it prints above 0.0000 (1 in 20000 or more; a window's few
   corner pixels settling late are not a change), or the sizes differ, or
   either cannot be read. Exit 0 the same, 1 changed, 2 usage.
   Both drawn into device RGBA, as analyze reads them. 10.9 APIs; MRC. */
static unsigned char *pixels(const char *path, size_t *w, size_t *h) {
    CFURLRef u = CFURLCreateFromFileSystemRepresentation(NULL, (const UInt8 *)path, (CFIndex)strlen(path), false);
    CGImageSourceRef src = u ? CGImageSourceCreateWithURL(u, NULL) : NULL;
    if (u) CFRelease(u);
    CGImageRef img = src ? CGImageSourceCreateImageAtIndex(src, 0, NULL) : NULL;
    if (src) CFRelease(src);
    if (!img) return NULL;
    *w = CGImageGetWidth(img); *h = CGImageGetHeight(img);
    unsigned char *px = calloc(*w * *h, 4);
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef c = CGBitmapContextCreate(px, *w, *h, 8, *w * 4, cs, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(cs);
    if (c) { CGContextDrawImage(c, CGRectMake(0, 0, *w, *h), img); CGContextRelease(c); }
    CGImageRelease(img);
    return px;
}
int main(int argc, char **argv) {
    if (argc != 3) { fprintf(stderr, "usage: same <a.png> <b.png>\n"); return 2; }
    size_t aw = 0, ah = 0, bw = 0, bh = 0;
    unsigned char *a = pixels(argv[1], &aw, &ah), *b = pixels(argv[2], &bw, &bh);
    int same = a && b && aw == bw && ah == bh;
    size_t diff = 0, n = aw * ah;
    for (size_t i = 0; same && i < n; i++)
        for (int c = 0; c < 4; c++) if (abs(a[i * 4 + c] - b[i * 4 + c]) > 2) { diff++; break; }
    if (same && diff * 20000 >= n) same = 0;
    free(a); free(b);
    return same ? 0 : 1;
}

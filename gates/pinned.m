#include "catalogue.h"
#include <dlfcn.h>

/* gate_pinned_view: recorded CoreUI artwork drawn through the payload's
   CUIDraw replacement, so a widget only a real app draws can be checked
   headless. See catalogue.h. */

typedef int (*cuidraw_fn)(void *, CGRect, CGContextRef, CFDictionaryRef, CFDictionaryRef *);
typedef int (*paint_fn)(cuidraw_fn, void *, CGRect, CGContextRef, CFDictionaryRef, CFDictionaryRef *);

void *gate_payload;
static CGImageRef g_art;   /* the artwork the fake CoreUI draws for the current call */
static int fake_cuidraw(void *r, CGRect frame, CGContextRef c, CFDictionaryRef o, CFDictionaryRef *res) {
    (void)r; (void)o; (void)res;
    if (g_art) CGContextDrawImage(c, frame, g_art);
    return 0;
}

@interface GatePinned : NSView { CGImageRef art; CFDictionaryRef options; } @end
@implementation GatePinned
- (id)initWithArt:(CGImageRef)a options:(CFDictionaryRef)o {
    if ((self = [super initWithFrame:NSMakeRect(0, 0, CGImageGetWidth(a), CGImageGetHeight(a))])) { art = a; options = o; }
    return self;
}
- (void)drawRect:(NSRect)r {
    (void)r;
    CGContextRef c = (CGContextRef)[[NSGraphicsContext currentContext] graphicsPort];
    paint_fn paint = (paint_fn)(gate_payload ? dlsym(gate_payload, "ds_paint_cuidraw") : NULL);
    g_art = art;
    if (paint) paint(fake_cuidraw, NULL, NSRectToCGRect([self bounds]), c, options, NULL);
    else fake_cuidraw(NULL, NSRectToCGRect([self bounds]), c, options, NULL);   /* no payload: as 10.9 draws it */
    g_art = NULL;
}
@end

NSView *gate_pinned_view(const char *fixture, const char *widget, long value) {
    NSString *path = [NSString stringWithFormat:@"gates/widgets/%s.png", fixture];
    NSData *d = [NSData dataWithContentsOfFile:path];
    if (!d) return nil;
    CGImageSourceRef src = CGImageSourceCreateWithData((CFDataRef)d, NULL);
    CGImageRef img = src ? CGImageSourceCreateImageAtIndex(src, 0, NULL) : NULL;
    if (src) CFRelease(src);
    if (!img) return nil;
    NSMutableDictionary *o = [[NSMutableDictionary alloc] init];
    [o setObject:[NSString stringWithUTF8String:widget] forKey:@"widget"];
    [o setObject:@"normal" forKey:@"state"];
    if (value >= 0) [o setObject:[NSNumber numberWithLong:value] forKey:@"value"];
    return [[GatePinned alloc] initWithArt:img options:(CFDictionaryRef)o];
}

#ifndef IT_GRAB_H
#define IT_GRAB_H
/* For integration tests: a window as on screen. One not yet on screen grabs
   as NULL, which -[NSBitmapImageRep initWithCGImage:] asserts on (SIGABRT,
   once in a make check): give the window server a few turns, then say so
   and answer nil; the caller fails its check. */
#import <Cocoa/Cocoa.h>
static NSBitmapImageRep *it_grab(NSWindow *w) {
    CGImageRef img = NULL;
    for (int tries = 0; !img && tries < 20; tries++) {
        if (tries) [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
        img = CGWindowListCreateImage(CGRectNull, kCGWindowListOptionIncludingWindow,
                                      (CGWindowID)[w windowNumber], kCGWindowImageBoundsIgnoreFraming);
    }
    if (!img) {
        printf("  window %ld could not be grabbed\n", (long)[w windowNumber]);
        return nil;
    }
    NSBitmapImageRep *r = [[NSBitmapImageRep alloc] initWithCGImage:img];
    CGImageRelease(img);
    return r;
}
#endif

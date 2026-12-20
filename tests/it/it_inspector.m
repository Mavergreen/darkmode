#import <Cocoa/Cocoa.h>
#include "ds_textview.h"
#include "ds_textcolor.h"
#include "ds_listbg.h"
#include "ds_paint.h"

/* Regression test for a TextEdit crash (File > Duplicate while dark): a new
   window's text view turns on the inspector bar, which loads AppKit nibs that
   over-release system colours (harmless for the immortal catalog singletons).
   Our swapped NSColor class methods must hand out colours that survive that.
   Standalone (may use ObjC); manual retain/release like the real apps. */
int main(void) {
    @autoreleasepool { [NSApplication sharedApplication]; }
    ds_textcolor_install();
    ds_textview_install();
    ds_listbg_install();
    ds_set_active(1);
    for (int round = 0; round < 10; round++) {
        @autoreleasepool {
            NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 600, 400)
                styleMask:NSTitledWindowMask backing:NSBackingStoreBuffered defer:NO];
            NSScrollView *sv = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 600, 400)];
            NSTextView *tv = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 600, 400)];
            [sv setDocumentView:tv];
            [w setContentView:sv];
            [tv setRichText:YES];
            [tv setUsesInspectorBar:YES];
            [w orderFront:nil];
            [w display];
            [w orderOut:nil];
        }
    }
    /* the swapped class methods hand out one stable object per colour */
    int stable = [NSColor textColor] == [NSColor textColor] &&
                 [NSColor textBackgroundColor] == [NSColor textBackgroundColor];
    printf("stable swapped colours: %s\n", stable ? "ok" : "FAIL");
    printf("%s\n", stable ? "INSPECTOR OK" : "INSPECTOR FAIL");
    return stable ? 0 : 1;
}

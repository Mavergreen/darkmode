#import <Cocoa/Cocoa.h>
#import <WebKit/WebKit.h>
#include <objc/runtime.h>
#include "ds_webview.h"
#include "ds_paint.h"
#include "ds_params.h"
#include "it_fixes.h"

/* Integration test for ds_webview: a listed app's web view (Dictionary's
   DictionaryWebView) shows its page dark while active, through a user
   style sheet on its preferences, and exactly as before when inactive; an
   unlisted web view is untouched. Last line: WEBVIEW OK / WEBVIEW FAIL. */

static int g_fail = 0;
static void expect(const char *label, int ok) {
    printf("%-60s %s\n", label, ok ? "ok" : "FAIL");
    if (!ok) g_fail = 1;
}
static void settle(void) { [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.5]]; }
/* the page's background (a corner) and its brightest pixel (the text) */
static void look(NSView *v, CGFloat *bg, CGFloat *hi) {
    [v display];
    NSBitmapImageRep *r = [v bitmapImageRepForCachingDisplayInRect:v.bounds];
    [v cacheDisplayInRect:v.bounds toBitmapImageRep:r];
    NSColor *c = [[r colorAtX:2 y:2] colorUsingColorSpaceName:NSDeviceRGBColorSpace];
    *bg = ([c redComponent] + [c greenComponent] + [c blueComponent]) / 3;
    *hi = 0;
    for (NSInteger y = 0; y < r.pixelsHigh; y++) for (NSInteger x = 0; x < r.pixelsWide; x++) {
        NSColor *p = [[r colorAtX:x y:y] colorUsingColorSpaceName:NSDeviceRGBColorSpace];
        CGFloat l = ([p redComponent] + [p greenComponent] + [p blueComponent]) / 3;
        if (l > *hi) *hi = l;
    }
}
static WebView *page(Class k, NSRect at) {
    WebView *w = [[k alloc] initWithFrame:NSMakeRect(0, 0, 200, 60) frameName:nil groupName:nil];
    [w setPreferencesIdentifier:[NSString stringWithFormat:@"it_webview.%s", class_getName(k)]];
    NSWindow *win = [[NSWindow alloc] initWithContentRect:at styleMask:NSBorderlessWindowMask
                                                  backing:NSBackingStoreBuffered defer:NO];
    [win setContentView:w];
    [win orderFront:nil];
    [[w mainFrame] loadHTMLString:@"<html><body style='margin:0;background:#fff;color:#000;font:bold 30px Helvetica'>MMMM</body></html>" baseURL:nil];
    return w;
}

int main(void) { @autoreleasepool {
    [NSApplication sharedApplication];
    Class dict = objc_allocateClassPair([WebView class], "DictionaryWebView", 0);
    objc_registerClassPair(dict);
    Class itw = objc_allocateClassPair([WebView class], "ITWebView", 0);   /* a class only the records name */
    objc_registerClassPair(itw);
    it_fixes("it_webview", @{ @"dm.webview.listed.v1": @[ @{ @"class": @"NoSuchWebView" }, @{ @"class": @"DictionaryWebView" },
                                                          @{ @"class": @"ITWebView" } ] });
    ds_params_load();
    WebView *d = page(dict, NSMakeRect(100, 100, 200, 60)), *other = page([WebView class], NSMakeRect(100, 200, 200, 60));
    WebView *recd = page(itw, NSMakeRect(100, 300, 200, 60));
    settle();
    CGFloat bg, hi, obg, ohi;
    look(d, &bg, &hi);
    expect("light: the page is white", bg > 0.95);
    BOOL own_enabled = [[d preferences] userStyleSheetEnabled];

    ds_set_active(1);
    ds_webview_apply();
    settle();
    look(d, &bg, &hi);
    printf("  dark: background %.3f, brightest %.3f\n", bg, hi);
    expect("dark: Dictionary's page is dark", bg < 0.2);
    expect("dark: ... its text light", hi > 0.7);
    look(other, &obg, &ohi);
    expect("dark: an unlisted web view is untouched", obg > 0.95);
    look(recd, &obg, &ohi);
    expect("dark: a web view only the records name is dark", obg < 0.2);

    ds_set_active(0);
    ds_webview_apply();
    settle();
    look(d, &bg, &hi);
    expect("light again: the page is white", bg > 0.95);
    expect("light again: its own style-sheet setting is back", [[d preferences] userStyleSheetEnabled] == own_enabled);
} printf("%s\n", g_fail ? "WEBVIEW FAIL" : "WEBVIEW OK"); return g_fail; }

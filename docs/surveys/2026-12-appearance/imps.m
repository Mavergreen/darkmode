/* imps: where the appearance methods live (offset in the image, image path), and what a bare
   view, a window and +appearanceNamed: answer on a stock system.
   cc -framework Cocoa -o imps imps.m && ./imps */
#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>
#include <dlfcn.h>
@interface NSAppearance (Private) + (id)_defaultAppearance; - (NSString *)name; @end
static void imp(const char *cn, BOOL meta, const char *sn) {
    Class c = objc_getClass(cn); if (meta) c = object_getClass(c);
    Method m = class_getInstanceMethod(c, sel_registerName(sn));
    if (!m) { printf("%s %s: none\n", cn, sn); return; }
    IMP i = method_getImplementation(m); Dl_info d; dladdr((void *)i, &d);
    printf("%c[%s %s] 0x%lx %s\n", meta ? '+' : '-', cn, sn, (unsigned long)((char *)i - (char *)d.dli_fbase), d.dli_fname);
}
int main(void) { @autoreleasepool {
    [NSApplication sharedApplication];
    imp("NSView", 0, "effectiveAppearance"); imp("NSWindow", 0, "effectiveAppearance");
    imp("NSView", 0, "_appearanceBearingParent"); imp("NSWindow", 0, "_appearanceBearingParent");
    imp("NSView", 0, "_recacheEffectiveAppearance"); imp("NSView", 0, "_viewDidChangeAppearance:");
    imp("NSView", 0, "_recursiveSendViewDidChangeAppearance:"); imp("NSView", 0, "setAppearance:");
    imp("NSWindow", 0, "setAppearance:"); imp("NSView", 0, "_kitAppearance"); imp("NSWindow", 0, "_kitAppearance");
    imp("NSAppearance", 1, "_defaultAppearance"); imp("NSAppearance", 1, "currentAppearance");
    imp("NSAppearance", 1, "appearanceNamed:"); imp("NSAppearance", 0, "_isDefaultAppearance");
    imp("NSAppearance", 0, "name"); imp("NSView", 0, "viewDidMoveToWindow");
    imp("NSView", 0, "_setWindow:"); imp("NSView", 0, "_setSuperview:");
    NSView *v = [NSView new]; NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,100,100) styleMask:NSTitledWindowMask backing:NSBackingStoreBuffered defer:YES];
    printf("bare view: %s (%s) default: %s %p window: %s nsapp responds: %d\n", [[[v effectiveAppearance] name] UTF8String], class_getName([[v effectiveAppearance] class]),
           [[[NSAppearance _defaultAppearance] name] UTF8String], [NSAppearance _defaultAppearance], [[[w effectiveAppearance] name] UTF8String], [NSApp respondsToSelector:@selector(effectiveAppearance)]);
    printf("same object: view %d window %d; currentAppearance %s\n", [v effectiveAppearance] == [NSAppearance _defaultAppearance], [w effectiveAppearance] == [NSAppearance _defaultAppearance], [[[NSAppearance currentAppearance] name] UTF8String]);
    NSAppearance *x = [NSAppearance appearanceNamed:@"NSAppearanceNameDarkAqua"];
    printf("appearanceNamed DarkAqua: %p %s %s\n", x, class_getName([x class]), [[x name] UTF8String]);
}}

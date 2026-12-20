#import <Cocoa/Cocoa.h>
#import <dlfcn.h>
#include <string.h>
#include "ds_rebind.h"
#include "ds_core.h"

/* Headless proof that ds_rebind_symbol reroutes real CUIDraw calls to our hook.
   Run with no arg (baseline) and with "hook" (rebound); the hooked run must be
   markedly darker. This is a standalone test binary (may use ObjC freely — it is
   NOT the injected payload). */

extern void CUIDraw(void *r, CGRect f, CGContextRef c,
                    CFDictionaryRef o, CFDictionaryRef *res);

static void (*g_real)(void *, CGRect, CGContextRef, CFDictionaryRef, CFDictionaryRef *) = NULL;

static int g_test_active = 1;
static void CUIDraw_hook(void *r, CGRect f, CGContextRef c,
                         CFDictionaryRef o, CFDictionaryRef *res) {
    if (g_real) g_real(r, f, c, o, res);
    if (g_test_active) ds_paint_wash(c, f);
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        dlopen("/System/Library/PrivateFrameworks/CoreUI.framework/CoreUI", RTLD_NOW);
        g_real = (void (*)(void *, CGRect, CGContextRef, CFDictionaryRef, CFDictionaryRef *))
                 dlsym(RTLD_DEFAULT, "CUIDraw");

        if (argc > 1 && strcmp(argv[1], "hook") == 0) {
            g_test_active = (argc > 2 && strcmp(argv[2], "inactive") == 0) ? 0 : 1;
            ds_rebind_symbol("CUIDraw", (void *)CUIDraw_hook);
        }

        size_t w = 20, h = 20;
        unsigned char *px = calloc(w * h, 4);
        CGColorSpaceRef csp = CGColorSpaceCreateDeviceRGB();
        CGContextRef ctx = CGBitmapContextCreate(px, w, h, 8, w * 4, csp,
            kCGImageAlphaPremultipliedLast);
        CGContextSetRGBFillColor(ctx, 1, 1, 1, 1);
        CGContextFillRect(ctx, CGRectMake(0, 0, w, h));

        Class rc = NSClassFromString(@"CUIRenderer");
        id renderer = [rc alloc];
        if ([renderer respondsToSelector:@selector(initWithOptions:)])
            renderer = [renderer performSelector:@selector(initWithOptions:) withObject:@{}];
        else
            renderer = [renderer init];

        NSDictionary *opts = @{ @"widget": @"kCUIWidgetWindowFrame",
                                @"state": @"normal", @"is.flipped": @YES };
        CUIDraw((__bridge void *)renderer, CGRectMake(0, 0, w, h), ctx,
                (__bridge CFDictionaryRef)opts, NULL);

        printf("%d\n", (int)px[0]);
        CGContextRelease(ctx); CGColorSpaceRelease(csp); free(px);
        return 0;
    }
}

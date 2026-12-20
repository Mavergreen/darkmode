/* appkit-methods: every Objective-C method implemented in AppKit, as "<offset> <method>", the
   offsets otool -tV prints for the x86_64 slice.
   cc -framework Cocoa -o appkit-methods appkit-methods.m && ./appkit-methods > allm.txt */
#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>
#include <dlfcn.h>
int main(void) { @autoreleasepool {
    [NSApplication sharedApplication];
    Dl_info k; dladdr((void *)method_getImplementation(class_getInstanceMethod([NSView class], @selector(frame))), &k);
    int n = objc_getClassList(NULL, 0); Class *cl = malloc(sizeof(Class) * n); objc_getClassList(cl, n);
    for (int i = 0; i < n; i++) for (int meta = 0; meta < 2; meta++) {
        Class c = meta ? object_getClass(cl[i]) : cl[i]; unsigned mc; Method *m = class_copyMethodList(c, &mc);
        for (unsigned j = 0; j < mc; j++) { IMP p = method_getImplementation(m[j]); Dl_info d;
            if (dladdr((void *)p, &d) && d.dli_fbase == k.dli_fbase)
                printf("%lx %c[%s %s]\n", (unsigned long)((char *)p - (char *)d.dli_fbase), meta ? '+' : '-', class_getName(cl[i]), sel_getName(method_getName(m[j]))); }
        free(m); }
}}

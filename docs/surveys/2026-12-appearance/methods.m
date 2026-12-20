/* methods: the appearance methods 10.9 has, with type encodings, and NSAppearance's subclasses.
   cc -framework Cocoa -o methods methods.m && ./methods */
#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>
static void dump(const char *cn, BOOL meta, const char *filt) {
    Class c = objc_getClass(cn); if (!c) { printf("%s: no class\n", cn); return; }
    if (meta) c = object_getClass(c);
    unsigned n; Method *m = class_copyMethodList(c, &n);
    for (unsigned i = 0; i < n; i++) {
        const char *s = sel_getName(method_getName(m[i]));
        if (!filt || strcasestr(s, filt)) printf("%c[%s %s] %s\n", meta ? '+' : '-', cn, s, method_getTypeEncoding(m[i]));
    }
    free(m);
}
int main(int argc, char **argv) { @autoreleasepool {
    [NSApplication sharedApplication];
    dump("NSAppearance", 1, NULL); dump("NSAppearance", 0, NULL);
    dump("NSView", 0, "ppearance"); dump("NSWindow", 0, "ppearance"); dump("NSApplication", 0, "ppearance");
    dump("NSApplication", 0, "ffective");
    printf("superclass of NSAppearance: %s\n", class_getName(class_getSuperclass(objc_getClass("NSAppearance"))));
    int n = objc_getClassList(NULL, 0); Class *cl = malloc(sizeof(Class) * n); objc_getClassList(cl, n);
    for (int i = 0; i < n; i++) if (class_getSuperclass(cl[i]) == objc_getClass("NSAppearance")) printf("subclass: %s\n", class_getName(cl[i]));
}}

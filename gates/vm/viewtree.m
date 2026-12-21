#import <Cocoa/Cocoa.h>
#import <QuartzCore/QuartzCore.h>
#include <dlfcn.h>
#include <objc/runtime.h>

/* viewtree.dylib — a dev probe. With coverage on, the payload loads it when
   asked by notification (ds_coverage.h: DS_VIEWTREE_NOTE; gates/vm/probe.sh)
   and calls viewtree_dump(), on the main thread: every window's view tree to
   <the app's NSTemporaryDirectory>/viewtree-<pid>.txt (logged to the
   console), one view a line,
   indented by depth:
     <class> [<x> <y> <w> <h>] (screen points, top-left origin, as winlist)
       opaque=0|1 layer=<bg grey or -> draw=<image that implements drawRect:>
       bg=<-backgroundColor grey, if it answers one> drawsBg=<0|1, if it answers>
       cell=<its cell's class, for a control>
       title="<a button's title>" state=<0|1|-1> (a button; a pop-up's selected
       item's title and items=<its menu's item count> instead of state; a
       text field's string, line breaks as \n)
       cells="<title>=<state>,..." (a matrix's cells: radio groups)
       fg=<a text field's -textColor: grey, and catalog name if it has one>
       attrfg=<the foreground colour its attributed string carries, if any>
       sublayers=<class:bg grey,...> (its layer's sublayers that no view owns)
       contents=<w>x<h>:<mean grey> (an image its layer shows as contents)
   The last line is "TIME <seconds since 1970>", when the tree was read.
   Windows start "WINDOW <number> <title>". To find what paints a light area,
   read off the views that cover it. Then, for each class seen that is not
   AppKit's, up its superclasses to AppKit's:
     CLASS <class> : <superclass>
       -<selector> <type encoding>   (those naming colour, layer, draw or background)
       ivar <name> <type>
   MRC; 10.9 APIs. */

static FILE *g_out;
static NSMutableSet *g_classes;

static NSString *grey(NSColor *c) {
    NSColor *r = [c colorUsingColorSpaceName:NSCalibratedRGBColorSpace];
    if (!r) return @"pattern";
    return [NSString stringWithFormat:@"%.3f/%.2f",
            ([r redComponent] + [r greenComponent] + [r blueComponent]) / 3, [r alphaComponent]];
}

static NSString *named(NSColor *c) {
    NSString *g = grey(c);
    if ([[c colorSpaceName] isEqual:NSNamedColorSpace]) g = [g stringByAppendingFormat:@"(%@)", [c colorNameComponent]];
    return g;
}

/* an image's mean grey, from a 4x4 rendering of it */
static NSString *image_grey(CGImageRef img) {
    unsigned char px[4 * 4 * 4] = { 0 };
    CGColorSpaceRef sp = CGColorSpaceCreateDeviceRGB();
    CGContextRef c = CGBitmapContextCreate(px, 4, 4, 8, 16, sp, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(sp);
    if (!c) return @"?";
    CGContextDrawImage(c, CGRectMake(0, 0, 4, 4), img);
    CGContextRelease(c);
    double sum = 0, a = 0;
    for (int i = 0; i < 16; i++) { sum += px[i * 4] + px[i * 4 + 1] + px[i * 4 + 2]; a += px[i * 4 + 3]; }
    return a ? [NSString stringWithFormat:@"%zux%zu:%.3f", CGImageGetWidth(img), CGImageGetHeight(img), sum / 3 / a]
             : [NSString stringWithFormat:@"%zux%zu:clear", CGImageGetWidth(img), CGImageGetHeight(img)];
}

static const char *draw_image(NSView *v) {
    Method m = class_getInstanceMethod([v class], @selector(drawRect:));
    Dl_info i;
    if (!m || !dladdr((void *)method_getImplementation(m), &i) || !i.dli_fname) return "?";
    const char *s = strrchr(i.dli_fname, '/');
    return s ? s + 1 : i.dli_fname;
}

/* whether v's method sel returns this type (its encoding's first char):
   apps reuse getter names for other types (a Calendar view's
   -backgroundColor is not an object), so never message a result unchecked */
static int returns(id v, SEL sel, char type) {
    Method m = class_getInstanceMethod(object_getClass(v), sel);
    const char *e = m ? method_getTypeEncoding(m) : NULL;
    return e && (e[0] == type || (type == 'c' && e[0] == 'B'));
}

static void walk(NSView *v, int depth, CGFloat screenH) {
    NSRect r = [v convertRect:[v bounds] toView:nil];
    r = [[v window] convertRectToScreen:r];
    NSString *layer = @"-";
    if ([v layer] && [[v layer] backgroundColor])
        layer = grey([NSColor colorWithCGColor:[[v layer] backgroundColor]]);
    NSString *bg = @"";
    if (returns(v, @selector(backgroundColor), '@')) {
        id c = [v performSelector:@selector(backgroundColor)];
        if ([c isKindOfClass:[NSColor class]]) bg = [@" bg=" stringByAppendingString:grey(c)];
    }
    if (returns(v, @selector(drawsBackground), 'c'))
        bg = [bg stringByAppendingFormat:@" drawsBg=%d", (int)[(id)v drawsBackground]];
    if ([v isKindOfClass:[NSControl class]] && [(NSControl *)v cell])
        bg = [bg stringByAppendingFormat:@" cell=%s", object_getClassName([(NSControl *)v cell])];
    if ([v isKindOfClass:[NSPopUpButton class]]) {
        NSPopUpButton *p = (NSPopUpButton *)v;
        bg = [bg stringByAppendingFormat:@" title=\"%@\" items=%ld", [p titleOfSelectedItem] ?: @"", (long)[p numberOfItems]];
    } else if ([v isKindOfClass:[NSButton class]])
        bg = [bg stringByAppendingFormat:@" title=\"%@\" state=%ld", [(NSButton *)v title] ?: @"", (long)[(NSButton *)v state]];
    else if ([v isKindOfClass:[NSTextField class]])
        bg = [bg stringByAppendingFormat:@" title=\"%@\"",
              [[(NSTextField *)v stringValue] stringByReplacingOccurrencesOfString:@"\n" withString:@"\\n"] ?: @""];
    else if ([v isKindOfClass:[NSMatrix class]]) {
        NSMutableArray *cs = [NSMutableArray array];
        for (NSCell *c in [(NSMatrix *)v cells]) [cs addObject:[NSString stringWithFormat:@"%@=%ld", [c title], (long)[c state]]];
        bg = [bg stringByAppendingFormat:@" cells=\"%@\"", [cs componentsJoinedByString:@","]];
    }
    NSMutableArray *subl = [NSMutableArray array];
    NSMutableSet *owned = [NSMutableSet set];   /* subviews' layers; a delegate is not retained, never message it */
    for (NSView *s in [v subviews]) if ([s layer]) [owned addObject:[NSValue valueWithPointer:[s layer]]];
    for (CALayer *l in [[v layer] sublayers]) {
        if ([owned containsObject:[NSValue valueWithPointer:l]]) continue;
        [subl addObject:[NSString stringWithFormat:@"%s:%@", object_getClassName(l),
                         [l backgroundColor] ? grey([NSColor colorWithCGColor:[l backgroundColor]]) : @"-"]];
    }
    id contents = [[v layer] contents];
    if (contents && CFGetTypeID((CFTypeRef)contents) == CGImageGetTypeID())
        bg = [bg stringByAppendingFormat:@" contents=%@", image_grey((CGImageRef)contents)];
    else if ([contents isKindOfClass:[NSImage class]]) {
        CGImageRef ci = [(NSImage *)contents CGImageForProposedRect:NULL context:nil hints:nil];
        bg = [bg stringByAppendingFormat:@" contents=NSImage:%@", ci ? image_grey(ci) : @"?"];
    } else if (contents)
        bg = [bg stringByAppendingFormat:@" contents=%s", object_getClassName(contents)];
    if ([subl count]) bg = [bg stringByAppendingFormat:@" sublayers=%@", [subl componentsJoinedByString:@","]];
    if ([v isKindOfClass:[NSTextField class]]) {
        NSTextField *t = (NSTextField *)v;
        if ([t textColor]) bg = [bg stringByAppendingFormat:@" fg=%@", named([t textColor])];
        NSAttributedString *a = [t attributedStringValue];
        NSColor *af = [a length] ? [a attribute:NSForegroundColorAttributeName atIndex:0 effectiveRange:NULL] : nil;
        if (af) bg = [bg stringByAppendingFormat:@" attrfg=%@", named(af)];
    }
    fprintf(g_out, "%*s%s [%.0f %.0f %.0f %.0f] opaque=%d hidden=%d layer=%s draw=%s%s\n", depth * 2, "",
            object_getClassName(v), NSMinX(r), screenH - NSMaxY(r), NSWidth(r), NSHeight(r),
            [v isOpaque], [v isHidden], [layer UTF8String], draw_image(v), [bg UTF8String]);
    for (Class k = [v class]; k && ![g_classes containsObject:NSStringFromClass(k)]; k = class_getSuperclass(k)) {
        Dl_info i;
        if (dladdr((void *)k, &i) && i.dli_fname && strstr(i.dli_fname, "/AppKit.framework/")) break;
        [g_classes addObject:NSStringFromClass(k)];
    }
    for (NSView *s in [v subviews]) walk(s, depth + 1, screenH);
}

static int interesting(const char *sel) {
    static const char *words[] = { "olor", "ayer", "draw", "Draw", "ackground", "ppearance", 0 };
    for (int i = 0; words[i]; i++) if (strstr(sel, words[i])) return 1;
    return 0;
}

static void classes(void) {
    for (NSString *n in [[g_classes allObjects] sortedArrayUsingSelector:@selector(compare:)]) {
        Class k = NSClassFromString(n);
        fprintf(g_out, "CLASS %s : %s\n", [n UTF8String], class_getName(class_getSuperclass(k)));
        unsigned c; Method *ms = class_copyMethodList(k, &c);
        for (unsigned j = 0; j < c; j++)
            if (interesting(sel_getName(method_getName(ms[j]))))
                fprintf(g_out, "  -%s %s\n", sel_getName(method_getName(ms[j])), method_getTypeEncoding(ms[j]));
        free(ms);
        Ivar *is = class_copyIvarList(k, &c);
        for (unsigned j = 0; j < c; j++) fprintf(g_out, "  ivar %s %s\n", ivar_getName(is[j]), ivar_getTypeEncoding(is[j]));
        free(is);
    }
}

/* A test's hook, asked for by a file "viewtree-hooks" in the app's temp dir
   (tests/vm/prefpane-test.sh): the payload's ds_prefpane_add_row, twice, on a
   bare NSView that is in no window: "HOOK ds_prefpane_add_row bare <r> <r> ...";
   then on a view whose box spans the two-item pop-up's row: "HOOK ... across <r> ..."; then beside
   a caption reaching under the pop-up: "HOOK ... tall <r> ours <n> under <0|1>". Last (though
   asked first, so that the one line the payload logs is its): ds_prefpane_hookable on the real LookPref and on NSObject (no -willSelect, as a General pane of
   another build might be): "HOOK ds_prefpane_hookable LookPref <r> NSObject <r>" ("absent" if the
   payload has no such function). */
static void hooks(NSString *tmp) {
    if (![[NSFileManager defaultManager] fileExistsAtPath:[tmp stringByAppendingPathComponent:@"viewtree-hooks"]]) return;
    /* hookable first: the payload logs one unexpected layout per process, so the line logged is its */
    int (*hookable)(Class) = (int (*)(Class))dlsym(RTLD_DEFAULT, "ds_prefpane_hookable");
    int lp = hookable ? hookable(objc_getClass("LookPref")) : -1, no = hookable ? hookable([NSObject class]) : -1;
    int (*add)(id) = (int (*)(id))dlsym(RTLD_DEFAULT, "ds_prefpane_add_row");
    if (!add) { fprintf(g_out, "HOOK ds_prefpane_add_row absent\n"); return; }
    NSView *bare = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 400, 300)];
    int a = add(bare), b = add(bare);
    fprintf(g_out, "HOOK ds_prefpane_add_row bare %d %d subviews %lu\n", a, b, (unsigned long)[[bare subviews] count]);
    [bare release];
    /* a two-item pop-up at the top, and a box from beside it to the bottom: across the pop-up's row */
    NSView *across = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 400, 300)];
    NSPopUpButton *pop = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(150, 260, 140, 26) pullsDown:NO];
    [pop addItemsWithTitles:@[ @"Blue", @"Graphite" ]];
    NSBox *box = [[NSBox alloc] initWithFrame:NSMakeRect(10, 10, 120, 280)];
    [across addSubview:pop]; [across addSubview:box];
    int c = add(across);
    fprintf(g_out, "HOOK ds_prefpane_add_row across %d subviews %lu box %s frame %s\n", c, (unsigned long)[[across subviews] count],
            [NSStringFromRect([box frame]) UTF8String], [NSStringFromRect([across frame]) UTF8String]);
    [pop release]; [box release]; [across release];
    /* a two-item pop-up and, beside it, a caption reaching 20 points under it (as one wrapped by a
       localization): a row, every control of it (tags 0x444d5001...) under the caption */
    NSView *tall = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 400, 300)];
    pop = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(150, 260, 140, 26) pullsDown:NO];
    [pop addItemsWithTitles:@[ @"Blue", @"Graphite" ]];
    NSTextField *cap = [[NSTextField alloc] initWithFrame:NSMakeRect(295, 240, 100, 44)];   /* 16 to 60 down */
    [tall addSubview:pop]; [tall addSubview:cap];
    int t = add(tall);
    CGFloat h = [tall frame].size.height, cap_bottom = h - NSMinY([cap frame]), first = h;
    unsigned long ours = 0;
    for (NSView *v in [tall subviews])
        if ([v tag] >= 0x444d5001 && [v tag] <= 0x444d5006) { ours++; if (h - NSMaxY([v frame]) < first) first = h - NSMaxY([v frame]); }
    fprintf(g_out, "HOOK ds_prefpane_add_row tall %d ours %lu under %d\n", t, ours, first >= cap_bottom);
    [pop release]; [cap release]; [tall release];
    if (!hookable) { fprintf(g_out, "HOOK ds_prefpane_hookable absent\n"); return; }
    fprintf(g_out, "HOOK ds_prefpane_hookable LookPref %d NSObject %d\n", lp, no);
}

static void dump(void) {
    NSString *p = [NSTemporaryDirectory() stringByAppendingPathComponent:
                   [NSString stringWithFormat:@"viewtree-%d.txt", getpid()]];
    g_out = fopen([p fileSystemRepresentation], "w");
    NSLog(@"viewtree: %@%@", p, g_out ? @"" : @" (cannot write)");
    if (!g_out) return;
    g_classes = [NSMutableSet set];
    CGFloat screenH = NSMaxY([[[NSScreen screens] objectAtIndex:0] frame]);
    for (NSWindow *w in [NSApp windows]) {
        if (![w isVisible]) continue;
        fprintf(g_out, "WINDOW %ld %s\n", (long)[w windowNumber], [[w title] UTF8String]);
        walk([[w contentView] superview] ? [[w contentView] superview] : [w contentView], 1, screenH);
    }
    classes();
    hooks(NSTemporaryDirectory());
    fprintf(g_out, "TIME %.3f\n", [[NSDate date] timeIntervalSince1970]);   /* when the tree was read */
    fclose(g_out);
}

__attribute__((visibility("default"))) void viewtree_dump(void) {
    @autoreleasepool { dump(); }
}

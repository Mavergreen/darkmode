/* standin-proof: the stand-in (an NSAquaAppearance subclass named Dark Aqua) with both
   effectiveAppearance getters replaced; prints what windows and views answer, whether a text
   field stays opaque, and whether a button and a text field render the same as before the hook.
   cc -framework Cocoa -o standin-proof standin-proof.m && ./standin-proof */
#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>
@interface NSAppearance (P) + (id)_defaultAppearance; - (BOOL)_isDefaultAppearance; - (id)_coreUICatalog; - (void *)_coreUIRenderer; - (NSString *)name; - (id)_initWithCoreUIRenderer:(void *)r name:(NSString *)n; @end
static id standin; static int dark;
static IMP origView, origWin;
static id viewEff(id s, SEL c) { id a = ((id(*)(id,SEL))origView)(s, c); return (!a && dark) ? standin : a; }
static id winEff(id s, SEL c) { id a = ((id(*)(id,SEL))origWin)(s, c); return (!a && dark) ? standin : a; }
static id standinName(id s, SEL c) { return @"NSAppearanceNameDarkAqua"; }
static NSData *render(NSView *v) { NSBitmapImageRep *r = [v bitmapImageRepForCachingDisplayInRect:[v bounds]]; [v cacheDisplayInRect:[v bounds] toBitmapImageRep:r]; return [NSData dataWithBytes:[r bitmapData] length:[r bytesPerRow] * [r pixelsHigh]]; }
int main(void) { @autoreleasepool {
    [NSApplication sharedApplication];
    id def = [NSAppearance _defaultAppearance], aqua = [NSAppearance appearanceNamed:@"NSAppearanceNameAqua"], dk = [NSAppearance appearanceNamed:@"NSAppearanceNameDarkAqua"];
    printf("default %s %p isDefault %d | appearanceNamed Aqua %s %p same %d isDefault %d | DarkAqua %s isDefault %d catalog==aqua %d renderer==aqua %d\n",
        class_getName([def class]), def, [def _isDefaultAppearance], class_getName([aqua class]), aqua, aqua == def, [aqua _isDefaultAppearance],
        class_getName([dk class]), [dk _isDefaultAppearance], [dk _coreUICatalog] == [aqua _coreUICatalog], [dk _coreUIRenderer] == [aqua _coreUIRenderer]);
    Class sub = objc_allocateClassPair([def class], "StandinProofDarkAqua", 0);
    class_addMethod(sub, @selector(name), (IMP)standinName, "@16@0:8"); objc_registerClassPair(sub);
    standin = [[sub alloc] _initWithCoreUIRenderer:[def _coreUIRenderer] name:@"NSAppearanceNameAqua"];
    printf("standin %s name %s isDefault %d catalog==aqua %d\n", class_getName([standin class]), [[standin name] UTF8String], [standin _isDefaultAppearance], [standin _coreUICatalog] == [aqua _coreUICatalog]);
    NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(100,100,300,200) styleMask:NSTitledWindowMask backing:NSBackingStoreBuffered defer:NO];
    NSButton *b = [[NSButton alloc] initWithFrame:NSMakeRect(20,20,120,32)]; [b setBezelStyle:NSRoundedBezelStyle]; [b setTitle:@"Button"];
    NSTextField *t = [[NSTextField alloc] initWithFrame:NSMakeRect(20,80,200,22)]; [t setStringValue:@"Hello text"];
    [[w contentView] addSubview:b]; [[w contentView] addSubview:t]; [w orderFront:nil];
    NSWindow *wa = [[NSWindow alloc] initWithContentRect:NSMakeRect(450,100,200,100) styleMask:NSTitledWindowMask backing:NSBackingStoreBuffered defer:NO];
    [wa setAppearance:aqua]; NSView *va = [[NSView alloc] initWithFrame:NSMakeRect(0,0,10,10)]; [[wa contentView] addSubview:va];
    NSData *b0 = render(b), *t0 = render(t);
    origView = method_setImplementation(class_getInstanceMethod([NSView class], @selector(effectiveAppearance)), (IMP)viewEff);
    origWin = method_setImplementation(class_getInstanceMethod([NSWindow class], @selector(effectiveAppearance)), (IMP)winEff);
    dark = 1;
    printf("dark: window %s view %s button %s windowless %s | explicit-aqua window %s its view %s | tf opaque %d\n",
        [[[w effectiveAppearance] name] UTF8String], [[[[w contentView] effectiveAppearance] name] UTF8String], [[[b effectiveAppearance] name] UTF8String],
        [[[[NSView new] effectiveAppearance] name] UTF8String], [[[wa effectiveAppearance] name] UTF8String], [[[va effectiveAppearance] name] UTF8String], [[t cell] isOpaque]);
    [b setNeedsDisplay:YES]; [t setNeedsDisplay:YES];
    NSData *b1 = render(b), *t1 = render(t);
    printf("button identical %d, textfield identical %d\n", [b0 isEqual:b1], [t0 isEqual:t1]);
    dark = 0; printf("light again: window %s\n", [[[w effectiveAppearance] name] UTF8String]);
}}

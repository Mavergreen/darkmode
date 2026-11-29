// refdump.m — dump resolved Dark Mode (NSAppearanceNameDarkAqua) colors + materials.
// Build on modern macOS (10.14+):  clang -framework Cocoa -o refdump refdump.m
// Run (on the machine whose Dark Mode you want to capture):
//   ./refdump > mojave-10.14.dark
#import <Cocoa/Cocoa.h>

static void emit(const char *name, NSColor *c) {
    NSColor *s = [c colorUsingColorSpace:[NSColorSpace sRGBColorSpace]];
    if (!s) { fprintf(stderr, "unresolved: %s\n", name); return; }
    printf("%-28s = %.3f %.3f %.3f %.3f\n", name,
           s.redComponent, s.greenComponent, s.blueComponent, s.alphaComponent);
}

static void emit_material(const char *name, NSVisualEffectMaterial mat) {
    NSRect r = NSMakeRect(0, 0, 40, 40);
    NSVisualEffectView *v = [[NSVisualEffectView alloc] initWithFrame:r];
    v.material = mat;
    v.state = NSVisualEffectStateActive;
    v.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];  // render the DARK material
    NSBitmapImageRep *rep = [v bitmapImageRepForCachingDisplayInRect:r];
    [v cacheDisplayInRect:r toBitmapImageRep:rep];
    NSColor *px = [[rep colorAtX:20 y:20] colorUsingColorSpace:[NSColorSpace sRGBColorSpace]];
    if (px)
        printf("%-28s = %.3f %.3f %.3f %.3f\n", name,
               px.redComponent, px.greenComponent, px.blueComponent, px.alphaComponent);
    else
        fprintf(stderr, "material unsampled: %s\n", name);
}

static void dumpAll(void) {
    emit("labelColor",                 [NSColor labelColor]);
    emit("secondaryLabelColor",        [NSColor secondaryLabelColor]);
    emit("tertiaryLabelColor",         [NSColor tertiaryLabelColor]);
    emit("quaternaryLabelColor",       [NSColor quaternaryLabelColor]);
    emit("textColor",                  [NSColor textColor]);
    emit("textBackgroundColor",        [NSColor textBackgroundColor]);
    emit("selectedTextBackgroundColor",[NSColor selectedTextBackgroundColor]);
    emit("windowBackgroundColor",      [NSColor windowBackgroundColor]);
    emit("underPageBackgroundColor",   [NSColor underPageBackgroundColor]);
    emit("controlBackgroundColor",     [NSColor controlBackgroundColor]);
    emit("controlColor",               [NSColor controlColor]);
    emit("controlTextColor",           [NSColor controlTextColor]);
    emit("disabledControlTextColor",   [NSColor disabledControlTextColor]);
    emit("selectedContentBackgroundColor", [NSColor selectedContentBackgroundColor]);
    emit("separatorColor",             [NSColor separatorColor]);
    emit("gridColor",                  [NSColor gridColor]);
    emit("headerTextColor",            [NSColor headerTextColor]);
    emit("linkColor",                  [NSColor linkColor]);

    emit("systemRed",    [NSColor systemRedColor]);
    emit("systemOrange", [NSColor systemOrangeColor]);
    emit("systemYellow", [NSColor systemYellowColor]);
    emit("systemGreen",  [NSColor systemGreenColor]);
    emit("systemBlue",   [NSColor systemBlueColor]);
    emit("systemPurple", [NSColor systemPurpleColor]);
    emit("systemPink",   [NSColor systemPinkColor]);
    emit("systemTeal",   [NSColor systemTealColor]);
    emit("systemGray",   [NSColor systemGrayColor]);

    // Materials: best-effort effective flat color (10.9 can't do vibrancy).
    emit_material("material.titlebar", NSVisualEffectMaterialTitlebar);
    emit_material("material.menu",     NSVisualEffectMaterialMenu);
    emit_material("material.sidebar",  NSVisualEffectMaterialSidebar);
    emit_material("material.sheet",    NSVisualEffectMaterialSheet);
    emit_material("material.hud",      NSVisualEffectMaterialHUDWindow);
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        NSOperatingSystemVersion ov = [[NSProcessInfo processInfo] operatingSystemVersion];
        printf("# os=%ld.%ld.%ld appearance=NSAppearanceNameDarkAqua\n",
               (long)ov.majorVersion, (long)ov.minorVersion, (long)ov.patchVersion);
        NSAppearance *dark = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
        if (@available(macOS 11.0, *)) {
            [dark performAsCurrentDrawingAppearance:^{ dumpAll(); }];
        } else {
            NSAppearance *save = [NSAppearance currentAppearance];
            [NSAppearance setCurrentAppearance:dark];
            dumpAll();
            [NSAppearance setCurrentAppearance:save];
        }
    }
    return 0;
}

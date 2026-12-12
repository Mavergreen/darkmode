#include "catalogue.h"
#include <objc/message.h>
#include <dlfcn.h>
/* a fix entry's rules: ours only, relations from the role native proves */
#define F(role) "an app's fixed colour under dm.appviews.fixed-getter; relations from role." role

/* The catalogue: one entry per class of object found wrong in dark.
   Probes are placed relative to the control's own bounds, so a probe means
   the same part on 10.9 and on the host. Rules are relations proved on host
   DarkAqua (gates/reference.sh); "ours only" marks where we keep 10.9 on
   purpose. Adding a class = adding an entry here, then rerunning
   gates/reference.sh on the host and it_catalogue on the VM.
   The CoreUI widgets the entries draw, for corpus.sh's WIDGET report (a
   widget an app draws that is not listed here is a candidate entry): */
/* widgets: pushbutton kCUIWidgetButtonRoundHelp popupbutton combobox segmentedbutton kCUIWidgetFrameColorWell kCUIWidgetButtonComboBoxTextured kCUIWidgetButtonPopUpTextured kCUIWidgetButtonSegmentedSCurve slider */

#define AT(n, fx, fy, dx, dy)               { n, GATE_AT, fx, fy, dx, dy, 0, 0, 0, 0 }
#define RECT(n, m, fx, fy, dx, dy, fw, fh, dw, dh) { n, m, fx, fy, dx, dy, fw, fh, dw, dh }

static NSView *button(NSBezelStyle style, CGFloat w, CGFloat h) {
    NSButton *b = [[NSButton alloc] initWithFrame:NSMakeRect(0, 0, w, h)];
    [b setBezelStyle:style];
    [b setTitle:@""];
    return b;
}

/* A legacy scroll bar over content: the scroller's own slot and knob
   drawing (the methods ds_scroller replaces on 10.9) over a textBackground
   fill. Drawn directly because the modern host leaves scroll bars out of a
   view snapshot. */
@interface GateScrollerView : NSView { NSScroller *s; } @end
@implementation GateScrollerView
- (id)initWithFrame:(NSRect)f {
    if ((self = [super initWithFrame:f])) {
        s = [[NSScroller alloc] initWithFrame:[self bounds]];
        if ([s respondsToSelector:@selector(setScrollerStyle:)]) [s setScrollerStyle:NSScrollerStyleLegacy];
        [s setKnobProportion:0.2]; [s setDoubleValue:0]; [s setEnabled:YES];
    }
    return self;
}
- (void)drawRect:(NSRect)r {
    [[NSColor textBackgroundColor] set]; NSRectFill([self bounds]);
    [s setFrame:[self bounds]];
    /* not in the view tree, so it inherits no appearance: hand it ours, or
       10.14 draws it light in DarkAqua */
    if ([s respondsToSelector:@selector(setAppearance:)])
        [s performSelector:@selector(setAppearance:) withObject:[self performSelector:@selector(effectiveAppearance)]];
    [s drawKnobSlotInRect:[self bounds] highlight:NO];
    [s drawKnob];
}
@end
static void small(NSControl *c) { [[c cell] setControlSize:NSSmallControlSize]; [c setFont:[NSFont systemFontOfSize:11]]; }
static NSView *popup(void) {
    NSPopUpButton *p = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0, 0, 100, 22) pullsDown:NO];
    small(p); [p addItemWithTitle:@"H"];
    return p;
}
static NSView *slider(void) {
    NSSlider *s = [[NSSlider alloc] initWithFrame:NSMakeRect(0, 0, 200, 21)];
    [s setMinValue:0]; [s setMaxValue:1]; [s setDoubleValue:0.2];
    return s;
}
static NSView *combo(CGFloat h, BOOL sm) {
    NSComboBox *c = [[NSComboBox alloc] initWithFrame:NSMakeRect(0, 0, 70, h)];
    if (sm) small(c); else [c setFont:[NSFont systemFontOfSize:11]];
    [c setStringValue:@"88"];
    return c;
}
static NSView *segments(CGFloat h, NSSegmentStyle style, NSSegmentSwitchTracking tracking, NSInteger selected) {
    NSSegmentedControl *s = [[NSSegmentedControl alloc] initWithFrame:NSMakeRect(0, 0, 126, h)];
    [[s cell] setControlSize:NSSmallControlSize];
    if (style != NSSegmentStyleAutomatic) [s setSegmentStyle:style];
    [s setSegmentCount:3];
    [[s cell] setTrackingMode:tracking];
    NSArray *labels = [NSArray arrayWithObjects:@"B", @"I", @"U", nil];
    for (NSInteger i = 0; i < 3; i++) { [s setLabel:[labels objectAtIndex:i] forSegment:i]; [s setWidth:40 forSegment:i]; }
    if (selected >= 0) [s setSelectedSegment:selected];
    return s;
}
/* a titled window, not key, its frame view: the title bar, its title, the
   window's own background below */
static NSView *titled(NSUInteger extra) {
    NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(200, 200, 300, 80)
        styleMask:NSTitledWindowMask | NSClosableWindowMask | extra backing:NSBackingStoreBuffered defer:NO];
    [w setReleasedWhenClosed:NO];
    [w setTitle:@"MMMMMMMM"];
    if (extra & NSTexturedBackgroundWindowMask) {   /* a bottom bar, as Font Book's */
        [w setAutorecalculatesContentBorderThickness:NO forEdge:NSMinYEdge];
        [w setContentBorderThickness:22 forEdge:NSMinYEdge];
    }
    return [[w contentView] superview];
}
static NSView *searchfield(void) {
    NSSearchField *f = [[NSSearchField alloc] initWithFrame:NSMakeRect(0, 0, 160, 22)];
    return f;
}
/* an unchecked checkbox or radio button with no title: the view is its box */
static NSView *toggle(NSButtonType t, NSInteger state) {
    NSButton *b = [[NSButton alloc] initWithFrame:NSMakeRect(0, 0, 18, 18)];
    [b setButtonType:t];
    [b setTitle:@""];
    [b setState:state];
    return b;
}
/* a textured button with a title, as Calendar's "Calendars" and Mail's */
static NSView *textured_titled(void) {
    NSButton *b = (NSButton *)button(NSTexturedRoundedBezelStyle, 80, 25);
    [b setTitle:@"MMMM"];
    return b;
}
/* a textured pop-up with a title (TextEdit's font and style pop-ups) */
static NSView *textured_popup_titled(void) {
    NSPopUpButton *p = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0, 0, 100, 25) pullsDown:NO];
    [p setBezelStyle:NSTexturedRoundedBezelStyle];
    [p addItemWithTitle:@"MMMM"];
    return p;
}
/* a flipped container, as TextEdit's format bar (__NSInspectorBarView) is:
   CoreUI is then asked to draw flipped */
@interface GateFlipped : NSView @end
@implementation GateFlipped
- (BOOL)isFlipped { return YES; }
@end
/* a combo box with the textured cell (TextEdit's font-size field), at its
   size and control size, in a flipped view */
static NSView *textured_combo_live(void) {
    Class tc = NSClassFromString(@"NSTexturedComboBox");   /* 10.9's; not the host's */
    NSComboBox *c = [[(tc ? tc : [NSComboBox class]) alloc] initWithFrame:NSMakeRect(0, 0, 45, 19)];
    Class k = NSClassFromString(@"NSTexturedComboBoxCell");
    if (k && ![[c cell] isKindOfClass:k]) [c setCell:[[k alloc] initTextCell:@"12"]];
    [[c cell] setControlSize:NSMiniControlSize];   /* TextEdit's format bar: mini */
    [[c cell] setBezeled:YES]; [[c cell] setEditable:YES];   /* as a combo box's own cell */
    [c setFont:[NSFont systemFontOfSize:[NSFont systemFontSizeForControlSize:NSMiniControlSize]]];
    [c setStringValue:@"12"];
    GateFlipped *f = [[GateFlipped alloc] initWithFrame:[c frame]];
    [f setWantsLayer:YES];   /* TextEdit's format bar draws through a layer */
    [f addSubview:c];
    return f;
}
static NSView *colorwell(void) {
    NSColorWell *w = [[NSColorWell alloc] initWithFrame:NSMakeRect(0, 0, 40, 22)];
    [w setColor:[NSColor blackColor]];
    return w;
}

/* A role (proof/CONTRACT.md): a view filling a semantic colour, asked for at
   draw time so the host's appearance (native) or the payload (VM) answers. */
@interface GateRoleView : NSView { SEL _color; } - (id)initWithColor:(SEL)c; @end
@implementation GateRoleView
- (id)initWithColor:(SEL)c { if ((self = [super initWithFrame:NSMakeRect(0, 0, 40, 24)])) _color = c; return self; }
- (void)drawRect:(NSRect)r { [(NSColor *)[NSColor performSelector:_color] set]; NSRectFill(r); }
@end
static NSView *role_field(void) {
    NSTextField *f = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 100, 22)];
    [f setBezeled:YES]; [f setEditable:YES]; [f setStringValue:@""];
    return f;
}
/* a document's fixed colours, black on white: native maps them with its
   adaptive colour mapping (10.14+); on the VM, the payload's text view remap */
static NSView *role_adaptive(void) {
    NSTextView *t = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 120, 40)];
    [t setDrawsBackground:YES];
    [t setBackgroundColor:[NSColor colorWithCalibratedWhite:1 alpha:1]];
    [t setString:@"MMMM"];
    [t setTextColor:[NSColor colorWithCalibratedWhite:0 alpha:1]];
    [t setFont:[NSFont systemFontOfSize:13]];
    SEL adaptive = NSSelectorFromString(@"setUsesAdaptiveColorMappingForDarkAppearance:");
    if ([t respondsToSelector:adaptive]) ((void (*)(id, SEL, BOOL))objc_msgSend)(t, adaptive, YES);
    return t;
}

/* An app's view with a fixed light colour from its own getter: the shape
   dm.appviews.fixed-getter.v1 fixes. One subclass per role, named
   GateFixed_<role, - as _>; it_catalogue gives the payload a row for each. */
@interface GateFixedLightView : NSView @end
@implementation GateFixedLightView
- (NSColor *)backgroundColor { return [NSColor colorWithCalibratedWhite:1 alpha:1]; }
- (void)drawRect:(NSRect)r { [[self backgroundColor] set]; NSRectFill(r); }
@end
const char *const gate_fixed_roles[] = { "window-background", "control-background", "text-background", "field",
                                        "separator", "adaptive", NULL };
NSString *gate_fixed_class_name(const char *role) {
    return [@"GateFixed_" stringByAppendingString:[@(role) stringByReplacingOccurrencesOfString:@"-" withString:@"_"]];
}
static NSView *fixed_light(const char *role) {
    NSString *name = gate_fixed_class_name(role);
    Class c = NSClassFromString(name);
    if (!c) { c = objc_allocateClassPair([GateFixedLightView class], [name UTF8String], 0); objc_registerClassPair(c); }
    return [[c alloc] initWithFrame:NSMakeRect(0, 0, 40, 24)];
}

/* The menu bar as HIToolbox draws it: kCUIWidgetMenuBar through CUIDraw,
   kCUIWidgetMenuTitle, then the title's text with a black fill and CTLineDraw.
   CUIDraw goes through the payload's menu-bar handler (ds_menubar_cuidraw,
   looked up in gate_payload) over a stand-in for CoreUI that paints 10.9's
   light bar; on the host, the stand-in alone. */
typedef int (*gate_cuidraw_fn)(void *, CGRect, CGContextRef, CFDictionaryRef, CFDictionaryRef *);
static int light_bar(void *r, CGRect f, CGContextRef c, CFDictionaryRef o, CFDictionaryRef *res) {
    (void)r; (void)res;
    CFStringRef w = o ? CFDictionaryGetValue(o, CFSTR("widget")) : NULL;
    if (w && CFEqual(w, CFSTR("kCUIWidgetMenuBar"))) { CGContextSetRGBFillColor(c, 0.93, 0.93, 0.93, 1); CGContextFillRect(c, f); }
    return 0;
}
@interface GateMenuBarView : NSView @end
@implementation GateMenuBarView
static void gate_draw_widget(CGContextRef c, CGRect f, NSString *widget) {
    typedef int (*handler_fn)(gate_cuidraw_fn, const void *, void *, CGRect, CGContextRef, CFDictionaryRef, CFDictionaryRef *);
    handler_fn h = gate_payload ? (handler_fn)dlsym(gate_payload, "ds_menubar_cuidraw") : NULL;
    NSDictionary *o = @{ @"widget": widget };
    if (h) h(light_bar, (const void *)gate_draw_widget, NULL, f, c, (CFDictionaryRef)o, NULL);
    else light_bar(NULL, f, c, (CFDictionaryRef)o, NULL);
}
- (void)drawRect:(NSRect)r {
    (void)r;
    CGContextRef c = [[NSGraphicsContext currentContext] graphicsPort];
    gate_draw_widget(c, NSRectToCGRect([self bounds]), @"kCUIWidgetMenuBar");
    gate_draw_widget(c, CGRectMake(10, 0, 40, 22), @"kCUIWidgetMenuTitle");
    CGColorRef black = CGColorCreateGenericGray(0, 1);
    CGContextSetFillColorWithColor(c, black);
    CGColorRelease(black);
    NSAttributedString *t = [[[NSAttributedString alloc] initWithString:@"File" attributes:
        @{ (id)kCTFontAttributeName: [NSFont menuBarFontOfSize:14], (id)kCTForegroundColorFromContextAttributeName: @YES }] autorelease];
    CTLineRef line = CTLineCreateWithAttributedString((CFAttributedStringRef)t);
    CGContextSetTextPosition(c, 18, 6);
    CTLineDraw(line, c);
    CFRelease(line);
}
@end

/* A status item as AppKit draws it: an NSStatusBarButtonCell with a template
   image (dm.statusitems.v1 gives the cell the dark background style in dark). */
@interface GateStatusCellView : NSView @end
@implementation GateStatusCellView
- (void)drawRect:(NSRect)r {
    (void)r;
    Class k = NSClassFromString(@"NSStatusBarButtonCell") ?: [NSButtonCell class];
    NSButtonCell *cell = [[[k alloc] initImageCell:nil] autorelease];
    NSImage *gear = [NSImage imageNamed:NSImageNameActionTemplate];
    [gear setTemplate:YES];
    [cell setImage:gear];
    [cell setBordered:NO];
    [cell drawWithFrame:[self bounds] inView:self];
}
@end

/* The Dock's shelf as the window server draws it: the brightness plane
   the Dock sends for its side shelf (level 219), through dm.dock.v1's
   ds_dock_mirror_properties (looked up in gate_payload), filled at the
   level it comes back with. */
@interface GateDockShelfView : NSView @end
@implementation GateDockShelfView
- (void)drawRect:(NSRect)r {
    (void)r;
    typedef CFDictionaryRef (*props_fn)(CFDictionaryRef, int);
    props_fn f = gate_payload ? (props_fn)dlsym(gate_payload, "ds_dock_mirror_properties") : NULL;
    UInt8 level = 219;
    CFDataRef plane = CFDataCreate(NULL, &level, 1);
    const void *k[] = { CFSTR("com.apple.MagicMirrorGradient") }, *v[] = { plane };
    CFDictionaryRef props = CFDictionaryCreate(NULL, k, v, 1, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CFRelease(plane);
    CFDictionaryRef sent = f ? f(props, 1) : CFRetain(props);
    CFDataRef p = sent ? CFDictionaryGetValue(sent, CFSTR("com.apple.MagicMirrorGradient")) : NULL;
    if (p && CFDataGetLength(p)) level = CFDataGetBytePtr(p)[0];
    if (sent) CFRelease(sent);
    CFRelease(props);
    [[NSColor colorWithDeviceWhite:level / 255.0 alpha:1] setFill];
    NSRectFill([self bounds]);
}
@end

int gate_catalogue(const gate_entry **out) {
    static gate_entry cat[] = {
        /* control faces (push, help, pop-up, combo button, segments): Mojave's
           are all 25% white over the window, 0.396 over 0.196 */
        { "button.push", nil,
          { AT("face", 0, 0.5, 12, 0), AT("corner", 0, 0, 1, 1), AT("below", 0.5, 1, 0, -1) },
          { { "face ~ over(surface, 0.25) +- 0.05", NULL },
            { "corner ~ surface +- 0.03", "10.9's bezel shape, not the whole frame" },
            { "below < 0.3", NULL } } },
        { "button.help", nil,
          { AT("face", 0, 0.5, 5, 0), RECT("glyph", GATE_BRIGHTEST, 0, 0, 8, 7, 1, 1, -16, -14), AT("corner", 0, 0, 1, 1) },
          { { "face ~ over(surface, 0.25) +- 0.05", NULL },
            { "glyph > face + 0.3", NULL },
            { "corner ~ surface +- 0.03", "10.9's round shape, not the whole frame" } } },
        /* legacy scroll bars sit on content (textBackgroundColor), which we draw
           as native's 0.118, so their values compare directly: Mojave's track
           0.137, its knob 0.416 (reference/mojave-10.14; on screen too, 0.42) */
        /* along each bar's centre line: the darkest point is the track, the
           brightest the knob, wherever the knob sits */
        { "scroller.legacy.vertical", nil,
          { RECT("track", GATE_DARKEST, 0.5, 0, 0, 4, 0, 1, 1, -8),
            RECT("knob", GATE_BRIGHTEST, 0.5, 0, 0, 4, 0, 1, 1, -8) },
          { { "track ~ 0.137 +- 0.04", NULL }, { "knob ~ 0.416 +- 0.06", NULL } } },
        { "scroller.legacy.horizontal", nil,
          { RECT("track", GATE_DARKEST, 0, 0.5, 4, 0, 1, 0, -8, 1),
            RECT("knob", GATE_BRIGHTEST, 0, 0.5, 4, 0, 1, 0, -8, 1) },
          { { "track ~ 0.137 +- 0.04", NULL }, { "knob ~ 0.416 +- 0.06", NULL } } },
        /* a format bar's controls (10.9 TextEdit's ruler): reference/dump/ribbon.swift */
        { "popup.small", nil,
          { AT("face", 0.5, 0.5, 0, 0), RECT("title", GATE_BRIGHTEST, 0, 0, 6, 4, 0, 0, 20, 14),
            AT("corner", 0, 0, 1, 1), RECT("arrows", GATE_BRIGHTEST, 1, 0, -18, 3, 0, 0, 14, 16) },
          { { "face ~ over(surface, 0.25) +- 0.05", NULL }, { "title > face + 0.4", NULL },
            { "corner ~ surface +- 0.03", "10.9's rounded bezel, not the whole frame" },
            { "arrows > face + 0.3", NULL } } },
        { "combo.small", nil,
          { AT("field", 0, 0.5, 30, 0), RECT("text", GATE_BRIGHTEST, 0, 0, 2, 4, 0, 0, 22, 14),
            AT("button", 1, 0.5, -6, 0), RECT("arrow", GATE_BRIGHTEST, 1, 0, -14, 4, 0, 0, 10, 14) },
          /* Mojave's field: 5% white over the window, 0.235 over 0.196 */
          { { "field ~ over(surface, 0.05) +- 0.03", NULL }, { "text > field + 0.4", NULL },
            { "button ~ over(surface, 0.25) +- 0.05", NULL }, { "arrow > button + 0.3", NULL } } },
        { "combo.19pt", nil,
          { AT("field", 0, 0.5, 30, 0), RECT("text", GATE_BRIGHTEST, 0, 0, 2, 3, 0, 0, 22, 13) },
          { { "field < 0.3", NULL }, { "text > field + 0.4", NULL } } },
        { "segment.small.selectone", nil,
          { AT("selected", 0, 0.5, 8, 0), AT("unselected", 0, 0.5, 88, 0),
            RECT("glyph", GATE_BRIGHTEST, 0, 0, 92, 4, 0, 0, 22, 14) },
          /* selected, in a window that is not key: grey, half white over the
             window, 0.600 over 0.196 */
          { { "unselected ~ over(surface, 0.25) +- 0.05", NULL },
            { "selected ~ over(surface, 0.5) +- 0.06", NULL },
            { "glyph > unselected + 0.4", NULL } } },
        { "segment.textured.selectany", nil,
          { AT("face", 0, 0.5, 88, 0), RECT("glyph", GATE_BRIGHTEST, 0, 0, 92, 2, 0, 0, 22, 13) },
          /* its glyphs, in a window that is not key: Mojave dims them (0.545
             on a 0.396 face) */
          { { "face ~ over(surface, 0.25) +- 0.05", NULL }, { "glyph > face + 0.1", NULL } } },
        /* unchecked: the box's middle, against the window around it.
           Native: a well a step lighter than the window, 0.204 over 0.118 */
        { "checkbox", nil,
          { AT("box", 0.5, 0.5, 0, 0) },
          { { "box > surface + 0.03", NULL }, { "box < surface + 0.2", NULL } } },
        { "radio", nil,
          { AT("box", 0.5, 0.5, 0, 0) },
          { { "box > surface + 0.03", NULL }, { "box < surface + 0.2", NULL } } },
        /* checked (in a window that is not key, so no accent colour): the
           face is the darkest point inside the box, the mark the brightest.
           Native: face 0.15 over the window, a near-white mark */
        { "checkbox.on", nil,
          { RECT("face", GATE_DARKEST, 0, 0, 4, 6, 0, 0, 9, 5), RECT("mark", GATE_BRIGHTEST, 0, 0, 2, 2, 0, 0, 13, 13) },
          { { "face > surface + 0.1", NULL }, { "face < surface + 0.3", NULL }, { "mark > 0.8", NULL } } },
        { "radio.on", nil,
          { RECT("face", GATE_DARKEST, 0, 0, 4, 6, 0, 0, 9, 5), RECT("mark", GATE_BRIGHTEST, 0, 0, 2, 2, 0, 0, 13, 13) },
          { { "face > surface + 0.1", NULL }, { "face < surface + 0.3", NULL }, { "mark > 0.8", NULL } } },
        /* its title, the brightest point across the letters: light, as
           a push button's (native 0.83 on the face) */
        /* the face flat top to bottom, as Mojave's (10.9's art is white
           whose alpha ramps from 0.02 to 0.79 across it): a quarter in from
           each edge, beside the title */
        { "button.textured.title", nil,
          { RECT("title", GATE_BRIGHTEST, 0.5, 0.5, -16, -4, 0, 0, 32, 8), AT("face", 0, 0.5, 6, 0),
            AT("upper", 0, 0.75, 6, 0), AT("lower", 0, 0.25, 6, 0) },
          { { "title > face + 0.4", NULL }, { "upper ~ face +- 0.04", NULL }, { "lower ~ face +- 0.04", NULL } } },
        { "popup.textured.title", nil,   /* its title, left of the arrows */
          { RECT("title", GATE_BRIGHTEST, 0, 0.5, 8, -4, 0, 0, 40, 8), AT("face", 0, 0.5, 5, 0),
            AT("upper", 0, 0.75, 5, 0), AT("lower", 0, 0.25, 5, 0) },
          { { "title > face + 0.4", NULL }, { "upper ~ face +- 0.04", NULL }, { "lower ~ face +- 0.04", NULL } } },
        { "combo.textured.live", nil,   /* the field, past its text and short of the arrow, and its text */
          { AT("field", 0, 0.5, 20, 0), RECT("text", GATE_BRIGHTEST, 0, 0.5, 4, -5, 0, 0, 12, 10) },
          { { "field < 0.35", NULL }, { "text > field + 0.4", NULL } } },
        { "colorwell", nil,
          { AT("frame", 0.5, 0, 0, 2) },
          { { "frame < 0.35", NULL } } },
        /* pinned: artwork recorded from TextEdit's format bar (at the VM's 2x
           device pixels, so probes are fractions), relit by the payload;
           their relations come from the native entries named */
        { "combo.textured", nil,
          { AT("face", 0.3, 0.5, 0, 0), RECT("arrow", GATE_BRIGHTEST, 0.72, 0.2, 0, 0, 0.22, 0.6, 0, 0) },
          { { "face < 0.35", "pinned artwork; relations from combo.small" },
            { "arrow > face + 0.3", "pinned artwork; relations from combo.small" } },
          "combo.small", "kCUIWidgetButtonComboBoxTextured-normal" },
        { "popup.textured", nil,
          { AT("face", 0.5, 0.5, 0, 0), RECT("arrows", GATE_BRIGHTEST, 0.84, 0.15, 0, 0, 0.12, 0.7, 0, 0) },
          { { "face ~ over(surface, 0.25) +- 0.05", "pinned artwork; relations from popup.small" },
            { "arrows > face + 0.3", "pinned artwork; relations from popup.small" } },
          "popup.small", "kCUIWidgetButtonPopUpTextured-normal" },
        { "segment.scurve", nil,
          { AT("face", 0.5, 0.5, 0, 0) },
          { { "face ~ over(surface, 0.25) +- 0.05", "pinned artwork; relations from segment.small.selectone" } },
          "segment.small.selectone", "kCUIWidgetButtonSegmentedSCurve-normal" },
        /* an empty search field (Mail's, Calendar's, Contacts' toolbars):
           its well past the magnifier, and its frame's lower edge */
        { "searchfield", nil,
          { AT("well", 0.6, 0.5, 0, 0), AT("edge", 0.6, 1, 0, -1) },
          { { "well ~ over(surface, 0.05) +- 0.03", NULL } } },   /* as combo.small's field */
        /* windows, not key: probes from the frame's top left, in points. Native's
           bar is the window's own grey, and a title in a window that is not key
           is dim (tertiary-label-like): visible, well short of a key title */
        { "window.titled", nil,
          { AT("bar", 0.85, 0, 0, 11), RECT("title", GATE_BRIGHTEST, 0.5, 0, -40, 4, 0, 0, 80, 14),
            AT("body", 0.5, 1, 0, -10) },
          { { "bar ~ body +- 0.03", NULL }, { "title > bar + 0.08", NULL }, { "title < bar + 0.3", NULL } } },
        { "window.textured", nil,
          { AT("bar", 0.85, 0, 0, 11), RECT("title", GATE_BRIGHTEST, 0.5, 0, -40, 4, 0, 0, 80, 14),
            AT("body", 0.5, 1, 0, -10) },
          { { "bar < 0.3", NULL }, { "title > bar + 0.08", NULL }, { "title < bar + 0.3", NULL } } },
        /* roles (proof/CONTRACT.md), the semantic colours app fixes map to */
        /* native: 0.118 each for the three backgrounds, 0.086 a field, 1.0 text,
           0.102 a grid line; adaptive mapping turns white 0.20 and black text white */
        { "role.window-background", nil, { AT("fill", 0.5, 0.5, 0, 0) }, { { "fill < 0.2", NULL }, { "fill > 0.05", NULL } } },
        { "role.control-background", nil, { AT("fill", 0.5, 0.5, 0, 0) }, { { "fill < 0.2", NULL } } },
        { "role.text-background", nil, { AT("fill", 0.5, 0.5, 0, 0) }, { { "fill < 0.2", NULL } } },
        { "role.field", nil, { AT("fill", 0.6, 0.5, 0, 0) }, { { "fill < 0.2", NULL } } },
        { "role.text", nil, { AT("fill", 0.5, 0.5, 0, 0) }, { { "fill > 0.8", NULL } } },
        { "role.separator", nil, { AT("fill", 0.5, 0.5, 0, 0) }, { { "fill < 0.3", NULL } } },
        { "role.adaptive", nil,
          { AT("bg", 0.9, 0.5, 0, 0), RECT("text", GATE_BRIGHTEST, 0, 0, 4, 2, 0, 0, 44, 14) },
          { { "bg < 0.3", NULL }, { "text > bg + 0.5", NULL } } },
        /* app fixes drawing a role (VM only: native leaves an app's fixed white white) */
        { "fix.window-background", nil, { AT("fill", 0.5, 0.5, 0, 0) }, { { "fill < 0.2", F("window-background") }, { "fill > 0.05", F("window-background") } }, "role.window-background" },
        { "fix.control-background", nil, { AT("fill", 0.5, 0.5, 0, 0) }, { { "fill < 0.2", F("control-background") } }, "role.control-background" },
        { "fix.text-background", nil, { AT("fill", 0.5, 0.5, 0, 0) }, { { "fill < 0.2", F("text-background") } }, "role.text-background" },
        { "fix.field", nil, { AT("fill", 0.5, 0.5, 0, 0) }, { { "fill < 0.2", F("field") } }, "role.field" },
        { "fix.separator", nil, { AT("fill", 0.5, 0.5, 0, 0) }, { { "fill < 0.3", F("separator") } }, "role.separator" },
        { "fix.adaptive", nil, { AT("fill", 0.5, 0.5, 0, 0) }, { { "fill < 0.3", F("adaptive") } }, "role.adaptive" },
        { "button.absent", nil, { AT("x", 0, 0, 0, 0) }, { { "x > 0", NULL } } },   /* proves a missing class is a SKIP */
        /* the menu bar (VM only, ours only: native's bar is Window Server's; dm.menubar.v2) */
        { "menubar.titles", nil,
          { AT("bar", 1, 0.5, -20, 0), RECT("title", GATE_BRIGHTEST, 0, 0, 16, 4, 0, 0, 30, 14) },
          { { "bar < 0.2", "the dark bar: provisional values, not yet measured on the host's bar (plan Task 3 Step 1)" },
            { "title > bar + 0.5", "the dark bar's light titles" } } },
        /* a status item (VM only, ours only: native's is drawn on its own dark bar; dm.statusitems.v1) */
        { "statusitems.cell", nil,
          { RECT("glyph", GATE_BRIGHTEST, 0, 0, 3, 3, 1, 1, -6, -6) },
          { { "glyph > 0.8", "a status item's template glyph is white in dark (dm.statusitems.v1)" } } },
        /* the Dock's shelf (VM only, ours only: native's is not drawn by an app; dm.dock.v1) */
        { "dock.shelf", nil,
          { AT("shelf", 0.5, 0.5, 0, 0) },
          { { "shelf < 0.35", "the Dock's shelf is dark in dark (dm.dock.v1; provisional values)" } } },
        /* a slider (System Preferences' volumes), its knob near the left: the
           track's centre line past the knob, and the knob. Mojave's Sound pane
           (reference/mojave-10.14/apps/sysprefs/sound): a groove 14% white over
           the window (0.33 over 0.22), a light knob (0.80) */
        { "slider", nil,
          { AT("track", 0.75, 0.5, 0, 0), RECT("knob", GATE_BRIGHTEST, 0.25, 0, -6, 2, 0, 1, 12, -4) },
          { { "track ~ over(surface, 0.14) +- 0.05", NULL }, { "knob > track + 0.3", NULL } } },
        /* textured segments with one selected (Finder's view switcher): the
           selected segment's face, and an unselected one's */
        { "segment.textured.selectone", nil,
          { AT("selected", 0, 0.5, 6, 0), AT("unselected", 0, 0.5, 88, 0) },
          { { "selected > unselected + 0.1", NULL } } },
    };
    static int ready;
    if (!ready) {
        cat[0].build = [^NSView *{ return button(NSRoundedBezelStyle, 100, 32); } copy];
        cat[1].build = [^NSView *{ return button(NSHelpButtonBezelStyle, 25, 25); } copy];
        cat[2].build = [^NSView *{ return [[GateScrollerView alloc] initWithFrame:NSMakeRect(0, 0, 15, 200)]; } copy];
        cat[3].build = [^NSView *{ return [[GateScrollerView alloc] initWithFrame:NSMakeRect(0, 0, 200, 15)]; } copy];
        cat[4].build = [^NSView *{ return popup(); } copy];
        cat[5].build = [^NSView *{ return combo(22, YES); } copy];
        cat[6].build = [^NSView *{ return combo(19, NO); } copy];
        cat[7].build = [^NSView *{ return segments(22, NSSegmentStyleAutomatic, NSSegmentSwitchTrackingSelectOne, 0); } copy];
        cat[8].build = [^NSView *{ return segments(17, NSSegmentStyleTexturedRounded, NSSegmentSwitchTrackingSelectAny, -1); } copy];
        cat[9].build = [^NSView *{ return toggle(NSSwitchButton, NSOffState); } copy];
        cat[10].build = [^NSView *{ return toggle(NSRadioButton, NSOffState); } copy];
        cat[11].build = [^NSView *{ return toggle(NSSwitchButton, NSOnState); } copy];
        cat[12].build = [^NSView *{ return toggle(NSRadioButton, NSOnState); } copy];
        cat[13].build = [^NSView *{ return textured_titled(); } copy];
        cat[14].build = [^NSView *{ return textured_popup_titled(); } copy];
        cat[15].build = [^NSView *{ return textured_combo_live(); } copy];
        cat[16].build = [^NSView *{ return colorwell(); } copy];
        cat[17].build = [^NSView *{ return gate_pinned_view(cat[17].fixture, "kCUIWidgetButtonComboBoxTextured", -1); } copy];
        cat[18].build = [^NSView *{ return gate_pinned_view(cat[18].fixture, "kCUIWidgetButtonPopUpTextured", -1); } copy];
        cat[19].build = [^NSView *{ return gate_pinned_view(cat[19].fixture, "kCUIWidgetButtonSegmentedSCurve", 0); } copy];
        cat[20].build = [^NSView *{ return searchfield(); } copy];
        cat[21].build = [^NSView *{ return titled(0); } copy];
        cat[22].build = [^NSView *{ return titled(NSTexturedBackgroundWindowMask); } copy];
        cat[23].build = [^NSView *{ return [[GateRoleView alloc] initWithColor:@selector(windowBackgroundColor)]; } copy];
        cat[24].build = [^NSView *{ return [[GateRoleView alloc] initWithColor:@selector(controlBackgroundColor)]; } copy];
        cat[25].build = [^NSView *{ return [[GateRoleView alloc] initWithColor:@selector(textBackgroundColor)]; } copy];
        cat[26].build = [^NSView *{ return role_field(); } copy];
        cat[27].build = [^NSView *{ return [[GateRoleView alloc] initWithColor:@selector(textColor)]; } copy];
        cat[28].build = [^NSView *{ return [[GateRoleView alloc] initWithColor:@selector(gridColor)]; } copy];
        cat[29].build = [^NSView *{ return role_adaptive(); } copy];
        cat[30].build = [^NSView *{ return fixed_light("window-background"); } copy];
        cat[31].build = [^NSView *{ return fixed_light("control-background"); } copy];
        cat[32].build = [^NSView *{ return fixed_light("text-background"); } copy];
        cat[33].build = [^NSView *{ return fixed_light("field"); } copy];
        cat[34].build = [^NSView *{ return fixed_light("separator"); } copy];
        cat[35].build = [^NSView *{ return fixed_light("adaptive"); } copy];
        cat[36].build = [^NSView *{ return [[NSClassFromString(@"DMGateNoSuchView") alloc] init]; } copy];
        cat[37].build = [^NSView *{ return [[GateMenuBarView alloc] initWithFrame:NSMakeRect(0, 0, 120, 22)]; } copy];
        cat[38].build = [^NSView *{ return [[GateStatusCellView alloc] initWithFrame:NSMakeRect(0, 0, 24, 22)]; } copy];
        cat[39].build = [^NSView *{ return [[GateDockShelfView alloc] initWithFrame:NSMakeRect(0, 0, 300, 43)]; } copy];
        cat[40].build = [^NSView *{ return slider(); } copy];
        cat[41].build = [^NSView *{ return segments(17, NSSegmentStyleTexturedRounded, NSSegmentSwitchTrackingSelectOne, 0); } copy];
        ready = 1;
    }
    *out = cat;
    return (int)(sizeof cat / sizeof cat[0]);
}

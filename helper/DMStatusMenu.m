/* platform: macOS-only -- Dark Mode.app */
#import "DMStatusMenu.h"
#include <notify.h>
#include "ds_toggle.h"

#define DM_GENERAL_PANE @"/System/Library/PreferencePanes/Appearance.prefPane"   /* com.apple.preference.general */

/* The icon: a circle, its left half filled, 16 pt, a template (only its alpha counts). */
static NSImage *dm_icon(void)
{
    NSImage *img = [NSImage imageWithSize:NSMakeSize(16, 16) flipped:NO drawingHandler:^BOOL(NSRect r) {
        (void)r;
        NSRect disc = NSMakeRect(2, 2, 12, 12);
        NSBezierPath *ring = [NSBezierPath bezierPathWithOvalInRect:NSInsetRect(disc, 0.75, 0.75)];
        ring.lineWidth = 1.5;
        [[NSColor blackColor] set];
        [ring stroke];
        [NSGraphicsContext saveGraphicsState];
        NSRectClip(NSMakeRect(disc.origin.x, disc.origin.y, disc.size.width / 2, disc.size.height));
        [[NSBezierPath bezierPathWithOvalInRect:disc] fill];
        [NSGraphicsContext restoreGraphicsState];
        return YES;
    }];
    [img setTemplate:YES];
    return img;
}

@implementation DMStatusMenu {
    NSMenu *_menu;
    NSMenuItem *_light, *_dark, *_auto;
    NSStatusItem *_item;
    BOOL _menuOpen;          /* the item's menu is open: the item is not removed under it */
    int _notifyToken;
}

- (instancetype)init
{
    if (!(self = [super init])) return nil;
    _menu = [[NSMenu alloc] initWithTitle:@"Dark Mode"];
    _menu.autoenablesItems = NO;
    _menu.delegate = self;
    _light = [self add:@"Light" action:@selector(chooseLight:)];
    _dark = [self add:@"Dark" action:@selector(chooseDark:)];
    _auto = [self add:@"Auto" action:@selector(chooseAuto:)];
    [_menu addItem:[NSMenuItem separatorItem]];
    [self add:@"Open General Preferences…" action:@selector(openGeneral:)];

    __weak DMStatusMenu *weakSelf = self;
    notify_register_dispatch(DM_NOTIFY_KEY, &_notifyToken, dispatch_get_main_queue(), ^(int token) {
        (void)token;
        [weakSelf refresh];
    });
    [self refresh];
    return self;
}

- (void)dealloc
{
    notify_cancel(_notifyToken);
    if (_item) [[NSStatusBar systemStatusBar] removeStatusItem:_item];
}

- (NSMenuItem *)add:(NSString *)title action:(SEL)action
{
    NSMenuItem *i = [_menu addItemWithTitle:title action:action keyEquivalent:@""];
    i.target = self;
    return i;
}

- (NSMenu *)menu { return _menu; }
- (NSStatusItem *)statusItem { return _item; }

/* Read fresh, never cached: the settings change under us (the CLI, the pane, Auto's own switches). */
- (void)refreshChecks
{
    BOOL autoOn = dm_auto_is_on() != 0, dark = dm_mode_is_dark() != 0;
    _light.state = !autoOn && !dark ? NSOnState : NSOffState;
    _dark.state = !autoOn && dark ? NSOnState : NSOffState;
    _auto.state = autoOn ? NSOnState : NSOffState;
}

- (void)refresh
{
    [self refreshChecks];
    BOOL shown = dm_menu_shown() != 0;
    if (shown && !_item) {
        _item = [[NSStatusBar systemStatusBar] statusItemWithLength:NSSquareStatusItemLength];
        _item.image = dm_icon();
        _item.highlightMode = YES;
        _item.toolTip = @"Dark Mode";
        _item.menu = _menu;
    } else if (!shown && _item && _menuOpen) {
        /* held while the menu is open; should its close never come, the hide still lands */
        [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(menuSurelyClosed) object:nil];
        [self performSelector:@selector(menuSurelyClosed) withObject:nil afterDelay:1.0 inModes:@[ NSDefaultRunLoopMode ]];
    } else if (!shown && _item) {
        [[NSStatusBar systemStatusBar] removeStatusItem:_item];
        _item = nil;
    }
}

/* Runs only in the default run-loop mode, never during menu tracking (NSEventTrackingRunLoopMode):
   if it runs, no menu is open, whatever menuDidClose: said or failed to say. */
- (void)menuSurelyClosed
{
    _menuOpen = NO;
    [self refresh];
}

/* NSMenuDelegate: the checks as they are when the menu opens. While it is open the item stays (the
   checkbox turned off meanwhile takes effect once it closes). */
- (void)menuWillOpen:(NSMenu *)menu
{
    (void)menu;
    _menuOpen = YES;
}
- (void)menuNeedsUpdate:(NSMenu *)menu   /* the checks only: the item is not touched as its menu opens */
{
    (void)menu;
    [self refreshChecks];
}
- (void)menuDidClose:(NSMenu *)menu
{
    (void)menu;
    _menuOpen = NO;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(menuSurelyClosed) object:nil];
    __weak DMStatusMenu *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf refresh]; });   /* after AppKit is done with it */
}

/* The setting only: the checks move when its notification comes back (refresh), as for any change. */
- (void)chooseLight:(id)sender { (void)sender; dm_set_mode(0); }
- (void)chooseDark:(id)sender { (void)sender; dm_set_mode(1); }
- (void)chooseAuto:(id)sender { (void)sender; dm_set_auto(1); }

- (void)openGeneral:(id)sender
{
    (void)sender;
    if (![[NSWorkspace sharedWorkspace] openFile:DM_GENERAL_PANE])
        NSLog(@"Dark Mode: cannot open %@", DM_GENERAL_PANE);
}

@end

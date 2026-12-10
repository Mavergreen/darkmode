#ifndef DS_MENUBAR_H
#define DS_MENUBAR_H
/* dm.menubar.v2, a system fix (proof/CONTRACT.md): in dark, the menu bar is
   dark and translucent with light titles, whatever app is in front.
   - The translucent bar is Window Server's shader. The frontmost app's
     HIToolbox sends its parameters with CGSSetMenuBars(cid, bars, global):
     global[kCGMenuBarFilterKey] is true (Window Server's own values), false
     (the user turned translucency off), or a dictionary of number arrays. In
     dark we send ours.
   - With translucency off the bar is the app's own kCUIWidgetMenuBar drawing:
     in dark it is filled dark (it shows only then).
   - With no Quartz Extreme (a VM's 10.9) Window Server draws no translucent
     bar and ignores the shader: at install the process asks for translucency
     off in its own argument domain, so the bar is its own drawing, dark.
   - The titles are HIToolbox's: a black fill, then CTLineDraw, into the
     context that drew a menu-bar widget. In dark those fills are lightened.
   Pure C over CoreFoundation and CoreGraphics, GC-neutral. */
#include <CoreFoundation/CoreFoundation.h>
#include <ApplicationServices/ApplicationServices.h>

/* the dark filter (Window Server's menu-bar shader: whiteP, color, blackP) */
extern const double ds_menubar_white[2], ds_menubar_bar[4], ds_menubar_black[2];

/* `global` with the dark filter, when dark and global carries a filter that
   is not false; a new dictionary the caller releases. NULL: send the original. */
CFDictionaryRef ds_menubar_global(CFDictionaryRef global, int dark);

/* 1, and the light replacement in out (RGBA), for a title's text fill: a grey
   darker than 0.5 (a monochrome gray+alpha, or an RGB+alpha with r, g, b
   alike). 0 otherwise: white (a highlighted title), the selection colour, any
   other colour space, anything not grey. */
int ds_menubar_title_fill(CGColorSpaceModel model, const CGFloat *components, size_t n, CGFloat out[4]);

typedef int (*ds_menubar_cuidraw_fn)(void *renderer, CGRect frame, CGContextRef ctx,
                                     CFDictionaryRef options, CFDictionaryRef *result);
/* For a CUIDraw call from `caller` (an address in the drawing image): draws
   with `real`, and for a menu-bar widget, notes the context (its titles are
   lightened, when the same image sets their fill) and, in dark, fills
   kCUIWidgetMenuBar dark over the real drawing; any other widget forgets the
   context. Nothing is noted while the fix is off. Returns real's status. */
int ds_menubar_cuidraw(ds_menubar_cuidraw_fn real, const void *caller, void *renderer, CGRect frame,
                       CGContextRef ctx, CFDictionaryRef options, CFDictionaryRef *result);

/* Installs the hooks, unless fixes.plist switches dm.menubar.v2 off. With
   own_cuidraw (an unproven app: no app fixes) it rebinds CUIDraw itself;
   otherwise the app fixes' CUIDraw replacement calls ds_menubar_cuidraw. */
void ds_menubar_install(int own_cuidraw);
/* 1 once installed here: not switched off, and the bar's hooks in place.
   Status items are light only on a bar this fix darkens. */
int ds_menubar_active(void);
/* Dark or light; on a change, HIToolbox sends the bar again and redraws it. */
void ds_menubar_apply(int dark);
#endif

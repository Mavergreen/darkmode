#ifndef DS_STATUSITEMS_H
#define DS_STATUSITEMS_H
/* dm.statusitems.v1, a system fix (proof/CONTRACT.md): in dark, status items
   draw light on the dark menu bar.
   - Every app: an NSStatusBarButtonCell (an ordinary NSStatusItem's) has the
     dark background style, so AppKit draws its template image and title white.
   - Status processes (SystemUIServer, Notification Center), inside a
     status-bar window's drawing only: black and grey fills are light
     (ds_statusitems_fill, asked by ds_menubar.c's fill hook), so are black
     and grey strokes (Time Machine's hands), and glyph images are drawn as
     white masks. Their menus and other windows are untouched.
   - On a switch, the process's status-bar windows redraw.
   Pure C (Objective-C through the runtime's C API), GC-neutral. */
#include <CoreFoundation/CoreFoundation.h>
#include <ApplicationServices/ApplicationServices.h>

/* 1 for a glyph: at most 64x64 px, every pixel with alpha over 0.25 a grey
   (max-min of r, g, b at most 0.08), and at least one of them darker than
   0.6. 10.9's menu extras carry a white engraving: allowed. 0 for anything
   with colour, white only, empty, too big, or NULL. */
int ds_statusitems_is_glyph(CGImageRef img);
/* A glyph's mask (DeviceGray, the image's size): coverage alpha x (1 - grey),
   so its dark strokes paint and its white engraving does not. NULL when
   `img` is not a glyph. The caller releases it. */
CGImageRef ds_statusitems_glyph_mask(CGImageRef img);

/* In dark, in a status process, inside a status-bar window's drawing: sets
   the light fill for a black or grey `col` on `c` and returns 1. Otherwise 0:
   the caller sets `col` itself. */
int ds_statusitems_fill(CGContextRef c, CGColorRef col);

/* 1 unless fixes.plist switches dm.statusitems.v1 off. */
int ds_statusitems_enabled(void);
/* Installs the hooks (unless switched off, or dm.menubar.v1 is not in place
   here: the bar would stay light): the cell's style everywhere, the image
   and stroke hooks in status processes. After ds_menubar_install. */
void ds_statusitems_install(void);
/* Dark or light; on a change, the process's status-bar windows redraw. */
void ds_statusitems_apply(int dark);
#endif

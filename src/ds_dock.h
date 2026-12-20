#ifndef DS_DOCK_H
#define DS_DOCK_H
/* dm.dock.v1, a system fix (proof/CONTRACT.md): in dark, the Dock's shelf is
   dark, at the bottom and on the left or right alike. The window server
   draws the shelf (the Dock's "Magic Mirror") from four 8-bit planes the
   Dock sends it with CGSSetMagicMirrorProperties: Gradient (the shelf's
   brightness), Alpha, Mask and Shadow (spec, "Found while building part
   2"). In the Dock only: in dark, the Gradient plane is sent mapped dark and
   the rest as the Dock made them, so the shelf keeps its shape, glass and
   reflection. On a switch the Dock resends them in place
   (-[DOCKFloorLayer forceMirrorUpdate]): it is not relaunched.
   Pure C, GC-neutral. */
#include <CoreFoundation/CoreFoundation.h>

/* A brightness plane's level v (0-255) in dark: a dark grey, keeping the
   plane's shading (monotonic). Provisional until measured against native
   on Mojave (QUEUE). */
unsigned char ds_dock_dark_level(unsigned char v);

/* The Magic Mirror properties to send for the Dock's own props: in dark, a
   copy whose "com.apple.MagicMirrorGradient" data has every level mapped by
   ds_dock_dark_level; otherwise (light, no such plane, not data, not a
   dictionary) props itself. Returns +1 (NULL for NULL). */
CFDictionaryRef ds_dock_mirror_properties(CFDictionaryRef props, int dark);

/* 1 unless fixes.plist switches dm.dock.v1 off. */
int ds_dock_enabled(void);
/* In the Dock only (bundle id com.apple.dock): the hook. dark: the mode
   now, so the first shelf the Dock sends is already right. */
void ds_dock_install(int dark);
/* Dark or light (always light when switched off). In the Dock, on a change,
   the Dock resends its shelf. On the main thread. */
void ds_dock_apply(int dark);
#endif

#ifndef DS_SYSCOLOR_H
#define DS_SYSCOLOR_H
#include "ds_palette.h"

/* AppKit's System dynamic colours (NSDynamicSystemColor: textColor,
   textBackgroundColor, ...) resolve to dark values while dark mode is active
   AND a screen drawing context is current -- the way native Dark Mode resolves
   them per appearance. Saving, archiving and printing (no screen context) keep
   the native light values. Pure C + objc runtime (GC-neutral). */

void ds_syscolor_install(void);          /* idempotent */

/* 1 and the dark value if `name` (a System colour name such as
   "textBackgroundColor") is one we theme; 0 otherwise. Pure. */
int ds_syscolor_lookup(const char *name, ds_rgba *out);

/* 1 when active, a view is drawing (+[NSView focusView]) and the current
   graphics context draws to the screen; or when active and an NSTextLayer
   (a layer-backed text field) is drawing on this thread. */
int ds_syscolor_resolving(void);
/* Active and drawing into a layer-backed text field's NSTextLayer (only). */
int ds_syscolor_in_textlayer(void);

#endif

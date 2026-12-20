#ifndef DS_COLOR_H
#define DS_COLOR_H
#include "ds_palette.h"
#include <objc/objc.h>   /* id */

/* An immortal NSColor for a palette value — the same contract as AppKit's
   catalog colours (+textColor, +controlColor, ...), which are never freed and
   ignore retain/release. AppKit code (e.g. nib decoding for the inspector bar)
   over-releases system colours, so anything we return from a swapped system
   colour method must survive that. One object per distinct value, cached;
   retain/release/autorelease are no-ops and it is CFRetain'ed so it is also a
   root under garbage collection. Pure C via the objc runtime (GC-neutral).
   For palette-sized sets of values only; thread-safe. */
id ds_color(ds_rgba c);

/* 1 when `obj` is a colour handed out by ds_color (identity, survives being
   stored in views/attributes). Lets drawing code put native colours back when
   dark mode is off. */
int ds_color_is_ours(id obj);

#endif

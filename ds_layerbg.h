#ifndef DS_LAYERBG_H
#define DS_LAYERBG_H
/* Apps whose views set fixed light colours straight into their layers'
   backgrounds (Calendar's CalUI views: each month cell, week row and grid
   line). -[CALayer setBackgroundColor:] is hooked for layers whose view's
   class, or a superclass, has a listed prefix: the app's colour is kept on
   the layer, and while active a light one is set dark (ds_adaptive_remap),
   a dark one as it was. ds_layerbg_apply() re-sets every such layer in the
   app's windows from its kept colour (or, for one painted before the hook,
   its current one), so a switch takes effect at once and light comes back
   exact. Inert in a process without a listed class. Idempotent.
   Pure C via the objc runtime (GC-neutral). */
void ds_layerbg_install(void);
void ds_layerbg_apply(void);
/* Whether view, or a view it sits in, is one of those listed views: a
   surface whose light background is darkened while active. */
#include <objc/objc.h>
int ds_layerbg_inside(id view);
#endif

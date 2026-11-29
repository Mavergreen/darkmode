#ifndef DS_SCROLLER_H
#define DS_SCROLLER_H
/* Legacy (always-visible) scroll bars: while active, -[NSScroller
   drawKnobSlotInRect:highlight:] and -drawKnob draw native Dark Mode's dark
   track and light knob instead of 10.9's light artwork. Overlay scrollers
   are left alone. Pure C via the objc runtime (GC-neutral). Idempotent. */
void ds_scroller_install(void);
#endif

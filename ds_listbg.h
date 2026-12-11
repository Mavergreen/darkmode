#ifndef DS_LISTBG_H
#define DS_LISTBG_H
/* Dark list/scroll/box backgrounds. ds_listbg_install() swizzles the
   reference-free -backgroundColor getter on NSTableView/NSScrollView/NSClipView
   (and NSBrowser, a light one only) so lists query our dark color (when active) or the original (when inactive) —
   this reaches lists even in a windowless out-of-process host. Nothing is set
   on the views themselves: setting a colour on a switch lost each view's own
   (a field editor's clip view, it_switch); the switch's redraw is
   ds_refresh_all's. Pure C via the objc runtime (GC-neutral). */
void ds_listbg_install(void);
#endif

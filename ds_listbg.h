#ifndef DS_LISTBG_H
#define DS_LISTBG_H
/* Dark list/scroll/box backgrounds. ds_listbg_install() swizzles the
   reference-free -backgroundColor getter on NSTableView/NSScrollView/NSClipView
   so lists query our dark color (when active) or the original (when inactive) —
   this reaches lists even in a windowless out-of-process host. ds_listbg_apply()
   walks every window's content view to set backgrounds and force a repaint in
   the current mode. Pure C via the objc runtime (GC-neutral). */
void ds_listbg_install(void);
void ds_listbg_apply(void);
#endif

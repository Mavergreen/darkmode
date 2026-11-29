#ifndef DS_TITLEBAR_H
#define DS_TITLEBAR_H
/* Dark window title bars. ds_titlebar_install() swizzles the private
   -[NSThemeFrame _drawTitleStringIn:withColor:] to force a light title color
   when active, drawn plain where a textured window's title cell is "raised"
   (reference-free, GC-neutral; call-through with the original color when
   inactive). ds_titlebar_apply() forces every window's frame view to repaint
   so the change shows immediately. Pure C via the objc runtime. */
void ds_titlebar_install(void);
void ds_titlebar_apply(void);
#endif

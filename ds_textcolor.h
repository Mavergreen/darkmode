#ifndef DS_TEXTCOLOR_H
#define DS_TEXTCOLOR_H
/* Runtime-swizzle NSColor semantic class methods to dark-mode values, app-wide.
   Pure C via the objc runtime (GC-neutral). Safe to call once from a constructor;
   a no-op if NSColor is unavailable. */
void ds_textcolor_install(void);

/* Re-apply the current-mode window background (dark when active, native when
   inactive) to every existing window and force a redraw. Must run on the main
   thread (enumerates AppKit windows). */
void ds_window_backgrounds_apply(void);
#endif

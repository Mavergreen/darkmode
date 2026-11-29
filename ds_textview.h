#ifndef DS_TEXTVIEW_H
#define DS_TEXTVIEW_H
/* Dark text views by draw-time colour substitution (pure C via the objc
   runtime; GC-neutral). Swizzles NSTextView/NSLayoutManager drawing methods and
   the +textBackgroundColor / +selectedTextBackgroundColor class methods. While
   ds_is_active() and drawing to the screen, component colours are passed
   through ds_adaptive_remap; catalog (named) colours pass through unchanged.
   Never writes text storage or view state. Idempotent; call once from the
   payload constructor. */
void ds_textview_install(void);
#endif

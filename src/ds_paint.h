#ifndef DS_PAINT_H
#define DS_PAINT_H
#include <CoreFoundation/CoreFoundation.h>
#include <ApplicationServices/ApplicationServices.h>

typedef enum {
    DS_TREAT_PASS = 0,   /* leave the real CUIDraw result untouched */
    DS_TREAT_SURFACE,    /* opaque dark fill (window/tabpane/toolbar/bottom bar) */
    DS_TREAT_CONTROL,    /* dark rounded fill + hairline border (buttons/tabs/popup) */
    DS_TREAT_FIELD,      /* a well a step over the window + border (round/search fields, well) */
    DS_TREAT_RELIGHT,    /* CoreUI's own artwork, lightness mapped dark (push/help buttons) */
    DS_TREAT_CORNER,     /* flat, a step over the content (the corner between legacy scrollers) */
    DS_TREAT_HEADER,     /* dark fill + border (a list's header row) */
    DS_TREAT_TEXTFIELD,  /* the window's grey + border (a square text field's bezel) */
    DS_TREAT_SELECTION   /* a source list's selection: Mojave's selection blue or control grey */
} ds_treatment_t;

/* Pure: CoreUI widget name -> treatment. NULL/unknown -> DS_TREAT_PASS. */
ds_treatment_t ds_treatment_for_widget(const char *widget);

/* Paint dark artwork for options["widget"] over `frame` in `ctx`, run AFTER the
   real CUIDraw. No-op when the widget is missing or maps to DS_TREAT_PASS. */
void ds_paint_widget(CFDictionaryRef options, CGContextRef ctx, CGRect frame);

/* For a DS_TREAT_RELIGHT widget while active: draw it with `real` (CUIDraw)
   offscreen, map each grey pixel's lightness into the dark range (white face
   -> native's 7%-white face, a dark glyph -> light; coloured pixels kept;
   10.9's dark translucent shadow dropped) and draw that into `ctx`. Returns 1
   if it drew, with `real`'s status in *status; 0 means the caller draws as usual. */
typedef int (*ds_cuidraw_fn)(void *renderer, CGRect frame, CGContextRef ctx,
                             CFDictionaryRef options, CFDictionaryRef *result);
int ds_paint_relight(ds_cuidraw_fn real, void *renderer, CGRect frame, CGContextRef ctx,
                     CFDictionaryRef options, CFDictionaryRef *result, int *status);

/* The whole CUIDraw replacement: `real` (CoreUI's CUIDraw), then our paint.
   CUIDraw returns a 32-bit status that callers use (HIToolbox stops drawing
   the menu bar's titles when it is lost): this returns exactly what `real`
   returned, whatever we paint. */
int ds_paint_cuidraw(ds_cuidraw_fn real, void *renderer, CGRect frame, CGContextRef ctx,
                     CFDictionaryRef options, CFDictionaryRef *result);

/* Global dark/light gate. When 0, ds_paint_widget is a no-op (native). */
void ds_set_active(int active);
int  ds_is_active(void);

/* Whether a switch may draw this NSWindow now: on screen and with a
   graphics context. One off screen, or Finder's desktop window (visible,
   with no context for its frame), logs CoreGraphics' "invalid context
   0x0" when drawn; marked for display, it draws when it can. */
int  ds_window_drawable(void *window);

#endif

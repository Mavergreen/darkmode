#ifndef DS_PALETTE_H
#define DS_PALETTE_H
#include <ApplicationServices/ApplicationServices.h>

typedef struct { CGFloat r, g, b, a; } ds_rgba;

/* Flat modern-dark palette — the tunable knobs. static inline: single shared
   definition, no unused-variable warnings when a TU uses only some. */
static inline ds_rgba ds_col_window(void)  { ds_rgba c = {0.16f, 0.16f, 0.17f, 1.0f}; return c; }
static inline ds_rgba ds_col_control(void) { ds_rgba c = {0.24f, 0.24f, 0.25f, 1.0f}; return c; }
static inline ds_rgba ds_col_field(void)   { ds_rgba c = {0.12f, 0.12f, 0.13f, 1.0f}; return c; }
/* a search or combo box field's well (CoreUI's textfieldround, well, a combo
   box's field): Mojave's is 5% white over the window (0.235 over 0.196),
   lighter than the window. A square text field's bezel is the window's own
   grey (0.196 on Mojave): ds_col_window. */
static inline ds_rgba ds_col_well(void)   { ds_rgba w = ds_col_window(), c = {w.r + 0.05f * (1 - w.r), w.g + 0.05f * (1 - w.g), w.b + 0.05f * (1 - w.b), 1.0f}; return c; }
static inline ds_rgba ds_col_border(void)  { ds_rgba c = {0.35f, 0.35f, 0.36f, 1.0f}; return c; }
static inline ds_rgba ds_col_grid(void)   { ds_rgba c = {0.102f, 0.102f, 0.102f, 1.0f}; return c; }  /* native gridColor (role.separator) */
static inline ds_rgba ds_col_text(void)    { ds_rgba c = {0.90f, 0.90f, 0.92f, 1.0f}; return c; }
static inline ds_rgba ds_col_text_bg(void)  { ds_rgba c = {0.118f, 0.118f, 0.118f, 1.0f}; return c; }  /* reference textBackgroundColor */
/* the corner between legacy scrollers (host DarkAqua, sampled in device RGB):
   a flat square 7.3% white over the content, 0.183 over 0.118 */
static inline ds_rgba ds_col_scroll_corner(void) { ds_rgba c = {0.183f, 0.183f, 0.183f, 1.0f}; return c; }
static inline ds_rgba ds_col_selection(void) { ds_rgba c = {0.247f, 0.388f, 0.545f, 1.0f}; return c; }  /* reference selectedTextBackgroundColor */

#endif

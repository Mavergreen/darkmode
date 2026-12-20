#ifndef DS_REMAP_H
#define DS_REMAP_H
#include "ds_palette.h"

/* Dark-mode display remap for colours inside text views, in the spirit of
   native "adaptive color mapping": lightness is inverted into the dark range
   (white -> ds_col_text_bg, black -> ds_col_text), hue and saturation kept,
   alpha kept. Pure; display-only — never apply to stored document colours. */
ds_rgba ds_adaptive_remap(ds_rgba in);

#endif

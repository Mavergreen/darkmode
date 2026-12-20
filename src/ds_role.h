#ifndef DS_ROLE_H
#define DS_ROLE_H
/* Roles (proof/CONTRACT.md): the semantic colour an app's fixed colour is
   mapped to while dark, named per parameter in its record. Each is proved on
   native Dark Mode by the catalogue's role.<name> entry. Pure. */
#include "ds_palette.h"

/* Writes role's colour for `in` to *out and returns 1; 0 (and *out untouched)
   for an unknown role. "adaptive" is ds_adaptive_remap(in); the others are
   their palette colour with in's alpha. */
int ds_role_color(const char *role, ds_rgba in, ds_rgba *out);
#endif

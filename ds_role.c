#include "ds_role.h"
#include "ds_remap.h"
#include <string.h>

int ds_role_color(const char *role, ds_rgba in, ds_rgba *out) {
    static const struct { const char *name; ds_rgba (*col)(void); } table[] = {
        { "window-background", ds_col_window }, { "control-background", ds_col_text_bg },
        { "text-background", ds_col_text_bg }, { "field", ds_col_field },
        { "text", ds_col_text }, { "separator", ds_col_grid },
    };
    if (!role) return 0;
    if (!strcmp(role, "adaptive")) { *out = ds_adaptive_remap(in); return 1; }
    for (unsigned i = 0; i < sizeof table / sizeof table[0]; i++)
        if (!strcmp(role, table[i].name)) { *out = table[i].col(); out->a = in.a; return 1; }
    return 0;
}

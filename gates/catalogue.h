#ifndef GATE_CATALOGUE_H
#define GATE_CATALOGUE_H
/* The catalogue of object classes, and the harness that renders and checks
   them. Shared by it_catalogue (10.9, under the payload) and the host's
   reference tool (native DarkAqua). MRC, 10.9 APIs; host-only code behind
   GATE_HOST. */
#include "gate.h"
#include <stdio.h>

typedef NSView *(^gate_build)(void);   /* the control, sized as this OS sizes it; nil = class absent.
                                          Or a titled window's frame view (its content view's
                                          superview): rendered whole, probes on the frame's bounds,
                                          the window not key (neither host nor VM can make a test
                                          window key) */
BOOL gate_is_window(NSView *v);

#define GATE_MAX 8
typedef struct {
    const char *name;
    gate_build build;
    gate_probe probes[GATE_MAX];        /* until a NULL name */
    gate_rule rules[GATE_MAX];          /* until a NULL text */
    const char *native_from;            /* pinned entries: the native entry their relations come from */
    const char *fixture;                /* pinned entries: artwork under gates/widgets/ */
} gate_entry;

int gate_catalogue(const gate_entry **out);   /* returns the count */
/* the class a fix.<role> entry builds: GateFixed_<role, - as _> */
NSString *gate_fixed_class_name(const char *role);
extern const char *const gate_fixed_roles[];   /* NULL-terminated: the roles with a fix.<role> entry */

/* A pinned widget: a view that draws CoreUI artwork recorded from a real
   app (gates/widgets/<fixture>.png, light, as 10.9 draws it) through the
   payload's CUIDraw replacement (ds_paint_cuidraw, looked up in
   gate_payload, the handle it_catalogue dlopen'd; NULL on the host), as if
   CoreUI had drawn it. `value` is the widget's "value" option (a segment's
   selection), or -1 for none. nil if the fixture file is missing. */
extern void *gate_payload;
NSView *gate_pinned_view(const char *fixture, const char *widget, long value);

typedef struct { int pass, fail, skip; } gate_tally;

/* The control at (10,10) on a surface 20pt larger each way, in a borderless
   window. Surface: VM dark 0.16/0.16/0.17, light 0.93; host
   windowBackgroundColor under the window's appearance. */
NSView *gate_stage(NSView *control, int dark);
void gate_stage_set_dark(NSView *stage, int dark);

/* Measure e's probes on `img` (a render of the stage; `control` is the
   control's frame in it) and evaluate e's rules. Each rule prints one line
   to `report`: "ok|FAIL|skip <entry> <rule> (lhs=.. rhs=..)". Probe values
   go to `values` (if not NULL) as "<entry> <probe> <value>". Returns the
   number of failed rules. */
int gate_check_entry(const gate_entry *e, NSBitmapImageRep *img, NSRect control, double surface,
                     int include_ours_only, gate_tally *t, FILE *report);
int gate_probe_values(const gate_entry *e, NSBitmapImageRep *img, NSRect control, double surface,
                      gate_value *out, int max);

typedef struct {
    void (*to_dark)(void), (*to_light)(void);   /* VM: dm_activate/dm_deactivate; host: NULL */
    int include_ours_only;                      /* VM 1, host 0 */
    int require_restore;                        /* VM 1: light after dark equals light before, byte for byte */
    int skip_pinned;                            /* host 1: pinned entries need the payload */
    const char *dump_dir;                       /* write <entry>-{light,dark}.png there, or NULL */
    FILE *report, *values;                      /* values: "<entry> <probe> dark=<v> light=<v>" or NULL */
} gate_run_opts;
gate_tally gate_run_all(const gate_run_opts *o);   /* with dump_dir, also writes its contact sheet */
void gate_contact_sheet(const char *dir);
#endif

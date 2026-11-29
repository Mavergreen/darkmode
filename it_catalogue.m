#import <Cocoa/Cocoa.h>
#include <dlfcn.h>
#include "catalogue.h"

/* The class gate on 10.9: every catalogue entry (gates/catalogue.m) under the
   real payload (dlopen'd darkmode.dylib, dm_activate/dm_deactivate), checked
   against its rules including "ours only" ones, and light restored byte for
   byte. IT_DUMP=<dir> writes each entry's renders and a contact sheet.
   Last line: CATALOGUE OK / CATALOGUE FAIL. */

static void (*p_act)(void), (*p_deact)(void);
static void to_dark(void)  { p_act(); }
static void to_light(void) { p_deact(); }

int main(int argc, char **argv) {
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    [NSApplication sharedApplication];
    const char *lib = argc > 1 ? argv[1] : "./darkmode.dylib";
    /* a payload already here (MIP injected the installed one) would answer
       for ours: every result would be about the wrong build */
    if (dlsym(RTLD_DEFAULT, "dm_activate")) { printf("a darkmode payload is already loaded (is /usr/share/mip/disabled missing?)\nCATALOGUE FAIL\n"); return 1; }
    void *h = dlopen(lib, RTLD_NOW);
    if (!h) { printf("dlopen %s: %s\nCATALOGUE FAIL\n", lib, dlerror()); return 1; }
    p_act = (void (*)(void))dlsym(h, "dm_activate");
    p_deact = (void (*)(void))dlsym(h, "dm_deactivate");
    gate_payload = h;
    void (*p_scroller)(void) = (void (*)(void))dlsym(h, "ds_scroller_install");
    if (!p_act || !p_deact || !p_scroller) { printf("missing payload symbols\nCATALOGUE FAIL\n"); return 1; }
    /* installing the scroller hooks again must change nothing: hooked twice,
       the "original" would be our own hook, and the scroller entries' light
       renders below would recurse */
    p_scroller();
    gate_run_opts o = { to_dark, to_light, 1, 1, 0, getenv("IT_DUMP"), stdout, NULL };
    gate_tally t = gate_run_all(&o);
    puts(t.fail ? "CATALOGUE FAIL" : "CATALOGUE OK");
    [pool drain];
    return t.fail != 0;
}

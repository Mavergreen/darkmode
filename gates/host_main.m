#import <Cocoa/Cocoa.h>
#include "catalogue.h"

/* Host side of the class gate (built by gates/reference.sh with GATE_HOST):
   every catalogue entry drawn by this Mac in Aqua and DarkAqua, its rules
   checked against native ("ours only" rules skipped and listed), probe
   values written for the reference file, and a contact sheet.
   usage: gate-reference <outdir> <values-file>   exit 1 if native breaks a rule */

int main(int argc, char **argv) {
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    if (argc < 3) { fprintf(stderr, "usage: %s <outdir> <values-file>\n", argv[0]); return 2; }
    [NSApplication sharedApplication];
    FILE *vals = fopen(argv[2], "w");
    if (!vals) { perror(argv[2]); return 2; }
    gate_run_opts o = { NULL, NULL, 0, 0, 1, argv[1], stdout, vals };
    gate_tally t = gate_run_all(&o);
    fclose(vals);
    gate_contact_sheet(argv[1]);
    puts(t.fail ? "REFERENCE FAIL: native breaks a rule (fix the probe, or mark the rule ours only with its reason)" : "REFERENCE OK");
    [pool drain];
    return t.fail != 0;
}

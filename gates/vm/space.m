#import <Foundation/Foundation.h>
/* gates/vm/space — a window on another Space, for the switching run's
   awkward moment (private CGS calls, as 10.9's Dock makes them):
     space current               the Space shown now
     space new                   a Space of our own, printed
     space move <wid> <from> <to> the window moved from one Space to another
     space show <sid> <hide-sid> one Space shown, the other hidden
     space destroy <sid>
   Exit 1 when a call fails. */
typedef int CGSConnectionID;
typedef uint64_t CGSSpaceID;
extern CGSConnectionID _CGSDefaultConnection(void);
extern CGSSpaceID CGSGetActiveSpace(CGSConnectionID);
extern CGSSpaceID CGSSpaceCreate(CGSConnectionID, int, CFDictionaryRef);
extern void CGSSpaceDestroy(CGSConnectionID, CGSSpaceID);
extern void CGSAddWindowsToSpaces(CGSConnectionID, CFArrayRef, CFArrayRef);
extern void CGSRemoveWindowsFromSpaces(CGSConnectionID, CFArrayRef, CFArrayRef);
extern void CGSShowSpaces(CGSConnectionID, CFArrayRef);
extern void CGSHideSpaces(CGSConnectionID, CFArrayRef);
extern void CGSSpaceSetAbsoluteLevel(CGSConnectionID, CGSSpaceID, int);

int main(int argc, char **argv) { @autoreleasepool {
    CGSConnectionID c = _CGSDefaultConnection();
    if (argc == 2 && !strcmp(argv[1], "current")) { printf("%llu\n", CGSGetActiveSpace(c)); return 0; }
    if (argc == 2 && !strcmp(argv[1], "new")) {
        CGSSpaceID s = CGSSpaceCreate(c, 1, NULL);
        if (!s) return 1;
        CGSSpaceSetAbsoluteLevel(c, s, 0);
        printf("%llu\n", s); return 0;
    }
    if (argc == 5 && !strcmp(argv[1], "move")) {
        NSArray *w = @[ @(strtoull(argv[2], NULL, 10)) ];
        CGSAddWindowsToSpaces(c, (__bridge CFArrayRef)w, (__bridge CFArrayRef)@[ @(strtoull(argv[4], NULL, 10)) ]);
        CGSRemoveWindowsFromSpaces(c, (__bridge CFArrayRef)w, (__bridge CFArrayRef)@[ @(strtoull(argv[3], NULL, 10)) ]);
        return 0;
    }
    if (argc == 4 && !strcmp(argv[1], "show")) {
        CGSShowSpaces(c, (__bridge CFArrayRef)@[ @(strtoull(argv[2], NULL, 10)) ]);
        CGSHideSpaces(c, (__bridge CFArrayRef)@[ @(strtoull(argv[3], NULL, 10)) ]);
        return 0;
    }
    if (argc == 3 && !strcmp(argv[1], "destroy")) { CGSSpaceDestroy(c, strtoull(argv[2], NULL, 10)); return 0; }
    fprintf(stderr, "usage: space current | new | move <wid> <from> <to> | show <sid> <hide-sid> | destroy <sid>\n");
    return 2;
} }

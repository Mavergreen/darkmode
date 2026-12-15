/* platform: macOS-only -- 10.9 VM, Aqua session */
#include <ApplicationServices/ApplicationServices.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

/* click <x> <y> — one left click, synthesized, at that point (global points, top-left origin, as
   gates/vm/viewtree.m prints frames): the pointer moves there, then a press and a release.
   click key <virtual key code> — one key, pressed and released (125 down, 126 up, 36 return).
   For tests/vm/prefpane-test.sh: System Events' "click at" fails on 10.9 with -1700, and an ssh
   session's accessibility trust can lapse partway through a run; posted events need neither. */
static int post(CGEventType type, CGPoint p) {
    CGEventRef e = CGEventCreateMouseEvent(NULL, type, p, kCGMouseButtonLeft);
    if (!e) return 1;
    CGEventPost(kCGHIDEventTap, e);
    CFRelease(e);
    usleep(50000);
    return 0;
}

static int key(CGKeyCode k) {
    for (int down = 1; down >= 0; down--) {
        CGEventRef e = CGEventCreateKeyboardEvent(NULL, k, down);
        if (!e) return 1;
        CGEventPost(kCGHIDEventTap, e);
        CFRelease(e);
        usleep(50000);
    }
    return 0;
}

int main(int argc, char **argv) {
    if (argc != 3) { fprintf(stderr, "usage: %s <x> <y> | key <code>\n", argv[0]); return 2; }
    if (!strcmp(argv[1], "key")) return key((CGKeyCode)atoi(argv[2]));
    CGPoint p = CGPointMake(atof(argv[1]), atof(argv[2]));
    return post(kCGEventMouseMoved, p) || post(kCGEventLeftMouseDown, p) || post(kCGEventLeftMouseUp, p);
}

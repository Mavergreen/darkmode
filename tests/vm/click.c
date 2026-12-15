/* platform: macOS-only -- 10.9 VM, Aqua session */
#include <ApplicationServices/ApplicationServices.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

/* click <pid> <x> <y> — one left click, synthesized, at that point (global points, top-left
   origin, as gates/vm/viewtree.m prints frames): the pointer moves there, then a press and a
   release. Only if the topmost window at the point is <pid>'s, else exit 3 and nothing is posted.
   click <pid> <x> <y> key <virtual key code> — one key, pressed and released (125 down, 126 up,
   36 return), once a menu of <pid>'s (a window above the normal layer) is open at the point: up to
   2 s for it, else exit 3 and nothing is posted.
   For tests/vm/prefpane-test.sh: System Events' "click at" fails on 10.9 with -1700, and an ssh
   session's accessibility trust can lapse partway through a run; posted events need neither. */

/* the owner, its name and the layer of the topmost on-screen window containing p; 0 if none. Not
   counted: the system's chrome from the Dock's level to the status items' (the Dock's full-screen
   window, which clicks pass through, and the menu bar's), the pointer's own window at the cursor's
   level (WindowServer's "Cursor": on screen where the pointer is drawn in software, as on a VM
   without a hardware cursor, CI's; clicks pass through it), nor a window drawn fully transparent. */
static int top_at(CGPoint p, pid_t *owner, int *layer, char *name, size_t namelen) {
    CFArrayRef ws = CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements, kCGNullWindowID);
    int found = 0, chrome_lo = CGWindowLevelForKey(kCGDockWindowLevelKey), chrome_hi = CGWindowLevelForKey(kCGStatusWindowLevelKey),
        cursor = CGWindowLevelForKey(kCGCursorWindowLevelKey);
    for (CFIndex i = 0; ws && i < CFArrayGetCount(ws) && !found; i++) {
        CFDictionaryRef w = CFArrayGetValueAtIndex(ws, i);
        CGRect r;
        CFDictionaryRef b = CFDictionaryGetValue(w, kCGWindowBounds);
        if (!b || !CGRectMakeWithDictionaryRepresentation(b, &r) || !CGRectContainsPoint(r, p)) continue;
        CFNumberRef o = CFDictionaryGetValue(w, kCGWindowOwnerPID), l = CFDictionaryGetValue(w, kCGWindowLayer),
                    a = CFDictionaryGetValue(w, kCGWindowAlpha);
        double alpha = 1;
        int lv;
        if (!o || !l) continue;
        if (a) CFNumberGetValue(a, kCFNumberDoubleType, &alpha);
        CFNumberGetValue(l, kCFNumberIntType, &lv);
        if (alpha <= 0 || (lv >= chrome_lo && lv <= chrome_hi) || lv >= cursor) continue;
        CFNumberGetValue(o, kCFNumberIntType, owner);
        *layer = lv;
        CFStringRef n = CFDictionaryGetValue(w, kCGWindowOwnerName);
        if (!n || !CFStringGetCString(n, name, (CFIndex)namelen, kCFStringEncodingUTF8)) snprintf(name, namelen, "?");
        found = 1;
    }
    if (ws) CFRelease(ws);
    return found;
}

static int post_mouse(CGEventType type, CGPoint p) {
    CGEventRef e = CGEventCreateMouseEvent(NULL, type, p, kCGMouseButtonLeft);
    if (!e) return 1;
    CGEventPost(kCGHIDEventTap, e);
    CFRelease(e);
    usleep(50000);
    return 0;
}
static int post_key(CGKeyCode k) {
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
    int key = argc == 6 && !strcmp(argv[4], "key");
    if (argc != 4 && !key) { fprintf(stderr, "usage: %s <pid> <x> <y> [key <code>]\n", argv[0]); return 2; }
    pid_t want = (pid_t)atoi(argv[1]), owner = 0;
    CGPoint p = CGPointMake(atof(argv[2]), atof(argv[3]));
    int layer = 0;
    char name[128] = "none";
    if (key) {
        for (int n = 0; n < 40; n++) {   /* the menu: up to 2 s */
            if (top_at(p, &owner, &layer, name, sizeof name) && owner == want && layer > 0) return post_key((CGKeyCode)atoi(argv[5]));
            usleep(50000);
        }
        fprintf(stderr, "click: no menu of %d's open at %.0f, %.0f (topmost: pid %d, %s, layer %d): no key posted\n",
                (int)want, p.x, p.y, (int)owner, name, layer);
        return 3;
    }
    if (!top_at(p, &owner, &layer, name, sizeof name) || owner != want) {
        fprintf(stderr, "click: the topmost window at %.0f, %.0f is pid %d's (%s, layer %d), not %d's: no click posted\n",
                p.x, p.y, (int)owner, name, layer, (int)want);
        return 3;
    }
    return post_mouse(kCGEventMouseMoved, p) || post_mouse(kCGEventLeftMouseDown, p) || post_mouse(kCGEventLeftMouseUp, p);
}

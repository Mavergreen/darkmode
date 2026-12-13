#import <Foundation/Foundation.h>
#import <ApplicationServices/ApplicationServices.h>

/* winlist <pid> — that process's on-screen windows at layers 0-20 (documents,
   floating panels, modal panels such as the crash dialog; not menus, the
   menu bar or the desktop), front to back:
     <key>\t<window id>\t<x> <y> <w> <h>      (points, screen top-left)
   winlist --keys — titles on stdin, one per line, their keys on stdout.
   A key is the window's title with blanks, '/' and ':' made '_'; a title
   seen before gets #2, #3...; an empty title is win1, win2... in order; a
   key already taken (a title that reads "win1" or "X#2") gets the next
   free #n. So keys stay unique, and stable across runs that show the
   same windows. A window titled with the home folder's name (Finder's home
   window) is keyed "home", the same on every Mac whoever the user. A
   count the title ends with, in parentheses ("All Contacts (5 cards)",
   "Inbox (3)", "Dictionary (65 found)"), is left out: it changes from run
   to run. Parentheses without a digit ("(My Processes)") stay.
   MRC; 10.9 APIs. */

static NSString *without_count(NSString *title) {
    if (![title hasSuffix:@")"]) return title;
    NSRange open = [title rangeOfString:@" (" options:NSBackwardsSearch];
    if (open.location == NSNotFound || open.location == 0) return title;
    NSString *inside = [title substringFromIndex:open.location];
    if ([inside rangeOfCharacterFromSet:[NSCharacterSet decimalDigitCharacterSet]].location == NSNotFound) return title;
    return [title substringToIndex:open.location];
}

static NSString *key_for(NSString *title, NSMutableSet *used, int *untitled) {
    static NSString *home;
    if (!home) home = [[[NSFileManager defaultManager] displayNameAtPath:NSHomeDirectory()] retain];
    if (home && [title isEqualToString:home]) title = @"home";
    title = without_count(title);
    NSMutableString *k = [NSMutableString string];
    for (NSUInteger i = 0; i < [title length]; i++) {
        unichar c = [title characterAtIndex:i];
        BOOL blank = [[NSCharacterSet whitespaceAndNewlineCharacterSet] characterIsMember:c];
        [k appendString:(blank || c == '/' || c == ':') ? @"_" : [NSString stringWithCharacters:&c length:1]];
    }
    NSString *base = [k length] ? k : [NSString stringWithFormat:@"win%d", ++*untitled];
    NSString *key = base;
    for (int n = 2; [used containsObject:key]; n++) key = [NSString stringWithFormat:@"%@#%d", base, n];
    [used addObject:key];   /* titles and made keys share one namespace: no collisions */
    return key;
}

int main(int argc, char **argv) {
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    NSMutableSet *seen = [NSMutableSet set];
    int untitled = 0;
    if (argc == 2 && !strcmp(argv[1], "--keys")) {
        NSData *d = [[NSFileHandle fileHandleWithStandardInput] readDataToEndOfFile];
        NSString *s = [[[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] autorelease];
        NSArray *ls = [s componentsSeparatedByString:@"\n"];
        if ([ls count] && ![[ls lastObject] length]) ls = [ls subarrayWithRange:NSMakeRange(0, [ls count] - 1)];
        for (NSString *t in ls) printf("%s\n", [key_for(t, seen, &untitled) UTF8String]);
        [pool drain];
        return 0;
    }
    if (argc != 2 || atoi(argv[1]) <= 0) { fprintf(stderr, "usage: %s <pid> | --keys\n", argv[0]); return 2; }
    int pid = atoi(argv[1]);
    CFArrayRef wins = CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements, kCGNullWindowID);
    for (NSDictionary *w in (NSArray *)wins) {   /* front to back */
        if ([[w objectForKey:(id)kCGWindowOwnerPID] intValue] != pid) continue;
        int layer = [[w objectForKey:(id)kCGWindowLayer] intValue];
        if (layer < 0 || layer > 20) continue;
        CGRect b;
        if (!CGRectMakeWithDictionaryRepresentation((CFDictionaryRef)[w objectForKey:(id)kCGWindowBounds], &b)) continue;
        if (b.size.width < 2 || b.size.height < 2) continue;
        NSString *title = [w objectForKey:(id)kCGWindowName];
        printf("%s\t%u\t%.0f %.0f %.0f %.0f\n", [key_for(title ? title : @"", seen, &untitled) UTF8String],
               [[w objectForKey:(id)kCGWindowNumber] unsignedIntValue], b.origin.x, b.origin.y, b.size.width, b.size.height);
    }
    if (wins) CFRelease(wins);
    [pool drain];
    return 0;
}

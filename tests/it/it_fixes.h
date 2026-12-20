/* Tests give the payload its fix parameters as the bundle does: a plist of
   { app: { fix-id: [rows] } } named by DM_FIXES_PLIST, for app DM_FIXES_APP.
   Call before ds_params_load() (or before dlopen'ing the payload). */
#import <Foundation/Foundation.h>
#include <stdlib.h>
static inline void it_fixes(const char *app, NSDictionary *fixes) {
    NSString *a = [NSString stringWithUTF8String:app];
    NSString *p = [NSTemporaryDirectory() stringByAppendingPathComponent:[a stringByAppendingString:@"-fixes.plist"]];
    [@{ a: fixes } writeToFile:p atomically:YES];
    setenv("DM_FIXES_PLIST", [p fileSystemRepresentation], 1);
    setenv("DM_FIXES_APP", app, 1);
}

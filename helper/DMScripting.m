/* platform: macOS-only -- Dark Mode.app */
#import "DMHelper.h"
#include "ds_toggle.h"

/* The dictionary's two application properties (DarkMode.sdef), answered by the application delegate.
   Each getter reads the setting fresh; each setter goes through the one switch: `dark mode` is a
   choice by hand (dm_set_mode: Auto off), `automatic` is dm_set_auto (the helper then applies the
   mode, on the notification the switch posts). A setting that cannot be saved is the script's error. */
@implementation DMHelper (DMScripting)

- (BOOL)application:(NSApplication *)sender delegateHandlesKey:(NSString *)key
{
    (void)sender;
    return [key isEqualToString:@"darkMode"] || [key isEqualToString:@"automatic"];
}

static void failed(NSString *what)
{
    NSScriptCommand *cmd = [NSScriptCommand currentCommand];
    cmd.scriptErrorNumber = errOSACantAssign;
    cmd.scriptErrorString = [NSString stringWithFormat:@"Dark Mode could not save %@.", what];
}

- (NSNumber *)darkMode { return @(dm_mode_is_dark() != 0); }

- (void)setDarkMode:(NSNumber *)dark
{
    if (dm_set_mode(dark.boolValue)) failed(@"the mode");
}

- (NSNumber *)automatic { return @(dm_auto_is_on() != 0); }

- (void)setAutomatic:(NSNumber *)on
{
    if (dm_set_auto(on.boolValue)) failed(@"Auto");
}

@end

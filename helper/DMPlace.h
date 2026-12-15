/* platform: macOS-only -- Dark Mode.app */
#import <Foundation/Foundation.h>
#include "ds_sun.h"

/* Where Auto computes the sun for, in order: the last Core Location fix (kept in the darkmode
   domain as LastLatitude/LastLongitude, so a Mac off Wi-Fi keeps its schedule); else the city
   chosen in Date & Time (/Library/Preferences/.GlobalPreferences.plist's
   com.apple.preferences.timezone.selected_city); else the current time zone's zone.tab city.
   Test hooks: DM_HELPER_CITY_PLIST replaces that plist; DM_HELPER_NO_LOCATION=1 skips Core
   Location and any stored fix. */
@interface DMPlace : NSObject

/* onChange runs on the main thread after a new fix has been stored. */
- (instancetype)initWithChange:(void (^)(void))onChange;

/* Core Location, with Auto on (kilometer accuracy, significant changes). Starting it is what asks the
   user on 10.9, so it starts only in answer to the user's turning Auto on, or once they have said yes
   (dm_locate.h). autoTurnedOn: the user turned Auto on. keepLocating: Auto is on; start if due (each
   step and wake call it, so Location Services turned back on is picked up). stopLocating: Auto off. */
- (void)autoTurnedOn;
- (void)keepLocating;
- (void)stopLocating;

/* A fix, as Core Location delivers one: kept (in memory and in the domain), then onChange.
   The test hook's fake fix comes in here too, so it is used even with DM_HELPER_NO_LOCATION. */
- (void)takeFixLatitude:(double)lat longitude:(double)lon;

/* The place, by the chain above, and the note that says which (DM_PLACE_KEY's value).
   Returns NO, with the no-place note, when the chain has nothing. */
- (BOOL)resolve:(ds_place *)out note:(NSString **)note;

@end

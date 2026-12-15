/* platform: macOS-only -- Dark Mode.app */
#import "DMPlace.h"
#import <CoreLocation/CoreLocation.h>
#include <stdlib.h>
#include <string.h>
#include "ds_toggle.h"
#include "ds_zonetab.h"
#include "dm_locate.h"

#define DM_LAT_KEY     @"LastLatitude"
#define DM_LON_KEY     @"LastLongitude"
#define DM_CITY_PLIST  @"/Library/Preferences/.GlobalPreferences.plist"
#define DM_CITY_KEY    @"com.apple.preferences.timezone.selected_city"
#define DM_ZONETAB     "/usr/share/zoneinfo/zone.tab"

/* The darkmode domain, the current user's, any host: where the CLI and the pane read. */
static void domain_set(NSString *key, id value)
{
    CFPreferencesSetValue((__bridge CFStringRef)key, (__bridge CFPropertyListRef)value, CFSTR(DM_DOMAIN),
                          kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
}
static id domain_get(NSString *key)
{
    return CFBridgingRelease(CFPreferencesCopyValue((__bridge CFStringRef)key, CFSTR(DM_DOMAIN),
                                                    kCFPreferencesCurrentUser, kCFPreferencesAnyHost));
}
static void domain_sync(void)
{
    CFPreferencesSynchronize(CFSTR(DM_DOMAIN), kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
}

/* A coordinate in [lo, hi], from a number or a string that is wholly one. */
static BOOL coordinate(id v, double lo, double hi, double *out)
{
    double d;
    if ([v isKindOfClass:[NSNumber class]]) d = [v doubleValue];
    else if ([v isKindOfClass:[NSString class]]) {
        NSScanner *sc = [NSScanner scannerWithString:v];
        if (![sc scanDouble:&d] || ![sc isAtEnd]) return NO;
    } else return NO;
    if (!(d >= lo && d <= hi)) return NO;   /* also refuses NaN */
    *out = d;
    return YES;
}

@interface DMPlace () <CLLocationManagerDelegate>
@end

@implementation DMPlace {
    void (^_onChange)(void);
    CLLocationManager *_manager;
    BOOL _noLocation;
    BOOL _haveFix;           /* a fix this run (Core Location's, or the test hook's) */
    ds_place _fix;
    NSString *_cityPlist;
    dm_locate_state _loc;    /* when to locate: dm_locate_on decides, from the facts filled in fresh */
}

- (instancetype)initWithChange:(void (^)(void))onChange
{
    if ((self = [super init])) {
        _onChange = [onChange copy];
        const char *nl = getenv("DM_HELPER_NO_LOCATION"), *cp = getenv("DM_HELPER_CITY_PLIST");
        _noLocation = nl && !strcmp(nl, "1");
        _cityPlist = cp && *cp ? [NSString stringWithUTF8String:cp] : DM_CITY_PLIST;
    }
    return self;
}

/* DM_HELPER_AUTH=denied (tests/vm/helper-test.sh) stands for the user's "Don't Allow". Under
   DM_HELPER_NO_LOCATION=1 the test stands in for Core Location, and its fixes for an allowed one's:
   the machine's own answer is not asked (a guest with Location Services off says denied, and would
   drop them). */
static dm_loc_auth auth_now(void)
{
    const char *h = getenv("DM_HELPER_AUTH"), *nl = getenv("DM_HELPER_NO_LOCATION");
    if (h && !strcmp(h, "denied")) return DM_LOC_DENIED;
    if (nl && !strcmp(nl, "1")) return DM_LOC_AUTHORIZED;
    switch ([CLLocationManager authorizationStatus]) {
    case kCLAuthorizationStatusAuthorized:    return DM_LOC_AUTHORIZED;
    case kCLAuthorizationStatusNotDetermined: return DM_LOC_NOT_DETERMINED;
    default:                                  return DM_LOC_DENIED;
    }
}

/* An event for the locating decision (dm_locate.h): fill in the facts, let it decide, then do it.
   The manager exists while Auto is on, so an authorization change reaches us even before we have
   started (creating one asks nothing; starting is what asks, on 10.9, naming the app). */
- (void)locate:(dm_loc_event)ev autoOn:(BOOL)on
{
    if (_noLocation) return;
    if (on && !_manager) {
        _manager = [[CLLocationManager alloc] init];
        _manager.delegate = self;
        _manager.desiredAccuracy = kCLLocationAccuracyKilometer;
        _manager.distanceFilter = 1000;
    }
    _loc.auto_on = on;
    _loc.services_enabled = [CLLocationManager locationServicesEnabled];
    _loc.auth = auth_now();
    switch (dm_locate_on(&_loc, ev)) {
    case DM_LOC_START:
        if ([CLLocationManager significantLocationChangeMonitoringAvailable])
            [_manager startMonitoringSignificantLocationChanges];
        else
            [_manager startUpdatingLocation];
        break;
    case DM_LOC_STOP:
        [_manager stopMonitoringSignificantLocationChanges];
        [_manager stopUpdatingLocation];
        break;
    case DM_LOC_KEEP:
        break;
    }
}

- (void)autoTurnedOn { [self locate:DM_LOC_EV_AUTO_ON autoOn:YES]; }
- (void)keepLocating { [self locate:DM_LOC_EV_STEP autoOn:YES]; }
- (void)stopLocating { [self locate:DM_LOC_EV_AUTO_OFF autoOn:NO]; }

- (void)locationManager:(CLLocationManager *)manager didUpdateLocations:(NSArray *)locations
{
    (void)manager;
    CLLocation *fix = [locations lastObject];
    if (!fix || fix.horizontalAccuracy < 0) return;
    CLLocationCoordinate2D c = fix.coordinate;
    if (!CLLocationCoordinate2DIsValid(c)) return;
    [self takeFixLatitude:c.latitude longitude:c.longitude];
}

- (void)takeFixLatitude:(double)lat longitude:(double)lon
{
    if (!(lat >= -90 && lat <= 90 && lon >= -180 && lon <= 180)) return;
    if (auth_now() == DM_LOC_DENIED) return;   /* the user said no: not kept, not used */
    _fix.lat = lat; _fix.lon = lon;
    _haveFix = YES;
    domain_set(DM_LAT_KEY, @(lat));
    domain_set(DM_LON_KEY, @(lon));
    domain_sync();
    if (_onChange) _onChange();
}

- (void)locationManager:(CLLocationManager *)manager didFailWithError:(NSError *)error
{
    (void)manager;
    /* no fix: the chain falls back. Denied: stop, and stay on the fallbacks until the user allows it
       or turns Auto on again (no retry loop). Anything else: a later fix re-plans. */
    if ([error.domain isEqualToString:kCLErrorDomain] && error.code == kCLErrorDenied)
        [self locate:DM_LOC_EV_DENIED_ERROR autoOn:_loc.auto_on];
}

- (void)locationManager:(CLLocationManager *)manager didChangeAuthorizationStatus:(CLAuthorizationStatus)status
{
    (void)manager; (void)status;   /* read again in locate:, with the rest */
    [self locate:DM_LOC_EV_AUTH_CHANGED autoOn:_loc.auto_on];
}

- (BOOL)storedFix:(ds_place *)out
{
    domain_sync();
    double lat, lon;
    if (!coordinate(domain_get(DM_LAT_KEY), -90, 90, &lat) || !coordinate(domain_get(DM_LON_KEY), -180, 180, &lon))
        return NO;
    out->lat = lat; out->lon = lon;
    return YES;
}

- (NSString *)city:(ds_place *)out
{
    NSDictionary *prefs = [NSDictionary dictionaryWithContentsOfFile:_cityPlist];
    NSDictionary *city = [prefs isKindOfClass:[NSDictionary class]] ? prefs[DM_CITY_KEY] : nil;
    if (![city isKindOfClass:[NSDictionary class]]) return nil;
    NSString *name = city[@"Name"];
    double lat, lon;
    if (![name isKindOfClass:[NSString class]] || !name.length) return nil;
    if (!coordinate(city[@"Latitude"], -90, 90, &lat) || !coordinate(city[@"Longitude"], -180, 180, &lon)) return nil;
    out->lat = lat; out->lon = lon;
    return name;
}

/* The user denied the location: a fix kept from before is not used, and goes (the last fix is kept
   so that a Mac off Wi-Fi keeps its schedule, not to outlive a "Don't Allow"). */
- (void)forgetFix
{
    _haveFix = NO;
    domain_sync();
    if (!domain_get(DM_LAT_KEY) && !domain_get(DM_LON_KEY)) return;
    domain_set(DM_LAT_KEY, nil);
    domain_set(DM_LON_KEY, nil);
    domain_sync();
}

- (BOOL)resolve:(ds_place *)out note:(NSString **)note
{
    if (auth_now() == DM_LOC_DENIED) [self forgetFix];
    else if (_haveFix) {
        *out = _fix;
        *note = @"Using your location";
        return YES;
    }
    else if (!_noLocation && [self storedFix:out]) {
        *note = @"Using your location";
        return YES;
    }
    NSString *name = [self city:out];
    if (name) {
        *note = [NSString stringWithFormat:@"Using %@ (Date & Time)", name];
        return YES;
    }
    NSString *tz = [[NSTimeZone systemTimeZone] name];
    if (tz.length && ds_zonetab_place(DM_ZONETAB, tz.UTF8String, out) == 0) {
        *note = [NSString stringWithFormat:@"Using %@'s reference city", tz];
        return YES;
    }
    *note = @"No place: Auto keeps the current mode";
    return NO;
}

@end

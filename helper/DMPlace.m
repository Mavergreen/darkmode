/* platform: macOS-only -- Dark Mode.app */
#import "DMPlace.h"
#import <CoreLocation/CoreLocation.h>
#include <stdlib.h>
#include <string.h>
#include "ds_toggle.h"
#include "ds_zonetab.h"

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

- (void)setLocating:(BOOL)on
{
    if (_noLocation) return;
    if (!on) {
        if (_manager) {
            [_manager stopMonitoringSignificantLocationChanges];
            [_manager stopUpdatingLocation];
        }
        return;
    }
    if (![CLLocationManager locationServicesEnabled]) return;
    if (!_manager) {
        _manager = [[CLLocationManager alloc] init];
        _manager.delegate = self;
        _manager.desiredAccuracy = kCLLocationAccuracyKilometer;
        _manager.distanceFilter = 1000;
    }
    /* 10.9 has no authorization request: starting is what asks, naming the app */
    if ([CLLocationManager significantLocationChangeMonitoringAvailable])
        [_manager startMonitoringSignificantLocationChanges];
    else
        [_manager startUpdatingLocation];
}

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
    _fix.lat = lat; _fix.lon = lon;
    _haveFix = YES;
    domain_set(DM_LAT_KEY, @(lat));
    domain_set(DM_LON_KEY, @(lon));
    domain_sync();
    if (_onChange) _onChange();
}

- (void)locationManager:(CLLocationManager *)manager didFailWithError:(NSError *)error
{
    (void)manager; (void)error;   /* no fix: the chain falls back; a later fix re-plans */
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

- (BOOL)resolve:(ds_place *)out note:(NSString **)note
{
    if (_haveFix) {
        *out = _fix;
        *note = @"Using your location";
        return YES;
    }
    if (!_noLocation && [self storedFix:out]) {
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

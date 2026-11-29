#ifndef DS_CORE_H
#define DS_CORE_H
#include <CoreFoundation/CoreFoundation.h>
#include <ApplicationServices/ApplicationServices.h>

typedef enum { DS_MODE_LOG = 0, DS_MODE_PAINT = 1, DS_MODE_PAINT_NOTEXT = 2 } ds_mode_t;

/* Read DARKSPIKE_MODE env var; "paint" -> DS_MODE_PAINT, else DS_MODE_LOG. */
ds_mode_t ds_mode_from_env(void);

/* Serialize a CoreUI options dict + frame to a single-line C string.
   Caller frees with free(). Never returns NULL. */
char *ds_serialize_options(CFDictionaryRef options, CGRect frame);

/* Composite a dark wash (black @ ~0.55 alpha) over `frame` in `ctx`. */
void ds_paint_wash(CGContextRef ctx, CGRect frame);

#endif

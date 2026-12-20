#include "ds_core.h"
#include <stdlib.h>
#include <string.h>
#include <stdio.h>

ds_mode_t ds_mode_from_env(void) {
    const char *m = getenv("DARKSPIKE_MODE");
    if (m && strcmp(m, "paint") == 0) return DS_MODE_PAINT;
    return DS_MODE_LOG;
}

char *ds_serialize_options(CFDictionaryRef options, CGRect frame) {
    char head[128];
    snprintf(head, sizeof head, "rect=[%.1f %.1f %.1f %.1f]\t",
             frame.origin.x, frame.origin.y, frame.size.width, frame.size.height);

    char *body = NULL;
    if (options) {
        CFStringRef desc = CFCopyDescription(options);
        if (desc) {
            CFIndex cap = CFStringGetMaximumSizeForEncoding(
                CFStringGetLength(desc), kCFStringEncodingUTF8) + 1;
            body = (char *)malloc(cap);
            if (body && !CFStringGetCString(desc, body, cap, kCFStringEncodingUTF8))
                body[0] = '\0';
            CFRelease(desc);
        }
    }
    if (!body) body = strdup("(null)");
    for (char *p = body; *p; ++p) if (*p == '\n' || *p == '\r') *p = ' ';

    size_t n = strlen(head) + strlen(body) + 1;
    char *out = (char *)malloc(n);
    if (out) { strcpy(out, head); strcat(out, body); }
    free(body);
    return out ? out : strdup(head);
}

void ds_paint_wash(CGContextRef ctx, CGRect frame) {
    if (!ctx) return;
    CGContextSaveGState(ctx);
    CGContextSetRGBFillColor(ctx, 0.0, 0.0, 0.0, 0.55);
    CGContextFillRect(ctx, frame);
    CGContextRestoreGState(ctx);
}

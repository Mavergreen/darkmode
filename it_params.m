/* it_params: ds_params reads this app's fix parameters from a plist, and never
   fails a launch over them. Last line: PARAMS OK / PARAMS FAIL. */
#import <Foundation/Foundation.h>
#define DS_PARAMS_TEST 1
#include "ds_params.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <fcntl.h>
#include <unistd.h>

static int g_fail;
static void expect(const char *label, int ok) {
    printf("%-60s %s\n", label, ok ? "ok" : "FAIL");
    if (!ok) g_fail = 1;
}
static const char *P = "/tmp/it_params.plist";
static const char *FG = "dm.appviews.fixed-getter.v1";

static void write_plist(NSDictionary *d) { [d writeToFile:[NSString stringWithUTF8String:P] atomically:YES]; }
static NSDictionary *row(NSString *cls) { return @{ @"class": cls, @"getter": @"backgroundColor", @"role": @"adaptive" }; }
static void load_as(const char *app) {
    ds_params_reset();
    setenv("DM_FIXES_PLIST", P, 1);
    if (app) setenv("DM_FIXES_APP", app, 1); else unsetenv("DM_FIXES_APP");
    ds_params_load();
}

int main(void) { @autoreleasepool {
    write_plist(@{ @"com.example.a": @{ [NSString stringWithUTF8String:FG]: @[ row(@"First"), row(@"Second") ],
                                        @"dm.occurrence.calendar.v1": @[ @{} ] } });
    load_as("com.example.a");
    expect("rows: two rows", ds_params_rows(FG) == 2);
    const char *c = ds_params_get(FG, 1, "class");
    expect("rows: the second row's class", c && !strcmp(c, "Second"));
    expect("rows: a key the row lacks is NULL", ds_params_get(FG, 0, "nope") == NULL);
    expect("rows: a row past the end is NULL", ds_params_get(FG, 2, "class") == NULL);
    expect("rows: an unlisted fix has no rows", ds_params_rows("dm.webview.listed.v1") == 0);
    expect("has with empty rows", ds_params_has("dm.occurrence.calendar.v1") == 1);
    expect("has: an unlisted fix", ds_params_has("dm.webview.listed.v1") == 0);
    ds_params_load();
    expect("load is idempotent", ds_params_rows(FG) == 2);

    load_as("com.example.none");
    expect("app absent: no rows", ds_params_rows(FG) == 0 && ds_params_has(FG) == 0);

    load_as(NULL);   /* this test is not a bundle: no bundle id */
    expect("no bundle id: no rows", ds_params_rows(FG) == 0);

    FILE *f = fopen(P, "w");
    fputs("<?xml version=\"1.0\"?><plist version=\"1.0\"><dict><key>com.example.a</key><dict><key>dm.app", f);
    fclose(f);
    load_as("com.example.a");
    expect("malformed plist: no rows", ds_params_rows(FG) == 0);

    unlink(P);
    load_as("com.example.a");
    expect("missing plist: no rows", ds_params_rows(FG) == 0);

    NSMutableArray *nine = [NSMutableArray array];
    for (int i = 0; i < 9; i++) [nine addObject:row([NSString stringWithFormat:@"V%d", i])];
    write_plist(@{ @"com.example.a": @{ [NSString stringWithUTF8String:FG]: nine } });
    load_as("com.example.a");
    expect("row cap: nine rows give eight", ds_params_rows(FG) == DS_FIX_ROWS && DS_FIX_ROWS == 8);
    c = ds_params_get(FG, 7, "class");
    expect("row cap: the eighth is V7", c && !strcmp(c, "V7"));
    {   /* ... and says so, on stderr (the console log, for an app) */
        char log[] = "/tmp/it_params.stderr";
        fflush(stderr);
        int saved = dup(2), fd = open(log, O_WRONLY | O_CREAT | O_TRUNC, 0600);
        dup2(fd, 2); close(fd);
        load_as("com.example.a");
        fflush(stderr); dup2(saved, 2); close(saved);
        NSString *said = [NSString stringWithContentsOfFile:@(log) encoding:NSUTF8StringEncoding error:NULL];
        unlink(log);
        expect("row cap: logged", said && [said rangeOfString:@"darkmode: com.example.a: dm.appviews.fixed-getter.v1: 9 rows, using the first 8"].location != NSNotFound);
    }

    write_plist(@{ @"com.example.a": @"not a dict" });
    load_as("com.example.a");
    expect("wrong shape: no rows", ds_params_rows(FG) == 0);
    write_plist(@{ @"com.example.a": @{ [NSString stringWithUTF8String:FG]: @[ @{ @"class": @3 } ] } });
    load_as("com.example.a");
    expect("non-string value: the row is there, the key is NULL", ds_params_rows(FG) == 1 && !ds_params_get(FG, 0, "class"));

    /* proven: the apps that get the app fixes; no key means every app (proof/CONTRACT.md) */
    write_plist(@{ @"com.example.a": @{} });
    load_as("com.example.a");
    expect("no proven key: proven", ds_params_proven() == 1);
    write_plist(@{ @"proven": @[ @"com.example.b", @"com.example.a" ] });
    load_as("com.example.a");
    expect("listed in proven", ds_params_proven() == 1);
    load_as("com.example.c");
    expect("not listed: unproven", ds_params_proven() == 0);
    load_as(NULL);
    expect("proven key, no app id: unproven", ds_params_proven() == 0);
    write_plist(@{ @"proven": @"com.example.a" });
    load_as("com.example.c");
    expect("malformed proven (a string): proven", ds_params_proven() == 1);
    unlink(P);
    load_as("com.example.c");
    expect("no plist: proven", ds_params_proven() == 1);

    /* system processes: the system fixes only, whatever fixes.plist says */
    write_plist(@{ @"com.apple.systemuiserver": @{} });
    load_as("com.apple.systemuiserver");
    expect("SystemUIServer is a system process", ds_params_system_process() == 1 && ds_params_proven() == 0);
    write_plist(@{ @"proven": @[ @"com.apple.dock" ] });
    load_as("com.apple.dock");
    expect("the Dock is a system process, even listed as proven", ds_params_system_process() == 1 && ds_params_proven() == 0);
    unlink(P);
    load_as("com.apple.dock");
    expect("no plist: the Dock is still a system process", ds_params_system_process() == 1 && ds_params_proven() == 0);
    write_plist(@{});
    load_as("com.apple.notificationcenterui");
    expect("Notification Center is a system process", ds_params_system_process() == 1 && ds_params_proven() == 0);
    write_plist(@{ @"com.example.app": @{} });
    load_as("com.example.app");
    expect("an app is not a system process", ds_params_system_process() == 0 && ds_params_proven() == 1);

    /* off: fixes switched off in every process */
    write_plist(@{ @"off": @[ @"dm.menubar.v2" ], @"com.example.a": @{} });
    load_as("com.example.a");
    expect("off lists the fix", ds_params_off("dm.menubar.v2") == 1);
    expect("off: another fix is on", ds_params_off("dm.dock.v1") == 0);
    write_plist(@{ @"com.example.a": @{} });
    load_as("com.example.a");
    expect("off absent: on", ds_params_off("dm.menubar.v2") == 0);
    write_plist(@{ @"off": @[ @"dm.menubar.v2" ] });
    load_as(NULL);
    expect("off with no app id", ds_params_off("dm.menubar.v2") == 1);
    unlink(P);
} printf("%s\n", g_fail ? "PARAMS FAIL" : "PARAMS OK"); return g_fail; }

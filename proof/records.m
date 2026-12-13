/* proof/records: checks the proof records and the fix manifest (proof/CONTRACT.md).
     records check <proof-dir> <reference-file>
     records params <proof-dir> <out.plist>   every record's fix rows, by bundle id (XML plist)
     records allow <proof-dir>                "allow: <bundle_id>" for each proven record, sorted
   MRC, Foundation, 10.9 APIs: builds on the host and on the 10.9 VM. */
#import <Foundation/Foundation.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

#define DS_FIX_ROWS 8   /* as ds_params.h: the payload's hooks per fix */

static int g_bad;
static void bad(NSString *file, NSString *why) {
    printf("RECORDS: %s: %s\n", [file UTF8String], [why UTF8String]);
    g_bad = 1;
}

static NSArray *kinds(void) {
    return @[ @"color.literal", @"color.fixed-named", @"color.nib", @"draw.custom", @"layer.background",
              @"image.light", @"web.content", @"ui.non-appkit" ];
}
static NSArray *roles(void) {
    return @[ @"window-background", @"control-background", @"text-background", @"field", @"text",
              @"separator", @"adaptive" ];
}
static NSArray *verdicts(void) { return @[ @"COVERED", @"CONFIRMED", @"EXCEPTED", @"UNCOVERED", @"UNRESOLVED" ]; }
static BOOL blocking(NSString *v) { return [v isEqual:@"UNCOVERED"] || [v isEqual:@"UNRESOLVED"]; }

static BOOL isa(id o, Class c) { return o && [o isKindOfClass:c]; }
static NSString *str(NSDictionary *d, NSString *k) { id v = d[k]; return isa(v, [NSString class]) ? v : nil; }

/* the catalogue entry names a reference file proves: first field of each non-# line */
static NSSet *reference_entries(NSString *path) {
    NSString *text = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:NULL];
    if (!text) return nil;
    NSMutableSet *s = [NSMutableSet set];
    for (NSString *line in [text componentsSeparatedByString:@"\n"]) {
        if ([line hasPrefix:@"#"] || ![line length]) continue;
        [s addObject:[[line componentsSeparatedByString:@" "] objectAtIndex:0]];
    }
    return s;
}

static id read_json(NSString *path, NSString *label) {
    NSData *data = [NSData dataWithContentsOfFile:path];
    id o = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
    if (!isa(o, [NSDictionary class])) { bad(label, @"not valid JSON"); return nil; }
    if (![o[@"schema"] isEqual:@1]) { bad(label, @"schema is not 1"); return nil; }
    return o;
}

/* the manifest, as id -> fix; nil if unusable */
static NSDictionary *read_manifest(NSString *dir, NSString *refpath, NSSet *ref) {
    NSDictionary *m = read_json([dir stringByAppendingPathComponent:@"fixes.json"], @"fixes.json");
    if (!m) return nil;
    NSMutableDictionary *byid = [NSMutableDictionary dictionary];
    if (!isa(m[@"fixes"], [NSArray class])) { bad(@"fixes.json", @"no fixes array"); return nil; }
    for (id f in m[@"fixes"]) {
        NSString *fid = isa(f, [NSDictionary class]) ? str(f, @"id") : nil;
        if (!fid) { bad(@"fixes.json", @"a fix without an id"); continue; }
        if (byid[fid]) bad(@"fixes.json", [NSString stringWithFormat:@"%@: listed twice", fid]);
        byid[fid] = f;
        NSString *scope = str(f, @"scope");
        BOOL sys = [scope isEqual:@"system"];
        if (![scope isEqual:@"general"] && ![scope isEqual:@"app"] && !sys)
            bad(@"fixes.json", [NSString stringWithFormat:@"%@: scope is not general, app or system", fid]);
        /* a system fix: every process the payload loads into gets it, proven or not;
           the system's look, not an app's adoption, so no finding and no record */
        if (sys && isa(f[@"kinds"], [NSArray class]) && [f[@"kinds"] count])
            bad(@"fixes.json", [NSString stringWithFormat:@"%@: a system fix covers no finding kinds", fid]);
        if (sys && isa(f[@"params"], [NSArray class]) && [f[@"params"] count])
            bad(@"fixes.json", [NSString stringWithFormat:@"%@: a system fix takes no params", fid]);
        if (f[@"off"] && ![f[@"off"] isEqual:@YES])
            bad(@"fixes.json", [NSString stringWithFormat:@"%@: off is not true", fid]);
        if (!str(f, @"module")) bad(@"fixes.json", [NSString stringWithFormat:@"%@: no module", fid]);
        if (!isa(f[@"params"], [NSArray class])) bad(@"fixes.json", [NSString stringWithFormat:@"%@: no params array", fid]);
        if (!isa(f[@"kinds"], [NSArray class])) bad(@"fixes.json", [NSString stringWithFormat:@"%@: no kinds array", fid]);
        else for (id k in f[@"kinds"])
            if (![kinds() containsObject:k]) bad(@"fixes.json", [NSString stringWithFormat:@"%@: unknown kind %@", fid, k]);
        if (!isa(f[@"catalogue"], [NSArray class])) bad(@"fixes.json", [NSString stringWithFormat:@"%@: no catalogue array", fid]);
        else for (id e in f[@"catalogue"]) {
            if (ref && ![ref containsObject:e])
                bad(@"fixes.json", [NSString stringWithFormat:@"%@: catalogue entry %@ not in %@", fid, e, refpath]);
            /* a fix.<role> entry drives a fixed white getter through the fixed-getter
               fix (gates/catalogue.m): it proves that fix and no other */
            if (isa(e, [NSString class]) && [e hasPrefix:@"fix."] && ![fid isEqual:@"dm.appviews.fixed-getter.v1"])
                bad(@"fixes.json", [NSString stringWithFormat:@"%@ cites %@, which proves only dm.appviews.fixed-getter.v1", fid, e]);
            /* the system's own entries (VM only, ours only) prove system fixes, and only those */
            BOOL sysentry = isa(e, [NSString class]) && ([e hasPrefix:@"menubar."] || [e hasPrefix:@"statusitems."] || [e hasPrefix:@"dock."]);
            if (sysentry && !sys)
                bad(@"fixes.json", [NSString stringWithFormat:@"%@ cites %@, which proves only system fixes", fid, e]);
            if (sys && !sysentry)
                bad(@"fixes.json", [NSString stringWithFormat:@"%@ cites %@; a system fix cites only menubar.*, statusitems.*, dock.*", fid, e]);
        }
    }
    return byid;
}

/* The driven bar (gates/README.md, "The apps reference"): Mojave's own scores
   for the corpus apps, a margin over them, and a ceiling for a state Mojave
   has no score for. Read once; without one, nothing can be proven. */
static NSDictionary *g_apps_ref;   /* "<app> <state>" -> { metric: NSNumber } */
static NSDictionary *g_ceiling;
static double g_margin, g_noise;
static NSArray *bar_metrics(void) { return @[ @"light_area", @"low_contrast_text" ]; }
static NSDictionary *metrics_of(NSArray *words) {   /* k=v words */
    NSMutableDictionary *m = [NSMutableDictionary dictionary];
    for (NSString *w in words) {
        NSArray *kv = [w componentsSeparatedByString:@"="];
        if ([kv count] == 2) m[kv[0]] = @([kv[1] doubleValue]);
    }
    return m;
}
static int have_margin, have_noise;
/* a reference's rows, and the bar's margin, noise and ceiling lines, from either file */
static int read_apps_lines(NSString *path, NSMutableDictionary *rows) {
    NSString *text = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:NULL];
    if (!text) {
        printf("RECORDS: %s: cannot read\n", [path UTF8String]);
        if (rows && ![[NSFileManager defaultManager] fileExistsAtPath:path])
            printf("RECORDS: regenerate: sh gates/native.sh, on a 10.14.6 VM (reference/ARTIFACTS.md)\n");
        return 0;
    }
    for (NSString *l in [text componentsSeparatedByString:@"\n"]) {
        NSArray *w = [[l stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]]
                      componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if (![w count] || ![w[0] length] || [w[0] hasPrefix:@"#"]) continue;
        if ([w[0] isEqual:@"margin"] && [w count] == 2) { g_margin = [w[1] doubleValue]; have_margin = 1; }
        else if ([w[0] isEqual:@"noise"] && [w count] == 2) { g_noise = [w[1] doubleValue]; have_noise = 1; }
        else if ([w[0] isEqual:@"ceiling"]) g_ceiling = [metrics_of([w subarrayWithRange:NSMakeRange(1, [w count] - 1)]) retain];
        else if (rows && [w count] >= 3) rows[[NSString stringWithFormat:@"%@ %@", w[0], w[1]]] = metrics_of([w subarrayWithRange:NSMakeRange(2, [w count] - 2)]);
    }
    return 1;
}
static int read_apps_reference(NSString *path, NSString *bars) {
    NSMutableDictionary *rows = [NSMutableDictionary dictionary];
    if (!read_apps_lines(path, rows)) return 0;
    if (bars && !read_apps_lines(bars, nil)) return 0;
    if (bars) path = bars;
    int ok = 1;
    if (!have_margin) { printf("RECORDS: %s: no margin line\n", [path UTF8String]); ok = 0; }
    if (!have_noise) { printf("RECORDS: %s: no noise line\n", [path UTF8String]); ok = 0; }
    if (!g_ceiling) { printf("RECORDS: %s: no ceiling line\n", [path UTF8String]); ok = 0; }
    else for (NSString *m in bar_metrics())
        if (!g_ceiling[m]) { printf("RECORDS: %s: the ceiling has no %s\n", [path UTF8String], [m UTF8String]); ok = 0; }
    g_apps_ref = [rows retain];
    return ok;
}
static NSString *g_corpus;   /* --expect-apps: ties a driven scenario to its app */
/* the bundle id a scenario drives: generic-<id>, or <corpus>/<scenario>.corpus's app line */
static NSString *scenario_app(NSString *scenario, NSString *label) {
    if ([scenario hasPrefix:@"generic-"]) return [scenario substringFromIndex:8];
    if (!g_corpus) {
        bad(label, [NSString stringWithFormat:@"driven scenario %@: no corpus dir to tie it to this app (--expect-apps)", scenario]);
        return nil;
    }
    NSString *text = [NSString stringWithContentsOfFile:[g_corpus stringByAppendingPathComponent:[scenario stringByAppendingPathExtension:@"corpus"]]
                                               encoding:NSUTF8StringEncoding error:NULL];
    for (NSString *line in [text componentsSeparatedByString:@"\n"])
        if ([line hasPrefix:@"app "])
            return [[line substringFromIndex:4] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    bad(label, [NSString stringWithFormat:@"driven scenario %@ is not a corpus app", scenario]);
    return nil;
}
static void check_bar(NSDictionary *r, NSString *label) {
    if (!g_apps_ref) { bad(label, @"proven, but there is no apps reference to hold it to (needs Mojave; regenerate: sh gates/native.sh, reference/ARTIFACTS.md)"); return; }
    NSDictionary *d = isa(r[@"driven"], [NSDictionary class]) ? r[@"driven"] : nil;
    NSString *scenario = d ? str(d, @"scenario") : nil;
    NSDictionary *scores = d && isa(d[@"scores"], [NSDictionary class]) ? d[@"scores"] : nil;
    if (!scenario || ![scores count]) { bad(label, @"proven without a driven run"); return; }
    NSString *drives = scenario_app(scenario, label), *bid = str(r, @"bundle_id");
    if (drives && ![drives isEqual:bid])
        bad(label, [NSString stringWithFormat:@"driven scenario %@ drives %@, not this app", scenario, drives]);
    /* every state Mojave scored for this scenario, not only the ones the record chose */
    NSString *pre = [scenario stringByAppendingString:@" "];
    for (NSString *k in [[g_apps_ref allKeys] sortedArrayUsingSelector:@selector(compare:)])
        if ([k hasPrefix:pre] && !scores[[k substringFromIndex:[pre length]]])
            bad(label, [NSString stringWithFormat:@"driven has no score for %@, which the apps reference has", [k substringFromIndex:[pre length]]]);
    for (NSString *state in [[scores allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
        NSDictionary *s = isa(scores[state], [NSDictionary class]) ? scores[state] : nil;
        if (!s) { bad(label, [NSString stringWithFormat:@"driven %@: not an object", state]); continue; }
        /* crash exactly 0; restore and switch within the noise: live windows
           are never identical between two captures */
        for (NSString *m in @[ @"crash", @"restore", @"switch" ]) {
            double v = isa(s[m], [NSNumber class]) ? [s[m] doubleValue] : -1;
            if (v < 0) bad(label, [NSString stringWithFormat:@"driven %@: no %@", state, m]);
            else if ([m isEqual:@"crash"]) { if (v != 0) bad(label, [NSString stringWithFormat:@"driven %@ crash %g", state, v]); }
            else if (v > g_noise + 1e-9)
                bad(label, [NSString stringWithFormat:@"driven %@ %@ %.4f over the noise %.4f", state, m, v, g_noise]);
        }
        NSDictionary *ref = g_apps_ref[[NSString stringWithFormat:@"%@ %@", scenario, state]];
        for (NSString *m in bar_metrics()) {
            if (!isa(s[m], [NSNumber class])) { bad(label, [NSString stringWithFormat:@"driven %@: no %@", state, m]); continue; }
            double v = [s[m] doubleValue];
            if (ref[m]) {
                double b = [ref[m] doubleValue] + g_margin;
                if (v > b + 1e-9) bad(label, [NSString stringWithFormat:@"driven %@ %@ %.4f over the bar %.4f", state, m, v, b]);
            } else if (v > [g_ceiling[m] doubleValue] + 1e-9)
                bad(label, [NSString stringWithFormat:@"driven %@ %@ %.4f over the ceiling %.4f", state, m, v, [g_ceiling[m] doubleValue]]);
        }
    }
}

static void check_record(NSString *path, NSString *label, NSDictionary *fixes) {
    NSDictionary *r = read_json(path, label);
    if (!r) return;
    NSString *bid = str(r, @"bundle_id");
    if (!bid) { bad(label, @"no bundle_id"); return; }
    if (![[[path lastPathComponent] stringByDeletingPathExtension] isEqual:bid])
        bad(label, [NSString stringWithFormat:@"file name does not match bundle_id %@", bid]);
    if ([bid isEqual:@"off"] || [bid isEqual:@"proven"])   /* fixes.plist's own top-level keys */
        bad(label, [NSString stringWithFormat:@"%@ is reserved", bid]);
    NSString *kind = str(r, @"kind"), *verdict = str(r, @"verdict");
    if (![kind isEqual:@"app"] && ![kind isEqual:@"helper"]) bad(label, @"kind is not app or helper");
    if (![verdict isEqual:@"proven"] && ![verdict isEqual:@"unproven"]) bad(label, @"verdict is not proven or unproven");
    if (!str(r, @"name")) bad(label, @"no name");
    if (!str(r, @"date")) bad(label, @"no date");

    id fx = r[@"fixes"];
    if (!isa(fx, [NSDictionary class])) bad(label, @"no fixes object");
    else for (NSString *fid in fx) {
        NSDictionary *fix = fixes[fid];
        if (!fix) { bad(label, [NSString stringWithFormat:@"unknown fix %@", fid]); continue; }
        if ([str(fix, @"scope") isEqual:@"system"]) {
            bad(label, [NSString stringWithFormat:@"%@ is a system fix: no record lists it", fid]);
            continue;
        }
        id rows = fx[fid];
        if (!isa(rows, [NSArray class])) { bad(label, [NSString stringWithFormat:@"%@: rows are not an array", fid]); continue; }
        if ([rows count] > DS_FIX_ROWS)
            bad(label, [NSString stringWithFormat:@"%@: %lu rows, at most %d", fid, (unsigned long)[rows count], DS_FIX_ROWS]);
        /* a fix whose catalogue proves roles (fix.<role>) takes only those roles */
        NSMutableSet *proved = [NSMutableSet set];
        for (id e in isa(fix[@"catalogue"], [NSArray class]) ? fix[@"catalogue"] : @[])
            if (isa(e, [NSString class]) && [e hasPrefix:@"fix."]) [proved addObject:[e substringFromIndex:4]];
        NSUInteger n = 0;
        for (id row in rows) {
            n++;
            if (!isa(row, [NSDictionary class])) { bad(label, [NSString stringWithFormat:@"%@ row %lu: not an object", fid, (unsigned long)n]); continue; }
            NSUInteger same = [rows indexOfObject:row];
            if (same + 1 < n)
                bad(label, [NSString stringWithFormat:@"%@ row %lu: the same as row %lu", fid, (unsigned long)n, (unsigned long)same + 1]);
            for (NSString *k in fix[@"params"])
                if (!row[k]) bad(label, [NSString stringWithFormat:@"%@ row %lu: no %@", fid, (unsigned long)n, k]);
            if ([proved count] && isa(row[@"role"], [NSString class]) && [roles() containsObject:row[@"role"]]
                && ![proved containsObject:row[@"role"]])
                bad(label, [NSString stringWithFormat:@"%@ row %lu: role %@, which its catalogue doesn't prove (no fix.%@)",
                            fid, (unsigned long)n, row[@"role"], row[@"role"]]);
            for (NSString *k in row) {
                if (![fix[@"params"] containsObject:k])
                    bad(label, [NSString stringWithFormat:@"%@ row %lu: unknown key %@", fid, (unsigned long)n, k]);
                else if (!isa(row[k], [NSString class]))
                    bad(label, [NSString stringWithFormat:@"%@ row %lu: %@ is not a string", fid, (unsigned long)n, k]);
                else if ([k isEqual:@"role"] && ![roles() containsObject:row[k]])
                    bad(label, [NSString stringWithFormat:@"%@ row %lu: unknown role %@", fid, (unsigned long)n, row[k]]);
            }
        }
    }

    id findings = r[@"findings"];
    NSString *blocker = nil;
    if (!isa(findings, [NSArray class])) bad(label, @"no findings array");
    else for (id f in findings) {
        NSString *fid = isa(f, [NSDictionary class]) ? str(f, @"id") : nil, *v = fid ? str(f, @"verdict") : nil;
        if (!fid) { bad(label, @"a finding without an id"); continue; }
        if (![kinds() containsObject:str(f, @"kind") ?: @""])
            bad(label, [NSString stringWithFormat:@"finding %@: unknown kind %@", fid, str(f, @"kind")]);
        if (![verdicts() containsObject:v ?: @""]) { bad(label, [NSString stringWithFormat:@"finding %@: unknown verdict %@", fid, v]); continue; }
        if (blocking(v) && !blocker) blocker = fid;
        if ([v isEqual:@"EXCEPTED"] && ![str(f, @"reason") length])
            bad(label, [NSString stringWithFormat:@"finding %@: EXCEPTED without a reason", fid]);
        if ([v isEqual:@"COVERED"]) {
            NSString *by = str(f, @"fix");
            NSDictionary *fix = by ? fixes[by] : nil;
            if (!fix) bad(label, [NSString stringWithFormat:@"finding %@: COVERED by unknown fix %@", fid, by]);
            else if (![fix[@"catalogue"] count])
                bad(label, [NSString stringWithFormat:@"finding %@: COVERED by %@, which no catalogue entry proves", fid, by]);
        }
    }

    if ([verdict isEqual:@"proven"]) {
        if (!isa(r[@"analyzer"], [NSDictionary class])) bad(label, @"proven without an analyzer report");
        else if (![str(r[@"analyzer"], @"report_sha256") length]) bad(label, @"proven without an analyzer report digest");
        if (blocker) bad(label, [NSString stringWithFormat:@"proven with blocking finding %@", blocker]);
        check_bar(r, label);
    }
}

/* every `app <bundle-id>` line of every *.corpus in corpus has a record in dir/apps */
static void expect_apps(NSString *dir, NSString *corpus) {
    NSArray *files = [[[NSFileManager defaultManager] contentsOfDirectoryAtPath:corpus error:NULL]
                      sortedArrayUsingSelector:@selector(compare:)];
    if (!files) { printf("RECORDS: %s: cannot read\n", [corpus UTF8String]); g_bad = 1; return; }
    for (NSString *f in files) {
        if (![[f pathExtension] isEqual:@"corpus"]) continue;
        NSString *text = [NSString stringWithContentsOfFile:[corpus stringByAppendingPathComponent:f] encoding:NSUTF8StringEncoding error:NULL];
        for (NSString *line in [text componentsSeparatedByString:@"\n"]) {
            if (![line hasPrefix:@"app "]) continue;
            NSString *bid = [[line substringFromIndex:4] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
            NSString *rec = [[dir stringByAppendingPathComponent:@"apps"] stringByAppendingPathComponent:[bid stringByAppendingPathExtension:@"json"]];
            if (![[NSFileManager defaultManager] fileExistsAtPath:rec]) {
                printf("RECORDS: no record for %s (%s)\n", [bid UTF8String], [f UTF8String]);
                g_bad = 1;
            }
        }
    }
}

static NSString *g_bars;   /* --apps-bars */
static int cmd_check(NSString *dir, NSString *refpath, NSString *corpus, NSString *appsref) {
    g_corpus = corpus;
    if (appsref && !read_apps_reference(appsref, g_bars)) { printf("RECORDS FAIL\n"); return 1; }
    NSSet *ref = nil;
    if ([refpath isEqual:@"-"] || ![[NSFileManager defaultManager] fileExistsAtPath:refpath])
        printf("RECORDS: no catalogue reference (%s): catalogue entries not checked; regenerate: sh gates/reference.sh, on macOS 10.14+ (reference/ARTIFACTS.md)\n", [refpath UTF8String]);
    else if (!(ref = reference_entries(refpath))) { printf("RECORDS: %s: cannot read\nRECORDS FAIL\n", [refpath UTF8String]); return 1; }
    NSDictionary *fixes = read_manifest(dir, refpath, ref);
    NSString *apps = [dir stringByAppendingPathComponent:@"apps"];
    NSArray *names = [[[NSFileManager defaultManager] contentsOfDirectoryAtPath:apps error:NULL]
                      sortedArrayUsingSelector:@selector(compare:)];
    if (fixes) for (NSString *n in names) {
        if (![[n pathExtension] isEqual:@"json"]) continue;
        check_record([apps stringByAppendingPathComponent:n], [@"apps" stringByAppendingPathComponent:n], fixes);
    }
    if (corpus) expect_apps(dir, corpus);
    printf("%s\n", g_bad ? "RECORDS FAIL" : "RECORDS OK");
    return g_bad;
}

/* the records in <dir>/apps that parse, as path -> object, in name order */
static NSArray *record_paths(NSString *dir) {
    NSString *apps = [dir stringByAppendingPathComponent:@"apps"];
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *n in [[[NSFileManager defaultManager] contentsOfDirectoryAtPath:apps error:NULL]
                         sortedArrayUsingSelector:@selector(compare:)])
        if ([[n pathExtension] isEqual:@"json"]) [out addObject:[apps stringByAppendingPathComponent:n]];
    return out;
}
static NSDictionary *parse(NSString *path) {
    NSData *data = [NSData dataWithContentsOfFile:path];
    id o = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
    return isa(o, [NSDictionary class]) ? o : nil;
}

static int cmd_params(NSString *dir, NSString *out) {
    NSMutableDictionary *all = [NSMutableDictionary dictionary];
    for (NSString *p in record_paths(dir)) {
        NSDictionary *r = parse(p);
        NSString *bid = r ? str(r, @"bundle_id") : nil;
        if (!bid || !isa(r[@"fixes"], [NSDictionary class])) {
            fprintf(stderr, "records: %s: not a usable record (run records check)\n", [p UTF8String]);
            return 1;
        }
        if ([r[@"fixes"] count]) all[bid] = r[@"fixes"];
    }
    /* the fixes switched off, for every process (proof/CONTRACT.md, "fixes.plist") */
    NSDictionary *m = parse([dir stringByAppendingPathComponent:@"fixes.json"]);
    NSMutableArray *off = [NSMutableArray array];
    for (id f in isa(m[@"fixes"], [NSArray class]) ? m[@"fixes"] : @[])
        if (isa(f, [NSDictionary class]) && [f[@"off"] isEqual:@YES] && str(f, @"id")) [off addObject:str(f, @"id")];
    if ([off count]) all[@"off"] = [off sortedArrayUsingSelector:@selector(compare:)];
    if (![all writeToFile:out atomically:YES]) { fprintf(stderr, "records: cannot write %s\n", [out UTF8String]); return 1; }
    return 0;
}

/* only from a tree records check passes (its report goes to stderr): a
   record that says proven but fails the gate never reaches the allow list */
static int cmd_allow(NSString *dir, NSString *refpath, NSString *corpus, NSString *appsref) {
    fflush(stdout);
    int out = dup(1);
    dup2(2, 1);
    int st = cmd_check(dir, refpath, corpus, appsref);
    fflush(stdout);
    dup2(out, 1);
    close(out);
    if (st) return 1;
    NSMutableArray *ids = [NSMutableArray array];
    for (NSString *p in record_paths(dir)) {
        NSDictionary *r = parse(p);
        if (r && [str(r, @"verdict") isEqual:@"proven"] && str(r, @"bundle_id")) [ids addObject:str(r, @"bundle_id")];
    }
    for (NSString *b in [ids sortedArrayUsingSelector:@selector(compare:)]) printf("allow: %s\n", [b UTF8String]);
    return 0;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc >= 4 && argc % 2 == 0 && (!strcmp(argv[1], "check") || !strcmp(argv[1], "allow"))) {
            NSString *corpus = nil, *appsref = nil;
            int ok = 1;
            for (int i = 4; i < argc; i += 2) {
                if (!strcmp(argv[i], "--expect-apps")) corpus = [NSString stringWithUTF8String:argv[i + 1]];
                else if (!strcmp(argv[i], "--apps-reference")) appsref = [NSString stringWithUTF8String:argv[i + 1]];
                else if (!strcmp(argv[i], "--apps-bars")) g_bars = [NSString stringWithUTF8String:argv[i + 1]];
                else ok = 0;
            }
            NSString *dir = [NSString stringWithUTF8String:argv[2]], *ref = [NSString stringWithUTF8String:argv[3]];
            if (ok) return !strcmp(argv[1], "check") ? cmd_check(dir, ref, corpus, appsref) : cmd_allow(dir, ref, corpus, appsref);
        }
        if (argc == 4 && !strcmp(argv[1], "params"))
            return cmd_params([NSString stringWithUTF8String:argv[2]], [NSString stringWithUTF8String:argv[3]]);
        fprintf(stderr, "usage: records check <proof-dir> <reference-file>|- [--expect-apps <corpus-dir>] [--apps-reference <apps-ref> [--apps-bars <bars>]] | params <proof-dir> <out.plist> | allow <proof-dir> <reference-file> [the same options as check]\n");
        return 2;
    }
}

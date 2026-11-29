/* proof/records: checks the proof records and the fix manifest (proof/CONTRACT.md).
     records check <proof-dir> <reference-file>
     records params <proof-dir> <out.plist>   every record's fix rows, by bundle id (XML plist)
     records allow <proof-dir>                "allow: <bundle_id>" for each proven record, sorted
   MRC, Foundation, 10.9 APIs: builds on the host and on the 10.9 VM. */
#import <Foundation/Foundation.h>
#include <stdio.h>
#include <string.h>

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
        if (![scope isEqual:@"general"] && ![scope isEqual:@"app"])
            bad(@"fixes.json", [NSString stringWithFormat:@"%@: scope is not general or app", fid]);
        if (!str(f, @"module")) bad(@"fixes.json", [NSString stringWithFormat:@"%@: no module", fid]);
        if (!isa(f[@"params"], [NSArray class])) bad(@"fixes.json", [NSString stringWithFormat:@"%@: no params array", fid]);
        if (!isa(f[@"kinds"], [NSArray class])) bad(@"fixes.json", [NSString stringWithFormat:@"%@: no kinds array", fid]);
        else for (id k in f[@"kinds"])
            if (![kinds() containsObject:k]) bad(@"fixes.json", [NSString stringWithFormat:@"%@: unknown kind %@", fid, k]);
        if (!isa(f[@"catalogue"], [NSArray class])) bad(@"fixes.json", [NSString stringWithFormat:@"%@: no catalogue array", fid]);
        else for (id e in f[@"catalogue"]) {
            if (![ref containsObject:e])
                bad(@"fixes.json", [NSString stringWithFormat:@"%@: catalogue entry %@ not in %@", fid, e, refpath]);
            /* a fix.<role> entry drives a fixed white getter through the fixed-getter
               fix (gates/catalogue.m): it proves that fix and no other */
            if (isa(e, [NSString class]) && [e hasPrefix:@"fix."] && ![fid isEqual:@"dm.appviews.fixed-getter.v1"])
                bad(@"fixes.json", [NSString stringWithFormat:@"%@ cites %@, which proves only dm.appviews.fixed-getter.v1", fid, e]);
        }
    }
    return byid;
}

static void check_record(NSString *path, NSString *label, NSDictionary *fixes) {
    NSDictionary *r = read_json(path, label);
    if (!r) return;
    NSString *bid = str(r, @"bundle_id");
    if (!bid) { bad(label, @"no bundle_id"); return; }
    if (![[[path lastPathComponent] stringByDeletingPathExtension] isEqual:bid])
        bad(label, [NSString stringWithFormat:@"file name does not match bundle_id %@", bid]);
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

static int cmd_check(NSString *dir, NSString *refpath, NSString *corpus) {
    NSSet *ref = reference_entries(refpath);
    if (!ref) { printf("RECORDS: %s: cannot read\nRECORDS FAIL\n", [refpath UTF8String]); return 1; }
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
    if (![all writeToFile:out atomically:YES]) { fprintf(stderr, "records: cannot write %s\n", [out UTF8String]); return 1; }
    return 0;
}

static int cmd_allow(NSString *dir) {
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
        if (argc == 4 && !strcmp(argv[1], "check"))
            return cmd_check([NSString stringWithUTF8String:argv[2]], [NSString stringWithUTF8String:argv[3]], nil);
        if (argc == 6 && !strcmp(argv[1], "check") && !strcmp(argv[4], "--expect-apps"))
            return cmd_check([NSString stringWithUTF8String:argv[2]], [NSString stringWithUTF8String:argv[3]],
                             [NSString stringWithUTF8String:argv[5]]);
        if (argc == 4 && !strcmp(argv[1], "params"))
            return cmd_params([NSString stringWithUTF8String:argv[2]], [NSString stringWithUTF8String:argv[3]]);
        if (argc == 3 && !strcmp(argv[1], "allow")) return cmd_allow([NSString stringWithUTF8String:argv[2]]);
        fprintf(stderr, "usage: records check <proof-dir> <reference-file> [--expect-apps <corpus-dir>] | params <proof-dir> <out.plist> | allow <proof-dir>\n");
        return 2;
    }
}

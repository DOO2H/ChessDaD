#ifdef __APPLE__
#include <roothide.h>
#endif
#import "CDAppProfile.h"
#import "CDLogger.h"
#import <sys/stat.h>
#import <unistd.h>

using namespace chessdad;

static NSString *CDProfileDir(NSString *jbRoot) {
    if (jbRoot.length) return [jbRoot stringByAppendingPathComponent:@"var/mobile/Library/ChessDaD/diag"];
#ifdef __APPLE__
    return jbroot(@"/var/mobile/Library/ChessDaD/diag");
#else
    return @"/tmp/chessdad-log-fallback/var/mobile/Library/ChessDaD/diag";
#endif
}

static NSString *CDProfileSanitize(NSString *bid) {
    NSMutableString *o = [NSMutableString string];
    NSString *s = bid.length ? bid : @"unknown";
    for (NSUInteger i = 0; i < s.length && i < 200; i++) {
        unichar c = [s characterAtIndex:i];
        BOOL ok = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '.' || c == '-' || c == '_';
        [o appendFormat:@"%C", ok ? c : (unichar)'_'];
    }
    return o;
}

static NSString *CDProfilePath(NSString *jbRoot, NSString *bid) {
    return [CDProfileDir(jbRoot) stringByAppendingPathComponent:[NSString stringWithFormat:@"profile-%@.plist", CDProfileSanitize(bid)]];
}

static NSMutableDictionary *CDLoadProfile(NSString *jbRoot, NSString *bid, BOOL visionOnly) {
    NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:CDProfilePath(jbRoot, bid)];
    NSMutableDictionary *m = d ? [d mutableCopy] : [NSMutableDictionary dictionary];
    if (![[m objectForKey:@"strategy"] isKindOfClass:[NSString class]]) {
        [m setObject:[NSString stringWithUTF8String:strategyName(defaultStrategy(visionOnly))] forKey:@"strategy"];
    }
    if (![[m objectForKey:@"history"] isKindOfClass:[NSArray class]]) [m setObject:@[] forKey:@"history"];
    [m setObject:bid ?: @"unknown" forKey:@"bundleID"];
    [m setObject:@(visionOnly) forKey:@"visionOnly"];
    return m;
}

static void CDSaveProfile(NSString *jbRoot, NSString *bid, NSDictionary *m) {
    NSString *dir = CDProfileDir(jbRoot);
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
    chmod(dir.fileSystemRepresentation, 0777);
    NSString *path = CDProfilePath(jbRoot, bid);
    if ([m writeToFile:path atomically:YES]) chmod(path.fileSystemRepresentation, 0666);
}

static void CDAddHistory(NSMutableDictionary *m, NSString *line) {
    NSMutableArray *h = [[m objectForKey:@"history"] mutableCopy] ?: [NSMutableArray array];
    NSDateFormatter *fmt = [[NSDateFormatter alloc] init];
    fmt.dateFormat = @"yyyy-MM-dd HH:mm:ss";
    [h addObject:[NSString stringWithFormat:@"[%@] %@", [fmt stringFromDate:[NSDate date]], line]];
    while (h.count > 30) [h removeObjectAtIndex:0];
    [m setObject:h forKey:@"history"];
}

static Strategy CDCurrent(NSDictionary *m, BOOL visionOnly) {
    Strategy s = strategyFromName([[m objectForKey:@"strategy"] UTF8String] ?: "", defaultStrategy(visionOnly));
    // A vision-only host must never run native reflection.
    if (visionOnly && s == Strategy::NativeReflection) s = Strategy::WindowSnapshot;
    if (s == Strategy::Disabled) s = Strategy::ManualTap;
    return s;
}

@implementation CDAppProfile

+ (Strategy)strategyForBundleID:(NSString *)bundleID visionOnly:(BOOL)visionOnly {
    return [self strategyForBundleID:bundleID visionOnly:visionOnly jailbreakRoot:nil];
}

+ (Strategy)strategyForBundleID:(NSString *)bundleID visionOnly:(BOOL)visionOnly jailbreakRoot:(NSString *)jbRoot {
    @try {
        NSMutableDictionary *m = CDLoadProfile(jbRoot, bundleID, visionOnly);
        // v1.0.10: the v1.0.9 demotions (Chrome ended at disabled) were caused by a vision stack
        // overflow, not by the capture strategy. Reset every profile once so each app starts
        // again from its default strategy (window-snapshot for browsers).
        if ([[m objectForKey:@"schema"] intValue] < 1012) {
            NSString *prev = [m objectForKey:@"strategy"] ?: @"?";
            Strategy def = defaultStrategy(visionOnly);
            [m setObject:prev forKey:@"schema-prev"];
            [m setObject:[NSString stringWithUTF8String:strategyName(def)] forKey:@"strategy"];
            [m setObject:@0 forKey:@"failStreak"];
            [m setObject:@0 forKey:@"insistStreak"];
            [m setObject:[NSNumber numberWithBool:NO] forKey:@"windowSnapshotCrashed"];
            [m setObject:[NSNumber numberWithBool:NO] forKey:@"webSnapshotCrashed"];
            [m setObject:@1012 forKey:@"schema"];
            CDAddHistory(m, [NSString stringWithFormat:@"UPGRADE 1.0.12: reset strategy %@ -> %s (unrestricted profile recovery)", prev, strategyName(def)]);
            CDSaveProfile(jbRoot, bundleID, m);
            CDLog(@"HEAL", @"UPGRADE 1.0.12: %@ strategy reset %@ -> %s", bundleID, prev, strategyName(def));
            [CDLogger resetSafeModeForBundleID:bundleID];
        }
        // v1.0.13: 1.0.12 forced window-snapshot again and a few "no board" taps dropped the
        // app to screen-only-manual, which then cleared hints. Do not repeat that reset.
        if ([[m objectForKey:@"schema"] intValue] < 1013) {
            Strategy cur = CDCurrent(m, visionOnly);
            BOOL noBoard = NO;
            for (id item in [m objectForKey:@"history"]) {
                if ([item isKindOfClass:[NSString class]] && [(NSString *)item containsString:@"no board"]) {
                    noBoard = YES;
                    break;
                }
            }
            BOOL webCrashed = [[m objectForKey:@"webSnapshotCrashed"] boolValue];
            if (cur == Strategy::ManualTap && noBoard && !webCrashed) {
                BOOL windowCrashed = [[m objectForKey:@"windowSnapshotCrashed"] boolValue];
                Strategy back = (!visionOnly && !windowCrashed) ? Strategy::WindowSnapshot : Strategy::WebViewSnapshot;
                [m setObject:[NSString stringWithUTF8String:strategyName(back)] forKey:@"strategy"];
                [m setObject:@0 forKey:@"failStreak"];
                [m setObject:@0 forKey:@"insistStreak"];
                CDAddHistory(m, [NSString stringWithFormat:@"UPGRADE 1.0.13: no-board demotion is not fatal, %s -> %s",
                                  strategyName(cur), strategyName(back)]);
                CDLog(@"HEAL", @"UPGRADE 1.0.13: %@ leaving screen-only-manual -> %s", bundleID, strategyName(back));
            } else {
                CDAddHistory(m, @"UPGRADE 1.0.13: keep strategy; no-board failures no longer demote");
            }
            [m setObject:@1013 forKey:@"schema"];
            CDSaveProfile(jbRoot, bundleID, m);
        }
        // v1.0.14: a crash after the board was found (vision/overlay/engine) is shared by
        // every capture strategy. 1.0.13 still demoted that to screen-only-manual, which
        // stopped the timer so the arrows froze on the last move.
        if ([[m objectForKey:@"schema"] intValue] < 1014) {
            Strategy cur = CDCurrent(m, visionOnly);
            BOOL sharedCrash = NO;
            for (id item in [m objectForKey:@"history"]) {
                if (![item isKindOfClass:[NSString class]]) continue;
                NSString *line = (NSString *)item;
                if ([line containsString:@"capture.vision.detect"] ||
                    [line containsString:@"capture.overlay.draw"] ||
                    [line containsString:@"capture.result.dispatch"]) {
                    sharedCrash = YES;
                    break;
                }
            }
            BOOL windowCrashed = [[m objectForKey:@"windowSnapshotCrashed"] boolValue];
            if (cur == Strategy::ManualTap && sharedCrash && !windowCrashed) {
                Strategy back = defaultStrategy(visionOnly);
                [m setObject:[NSString stringWithUTF8String:strategyName(back)] forKey:@"strategy"];
                [m setObject:@0 forKey:@"failStreak"];
                [m setObject:@0 forKey:@"insistStreak"];
                CDAddHistory(m, [NSString stringWithFormat:@"UPGRADE 1.0.14: vision/overlay crash is not a capture failure, screen-only-manual -> %s", strategyName(back)]);
                CDLog(@"HEAL", @"UPGRADE 1.0.14: %@ leaving screen-only-manual -> %s", bundleID, strategyName(back));
            } else {
                CDAddHistory(m, @"UPGRADE 1.0.14: shared-stage crashes no longer demote");
            }
            [m setObject:@1014 forKey:@"schema"];
            CDSaveProfile(jbRoot, bundleID, m);
        }
        Strategy s = CDCurrent(m, visionOnly);
        if (![[NSString stringWithUTF8String:strategyName(s)] isEqualToString:[m objectForKey:@"strategy"]]) {
            [m setObject:[NSString stringWithUTF8String:strategyName(s)] forKey:@"strategy"];
            CDSaveProfile(jbRoot, bundleID, m);
        } else if (![[NSFileManager defaultManager] fileExistsAtPath:CDProfilePath(jbRoot, bundleID)]) {
            CDSaveProfile(jbRoot, bundleID, m);
        }
        return s;
    } @catch (NSException *e) {
        return defaultStrategy(visionOnly);
    }
}

+ (Strategy)healCrashForBundleID:(NSString *)bundleID stage:(NSString *)stage visionOnly:(BOOL)visionOnly {
    @try {
        NSMutableDictionary *m = CDLoadProfile(nil, bundleID, visionOnly);
        Strategy cur = CDCurrent(m, visionOnly);
        NSString *st = stage.length ? stage : @"unknown";
        Strategy next = nextStrategy(cur, st.UTF8String ?: "", visionOnly);
        if (next == cur) {
            NSString *line = [NSString stringWithFormat:@"AUTO-HEAL: %@ crashed at %@ with %s; shared stage, keeping strategy",
                              bundleID, st, strategyName(cur)];
            CDAddHistory(m, line);
            CDSaveProfile(nil, bundleID, m);
            CDLog(@"HEAL", @"%@", line);
            return cur;
        }
        if ([st hasPrefix:@"capture.snapshot"] && ![st hasPrefix:@"capture.snapshot.web"] &&
            (cur == Strategy::WindowSnapshot || cur == Strategy::NativeReflection || cur == Strategy::ManualTap)) {
            [m setObject:@(YES) forKey:@"windowSnapshotCrashed"];
        }
        if ([st hasPrefix:@"capture.snapshot.web"]) [m setObject:@(YES) forKey:@"webSnapshotCrashed"];
        NSString *line = [NSString stringWithFormat:@"AUTO-HEAL: %@ crashed at %@ with %s, switching to %s",
                          bundleID, st, strategyName(cur), strategyName(next)];
        CDAddHistory(m, line);
        [m setObject:[NSString stringWithUTF8String:strategyName(next)] forKey:@"strategy"];
        [m setObject:@0 forKey:@"failStreak"];
        [m setObject:@0 forKey:@"insistStreak"];
        CDSaveProfile(nil, bundleID, m);
        CDLog(@"HEAL", @"%@", line);
        return next;
    } @catch (NSException *e) {
        return Strategy::ManualTap;
    }
}

+ (BOOL)noteFailureForBundleID:(NSString *)bundleID kind:(NSString *)kind insisted:(BOOL)insisted visionOnly:(BOOL)visionOnly {
    @try {
        NSMutableDictionary *m = CDLoadProfile(nil, bundleID, visionOnly);
        Strategy cur = CDCurrent(m, visionOnly);
        if (cur == Strategy::ManualTap) return NO;
        // A missing board is not a broken capture method. Demoting on it made three
        // floating-button taps switch to screen-only-manual and drop the hints.
        if ([kind isEqualToString:@"no board"]) return NO;
        int fails = [[m objectForKey:@"failStreak"] intValue] + 1;
        int insist = [[m objectForKey:@"insistStreak"] intValue] + (insisted ? 1 : 0);
        [m setObject:@(fails) forKey:@"failStreak"];
        [m setObject:@(insist) forKey:@"insistStreak"];
        // Demote when the user insists (3 extra taps while failing) or after 8 consecutive capture failures.
        BOOL demote = (insist >= 3) || (fails >= 8);
        BOOL changed = NO;
        if (demote) {
            Strategy next = nextStrategy(cur, "", visionOnly);
            if (next != cur && next != Strategy::Disabled) {
                NSString *line = [NSString stringWithFormat:@"AUTO-HEAL: %@ %@ x%d (insisted taps %d) with %s, switching to %s",
                                  bundleID, kind ?: @"failure", fails, insist, strategyName(cur), strategyName(next)];
                CDAddHistory(m, line);
                CDLog(@"HEAL", @"%@", line);
                [m setObject:[NSString stringWithUTF8String:strategyName(next)] forKey:@"strategy"];
                changed = YES;
            }
            [m setObject:@0 forKey:@"failStreak"];
            [m setObject:@0 forKey:@"insistStreak"];
        }
        CDSaveProfile(nil, bundleID, m);
        return changed;
    } @catch (NSException *e) {
        return NO;
    }
}

+ (void)noteSuccessForBundleID:(NSString *)bundleID {
    @try {
        NSString *path = CDProfilePath(nil, bundleID);
        NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:path];
        if (!d) return;
        if ([[d objectForKey:@"failStreak"] intValue] == 0 && [[d objectForKey:@"insistStreak"] intValue] == 0) return;
        NSMutableDictionary *m = [d mutableCopy];
        [m setObject:@0 forKey:@"failStreak"];
        [m setObject:@0 forKey:@"insistStreak"];
        CDSaveProfile(nil, bundleID, m);
    } @catch (NSException *e) { (void)e; }
}

+ (BOOL)windowSnapshotCrashedForBundleID:(NSString *)bundleID {
    NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:CDProfilePath(nil, bundleID)];
    return [[d objectForKey:@"windowSnapshotCrashed"] boolValue];
}

+ (void)resetProfilesWithJailbreakRoot:(NSString *)jbRoot {
    NSString *dir = CDProfileDir(jbRoot);
    for (NSString *f in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:NULL]) {
        if ([f hasPrefix:@"profile-"] && [f hasSuffix:@".plist"]) {
            unlink([dir stringByAppendingPathComponent:f].fileSystemRepresentation);
        }
    }
    CDLog(@"HEAL", @"Strategy profiles reset from Settings");
}

+ (NSString *)reportWithJailbreakRoot:(NSString *)jbRoot {
    NSMutableString *s = [NSMutableString stringWithString:@"--- Adaptive Strategy (auto-heal) ---\n"];
    NSString *dir = CDProfileDir(jbRoot);
    NSArray *files = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:NULL];
    BOOL any = NO;
    for (NSString *f in [files sortedArrayUsingSelector:@selector(compare:)]) {
        if (![f hasPrefix:@"profile-"] || ![f hasSuffix:@".plist"]) continue;
        NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:[dir stringByAppendingPathComponent:f]];
        if (!d) continue;
        any = YES;
        [s appendFormat:@"%@ : strategy=%@ failStreak=%d insisted=%d\n",
            [d objectForKey:@"bundleID"] ?: f, [d objectForKey:@"strategy"] ?: @"?", [[d objectForKey:@"failStreak"] intValue], [[d objectForKey:@"insistStreak"] intValue]];
        for (NSString *h in [d objectForKey:@"history"]) [s appendFormat:@"    %@\n", h];
    }
    if (!any) [s appendString:@"No per-app strategy profile yet (created on first launch of the bound app).\n"];
    [s appendString:@"Ladder: native-reflection -> window-snapshot -> wkwebview-snapshot -> screen-only-manual\n"];
    [s appendString:@"Auto-heal adapts the capture strategy and prevents crash loops; it cannot rewrite code for a brand-new bug that affects every strategy.\n\n"];
    return s;
}

@end

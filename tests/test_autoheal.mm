#include <stdio.h>
#import "../src/ios/CDAppProfile.h"
#import "../src/ios/CDLogger.h"
#import "../src/ios/CDSafeSend.h"
#include <cassert>
#include <iostream>
#include <sys/wait.h>
#include <unistd.h>
#include <signal.h>
using namespace chessdad;

static int passed = 0;
static void ok(bool c, const char *n) {
    if (!c) { std::cerr << "FAIL " << n << "\n"; exit(1); }
    std::cout << "PASS " << n << "\n";
    passed++;
}

@interface CDHostProbe : NSObject
- (NSString *)title;
- (BOOL)hidden;
@end
@implementation CDHostProbe
- (NSString *)title { return @"board"; }
- (BOOL)hidden { return NO; }
@end

@interface CDForwarder : NSObject
@end
@implementation CDForwarder
- (NSMethodSignature *)methodSignatureForSelector:(SEL)s { (void)s; return [NSMethodSignature signatureWithObjCTypes:"@@:"]; }
- (void)forwardInvocation:(NSInvocation *)inv { (void)inv; }
@end

static void crashInStage(NSString *bid, const char *stage) {
    pid_t pid = fork();
    if (pid == 0) {
        [CDLogger markStageInProgress:[NSString stringWithUTF8String:stage] bundleID:bid];
        raise(SIGSEGV);
        _exit(99);
    }
    int st = 0;
    waitpid(pid, &st, 0);
}

int main() {
 @autoreleasepool {
    NSString *root = @"/tmp/chessdad-log-fallback";
    [[NSFileManager defaultManager] removeItemAtPath:root error:NULL];
    NSString *bid = @"com.google.chrome.ios";

    Strategy s = [CDAppProfile strategyForBundleID:bid visionOnly:YES];
    ok(s == Strategy::WindowSnapshot, "fresh Chrome profile starts at window-snapshot");

    // 7 crash simulations: each child dies inside a stage, parent relaunches and heals.
    const char *stages[] = {"capture.snapshot", "capture.snapshot.web", "capture.vision.detect", "capture.overlay.draw", "capture.snapshot", "capture.snapshot.web", "capture.overlay.draw"};
    int launches = 0;
    for (int i = 0; i < 7; i++) {
        Strategy before = [CDAppProfile strategyForBundleID:bid visionOnly:YES];
        if (before == Strategy::ManualTap) break;
        crashInStage(bid, stages[i]);
        NSString *stage = [CDLogger consumeCrashMarkerForBundleID:bid];
        ok(stage.length > 0, "crash marker survived child SIGSEGV");
        Strategy after = [CDAppProfile healCrashForBundleID:bid stage:stage visionOnly:YES];
        launches++;
        std::cout << "  heal " << strategyName(before) << " -> " << strategyName(after) << " at " << stage.UTF8String << "\n";
        ok(after != before, "strategy changed after crash");
    }
    Strategy end = [CDAppProfile strategyForBundleID:bid visionOnly:YES];
    ok(end == Strategy::ManualTap, "after repeated crashes Chrome settles at screen-only-manual, never disabled");
    ok(launches >= 2 && launches <= 4, "reached screen-only-manual after the automatic strategies were exhausted");

    NSString *report = [CDAppProfile reportWithJailbreakRoot:nil];
    ok([report containsString:@"AUTO-HEAL:"], "diagnostic report contains AUTO-HEAL history");
    ok([report containsString:@"wkwebview-snapshot"], "history names wkwebview strategy");

    [CDAppProfile resetProfilesWithJailbreakRoot:nil];
    ok([CDAppProfile strategyForBundleID:bid visionOnly:YES] == Strategy::WindowSnapshot, "reset returns to default strategy");

    // A missing board must not change strategy — that demotion cleared hints after 3 button taps.
    BOOL changed = NO;
    for (int i = 0; i < 5; i++) changed = [CDAppProfile noteFailureForBundleID:bid kind:@"no board" insisted:YES visionOnly:YES];
    ok(!changed, "no-board taps do not demote strategy");
    ok([CDAppProfile strategyForBundleID:bid visionOnly:YES] == Strategy::WindowSnapshot, "strategy unchanged after no-board taps");

    changed = NO;
    for (int i = 0; i < 3; i++) changed = [CDAppProfile noteFailureForBundleID:bid kind:@"empty snapshot" insisted:YES visionOnly:YES];
    ok(changed, "3 insisted empty snapshots demote strategy");
    ok([CDAppProfile strategyForBundleID:bid visionOnly:YES] == Strategy::WebViewSnapshot, "empty-snapshot demotion goes to wkwebview-snapshot");

    // Safe send gate
    CDHostProbe *probe = [CDHostProbe new];
    id title = CDSafeSendObject(probe, "title");
    ok([title isEqual:@"board"], "safe send returns implemented object getter");
    ok(CDSafeSendBool(probe, "hidden", YES) == NO, "safe send bool getter");
    id missing = CDSafeSendObject(probe, "doesNotExistSelector");
    ok(missing == nil, "missing selector is blocked and returns nil");
    CDForwarder *fwd = [CDForwarder new];
    id forwarded = CDSafeSendObject(fwd, "title");
    ok(forwarded == nil, "forwarding-only object is blocked");
    ok(!CDObjectIsSafeNSObject(nil), "nil is not safe");

    std::cout << "autoheal tests passed: " << passed << "\n";
 }
 return 0;
}

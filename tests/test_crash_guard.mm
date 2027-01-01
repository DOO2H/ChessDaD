#import "../src/ios/CDLogger.h"
#include <cassert>
#include <csignal>
#include <iostream>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>

static BOOL exists(NSString *p) { return access(p.fileSystemRepresentation, F_OK) == 0; }

int main() {
 @autoreleasepool {
    NSString *jb = @"/tmp/chessdad-guard-test-jb";
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm removeItemAtPath:jb error:NULL];
    setenv("CHESSDAD_TEST_JB", "", 1);
    NSString *diag = [jb stringByAppendingPathComponent:@"var/mobile/Library/ChessDaD/diag"];
    int passed = 0;
    NSString *bid = @"com.google.chrome.ios";
    NSString *marker = [diag stringByAppendingPathComponent:@"inprogress-com.google.chrome.ios.txt"];
    NSString *safe = [diag stringByAppendingPathComponent:@"safemode-com.google.chrome.ios.txt"];

    // The guard resolves paths via jbroot()/fallback; on Linux CDResolveJB uses /tmp/chessdad-log-fallback unless jbRoot given.
    // Use the same root the logger uses when jbRoot is nil.
    NSString *root = @"/tmp/chessdad-log-fallback";
    [fm removeItemAtPath:root error:NULL];
    diag = [root stringByAppendingPathComponent:@"var/mobile/Library/ChessDaD/diag"];
    marker = [diag stringByAppendingPathComponent:@"inprogress-com.google.chrome.ios.txt"];
    safe = [diag stringByAppendingPathComponent:@"safemode-com.google.chrome.ios.txt"];
    (void)jb;

    // 1. Clean launch: no marker -> no safe mode
    assert([CDLogger evaluateCrashLoopForBundleID:bid] == nil);
    assert(![CDLogger isSafeModeForBundleID:bid]);
    std::cout << "[PASS 1] Clean launch does not enter safe mode\n"; passed++;

    // 2. Stage completes normally: marker written then cleared -> next launch clean
    [CDLogger markStageInProgress:@"capture.snapshot" bundleID:bid];
    assert(exists(marker));
    struct stat st; assert(stat(marker.fileSystemRepresentation, &st) == 0 && (st.st_mode & 0666) == 0666);
    [CDLogger clearStageMarkerForBundleID:bid];
    assert(!exists(marker));
    assert([CDLogger evaluateCrashLoopForBundleID:bid] == nil);
    std::cout << "[PASS 2] Completed stage clears marker (mode 0666); next launch stays normal\n"; passed++;

    // 3. Real crash simulation: child writes marker, then dies from SIGSEGV (no cleanup)
    pid_t pid = fork();
    if (pid == 0) {
        @autoreleasepool { [CDLogger markStageInProgress:@"capture.reflect" bundleID:bid]; }
        raise(SIGSEGV);
        _exit(99);
    }
    int status = 0; waitpid(pid, &status, 0);
    assert(WIFSIGNALED(status) && WTERMSIG(status) == SIGSEGV);
    assert(exists(marker));
    NSString *stage = [CDLogger evaluateCrashLoopForBundleID:bid];
    assert(stage && [stage isEqualToString:@"capture.reflect"]);
    assert([CDLogger isSafeModeForBundleID:bid]);
    assert(!exists(marker));
    assert([[CDLogger safeModeStageForBundleID:bid] isEqualToString:@"capture.reflect"]);
    std::cout << "[PASS 3] Child died by SIGSEGV inside stage -> next launch enters SAFE MODE at stage " << stage.UTF8String << "\n"; passed++;

    // 4. Safe mode persists across further launches until reset
    assert([CDLogger evaluateCrashLoopForBundleID:bid] == nil);
    assert([CDLogger isSafeModeForBundleID:bid]);
    std::cout << "[PASS 4] Safe mode persists across launches\n"; passed++;

    // 5. Per-app isolation: another app is unaffected
    assert(![CDLogger isSafeModeForBundleID:@"com.offline.chess"]);
    std::cout << "[PASS 5] Safe mode is per bundle id\n"; passed++;

    // 6. Diagnostic report shows safe mode
    NSString *report = [CDLogger buildDiagnosticReportWithJailbreakRoot:root];
    assert([report containsString:@"SAFE MODE: com.google.chrome.ios (previous crash at stage capture.reflect)"]);
    assert([report containsString:@"--- Discovered Apps"]);
    std::cout << "[PASS 6] Diagnostic report shows SAFE MODE line and Discovered Apps section\n"; passed++;

    // 7. Reset from Settings clears safe mode
    NSArray *ids = [CDLogger safeModeBundleIDsWithJailbreakRoot:root];
    assert([ids containsObject:@"com.google.chrome.ios"]);
    [CDLogger resetAllSafeModesWithJailbreakRoot:root];
    assert(![CDLogger isSafeModeForBundleID:bid]);
    assert([CDLogger safeModeBundleIDsWithJailbreakRoot:root].count == 0);
    std::cout << "[PASS 7] Reset safe mode clears the flag\n"; passed++;

    [fm removeItemAtPath:root error:NULL];
    std::cout << "ALL " << passed << "/7 CRASH-LOOP GUARD TESTS PASSED!\n";
    return 0;
 }
}

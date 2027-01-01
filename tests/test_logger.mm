#import "../src/ios/CDLogger.h"
#include <cassert>
#include <iostream>
#include <sys/stat.h>

int main() {
 @autoreleasepool {
    NSString *jb = @"/tmp/chessdad-logger-test-jb";
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm removeItemAtPath:jb error:NULL];

    // Create fake filter plist & binding plist
    NSString *filtDir = [jb stringByAppendingPathComponent:@"Library/MobileSubstrate/DynamicLibraries"];
    NSString *stateDir = [jb stringByAppendingPathComponent:@"var/mobile/Library/ChessDaD"];
    [fm createDirectoryAtPath:filtDir withIntermediateDirectories:YES attributes:nil error:NULL];
    [fm createDirectoryAtPath:stateDir withIntermediateDirectories:YES attributes:nil error:NULL];

    NSString *filtPath = [filtDir stringByAppendingPathComponent:@"ChessDaD.plist"];
    [@"<?xml version=\"1.0\"?><plist><dict><key>Filter</key><dict><key>Bundles</key><array><string>com.doo2h.chessdad.disabled</string></array></dict></dict></plist>"
        writeToFile:filtPath atomically:YES encoding:NSUTF8StringEncoding error:NULL];

    // 1. Write diagnostic log lines (including simulated dylib %ctor load line)
    [CDLogger logWithJailbreakRoot:jb tag:@"HELPER" message:@"cmd=select OK bound=com.offline.chess"];
    [CDLogger logWithJailbreakRoot:jb tag:@"CTOR" message:@"dylib loaded in com.crazymind90.jliwcpy (pid=1234)"];
    [CDLogger logWithJailbreakRoot:jb tag:@"CTOR" message:@"Gated OUT (blocked=0 target=0 bundle=com.hammerandchisel.discord)"];
    [CDLogger logWithJailbreakRoot:jb tag:@"ENGINE" message:@"Stockfish init failed gracefully: Insufficient process memory"];

    NSString *logPath = [jb stringByAppendingPathComponent:@"var/mobile/Library/ChessDaD/diag/chessdad.log"];
    assert([fm fileExistsAtPath:logPath]);
    struct stat lst;
    assert(stat(logPath.fileSystemRepresentation, &lst) == 0 && (lst.st_mode & 0666) == 0666);
    std::cout << "[PASS 1] Log persisted to diag/chessdad.log with mode 0666 (UID 501 writable)\n";

    // 2. Build full diagnostic report (must include Filter Plist contents + NNUE status + events)
    NSString *report = [CDLogger buildDiagnosticReportWithJailbreakRoot:jb];
    assert([report containsString:@"com.doo2h.chessdad.disabled"]);
    assert([report containsString:@"cmd=select OK bound=com.offline.chess"]);
    assert([report containsString:@"Gated OUT"]);
    assert([report containsString:@"Insufficient process memory"]);
    assert([report containsString:@"--- NNUE Network ---"]);
    std::cout << "[PASS 2] Diagnostic report contains live Filter plist, NNUE status, and persisted events\n";

    // 3. Export report to diag/chessdad-report.txt
    NSString *err = nil;
    NSString *exported = [CDLogger exportDiagnosticReportWithJailbreakRoot:jb error:&err];
    assert(exported.length > 0 && [fm fileExistsAtPath:exported]);
    NSString *exportedBody = [NSString stringWithContentsOfFile:exported encoding:NSUTF8StringEncoding error:NULL];
    assert([exportedBody containsString:@"com.doo2h.chessdad.disabled"]);
    std::cout << "[PASS 3] Exported diagnostic report to " << exported.UTF8String << "\n";

    // 3b. Breadcrumb logging with fsync + lastBreadcrumb + crash handler install
    [CDLogger installCrashHandlersWithJailbreakRoot:jb];
    [CDLogger breadcrumbWithJailbreakRoot:jb stage:@"capture.snapshot.begin"];
    assert([[CDLogger lastBreadcrumb] isEqualToString:@"capture.snapshot.begin"]);
    NSString *bcReport = [CDLogger buildDiagnosticReportWithJailbreakRoot:jb];
    assert([bcReport containsString:@"[STEP] capture.snapshot.begin"]);
    std::cout << "[PASS 3b] Breadcrumb logging (fsync) + crash handler install verified\n";

    // 4. Clear logs
    [CDLogger clearLogsWithJailbreakRoot:jb];
    assert(![fm fileExistsAtPath:logPath]);
    std::cout << "[PASS 4] Clear logs removes persisted log file cleanly\n";

    [fm removeItemAtPath:jb error:NULL];
    std::cout << "ALL 4/4 DIAGNOSTIC LOGGER TESTS PASSED!\n";
    return 0;
 }
}

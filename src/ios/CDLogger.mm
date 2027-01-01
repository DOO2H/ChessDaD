#import "CDLogger.h"
#include <fcntl.h>
#include <unistd.h>
#include <sys/stat.h>
#include <errno.h>
#include <string.h>
#include <time.h>
#ifdef __APPLE__
#include <roothide.h>
#endif

static NSString *CDResolveJB(NSString *jbRoot, NSString *rel) {
    if (jbRoot.length) {
        return [jbRoot stringByAppendingPathComponent:rel];
    }
#ifdef __APPLE__
    return jbroot([@"/" stringByAppendingString:rel]);
#else
    return [@"/tmp/chessdad-log-fallback" stringByAppendingPathComponent:rel];
#endif
}

static NSArray<NSString *> *CDLogFilePaths(NSString *jbRoot) {
    return @[
        CDResolveJB(jbRoot, @"var/mobile/Library/ChessDaD/diag/chessdad.log"),
        CDResolveJB(jbRoot, @"Library/Application Support/ChessDaD/chessdad.log"),
        @"/tmp/chessdad-dylib.log",
    ];
}

static NSString *CDTimestampNow(void) {
    time_t now = time(NULL);
    struct tm t;
    localtime_r(&now, &t);
    char buf[32];
    snprintf(buf, sizeof(buf), "%04d-%02d-%02d %02d:%02d:%02d",
             t.tm_year + 1900, t.tm_mon + 1, t.tm_mday,
             t.tm_hour, t.tm_min, t.tm_sec);
    return [NSString stringWithUTF8String:buf] ?: @"";
}

static NSString *CDProcessLabel(void) {
    NSString *bid = NSBundle.mainBundle.bundleIdentifier;
    if (bid.length) return bid;
    NSString *proc = NSProcessInfo.processInfo.processName;
    return proc.length ? proc : @"unknown";
}

static BOOL CDAppendLine(NSString *path, NSString *line) {
    @try {
        NSString *dir = [path stringByDeletingLastPathComponent];
        NSFileManager *fm = [NSFileManager defaultManager];
        BOOL isDir = NO;
        if (![fm fileExistsAtPath:dir isDirectory:&isDir] || !isDir) {
            [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
        }
        chmod(dir.fileSystemRepresentation, 0777);
        // Rotate if file exceeds 128 KB (keep latest 64 KB)
        struct stat st;
        if (stat(path.fileSystemRepresentation, &st) == 0 && st.st_size > 131072) {
            NSData *existing = [NSData dataWithContentsOfFile:path];
            if (existing.length > 65536) {
                NSData *tail = [existing subdataWithRange:NSMakeRange(existing.length - 65536, 65536)];
                [tail writeToFile:path atomically:YES];
                chmod(path.fileSystemRepresentation, 0666);
            }
        }
        int fd = open(path.fileSystemRepresentation, O_WRONLY | O_CREAT | O_APPEND, 0666);
        if (fd < 0) return NO;
        NSData *bytes = [line dataUsingEncoding:NSUTF8StringEncoding];
        const char *p = (const char *)bytes.bytes;
        size_t left = bytes.length;
        while (left > 0) {
            ssize_t n = write(fd, p, left);
            if (n < 0 && errno == EINTR) continue;
            if (n <= 0) break;
            p += n;
            left -= (size_t)n;
        }
        fchmod(fd, 0666);
        close(fd);
        return left == 0;
    } @catch (NSException *e) {
        (void)e;
        return NO;
    }
}

static NSString *CDReadTextSafe(NSString *path, NSString **statusOut) {
    struct stat st;
    if (stat(path.fileSystemRepresentation, &st) != 0) {
        if (statusOut) *statusOut = [NSString stringWithFormat:@"MISSING (errno=%d %s)", errno, strerror(errno)];
        return nil;
    }
    NSError *err = nil;
    NSString *txt = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:&err];
    if (!txt) {
        NSData *d = [NSData dataWithContentsOfFile:path];
        if (d.length) {
            id obj = [NSPropertyListSerialization propertyListWithData:d options:NSPropertyListImmutable format:NULL error:NULL];
            if (obj) txt = [obj description];
        }
    }
    if (!txt) {
        if (statusOut) *statusOut = [NSString stringWithFormat:@"UNREADABLE (%@)", err.localizedDescription ?: @"unknown"];
        return nil;
    }
    if (statusOut) *statusOut = [NSString stringWithFormat:@"OK (%lld bytes, mode=%04o)", (long long)st.st_size, (unsigned)(st.st_mode & 0777)];
    return txt;
}

@implementation CDLogger

+ (void)logWithJailbreakRoot:(NSString *)jbRoot tag:(NSString *)tag message:(NSString *)message {
    @try {
        NSString *line = [NSString stringWithFormat:@"[%@] [%@] [%@] %@\n",
                          CDTimestampNow(), CDProcessLabel(), tag ?: @"INFO", message ?: @""];
        NSLog(@"[ChessDaD][%@] %@", tag ?: @"INFO", message ?: @"");
        for (NSString *path in CDLogFilePaths(jbRoot)) {
            if (CDAppendLine(path, line)) break;
        }
    } @catch (NSException *e) {
        (void)e;
    }
}

+ (void)logTag:(NSString *)tag format:(NSString *)format, ... {
    if (!format) return;
    @try {
        va_list ap;
        va_start(ap, format);
        NSString *msg = [[NSString alloc] initWithFormat:format arguments:ap];
        va_end(ap);
        [self logWithJailbreakRoot:nil tag:tag message:msg];
    } @catch (NSException *e) {
        (void)e;
    }
}

+ (NSString *)buildDiagnosticReportWithJailbreakRoot:(NSString *)jbRoot {
    NSMutableString *out = [NSMutableString string];
    [out appendFormat:@"=== ChessDaD Diagnostic Report (%@) ===\n", CDTimestampNow()];
    [out appendFormat:@"UID=%u EUID=%u Process=%@\n\n", (unsigned)getuid(), (unsigned)geteuid(), CDProcessLabel()];

    // 1. Filter plist
    NSString *filterPath = CDResolveJB(jbRoot, @"Library/MobileSubstrate/DynamicLibraries/ChessDaD.plist");
    NSString *fStatus = nil;
    NSString *fBody = CDReadTextSafe(filterPath, &fStatus);
    [out appendFormat:@"--- Filter Plist ---\nPath: %@\nStatus: %@\n", filterPath, fStatus ?: @"?"];
    if (fBody.length) [out appendFormat:@"%@\n", [fBody stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]];
    [out appendString:@"\n"];

    // 2. Binding state plists
    [out appendString:@"--- Binding State ---\n"];
    BOOL foundState = NO;
    for (NSString *rel in @[@"var/mobile/Library/ChessDaD/binding.plist",
                            @"Library/Application Support/ChessDaD/binding.plist",
                            @"usr/libexec/chessdad-binding.plist"]) {
        NSString *sp = CDResolveJB(jbRoot, rel);
        NSString *sStatus = nil;
        NSString *sBody = CDReadTextSafe(sp, &sStatus);
        if (sBody.length) {
            foundState = YES;
            [out appendFormat:@"Path: %@ (%@)\n%@\n\n", sp, sStatus ?: @"OK",
             [sBody stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]];
        }
    }
    if (!foundState) {
        [out appendString:@"No active binding.plist (disabled / not yet selected).\n\n"];
    }

    // 3. NNUE file status
    NSString *nnuePath = CDResolveJB(jbRoot, @"Library/Application Support/ChessDaD/nn-1a298aa575a0.nnue");
    struct stat nst;
    if (stat(nnuePath.fileSystemRepresentation, &nst) == 0) {
        BOOL readable = (access(nnuePath.fileSystemRepresentation, R_OK) == 0);
        [out appendFormat:@"--- NNUE Network ---\nPath: %@\nStatus: %@ (%lld bytes, mode=%04o)\n\n",
         nnuePath, readable ? @"READABLE" : @"NOT READABLE", (long long)nst.st_size, (unsigned)(nst.st_mode & 0777)];
    } else {
        [out appendFormat:@"--- NNUE Network ---\nPath: %@\nStatus: MISSING (errno=%d %s)\n\n",
         nnuePath, errno, strerror(errno)];
    }

    // 4. Persisted log lines
    [out appendString:@"--- Recent Events ---\n"];
    BOOL anyLog = NO;
    for (NSString *lp in CDLogFilePaths(jbRoot)) {
        NSString *lStatus = nil;
        NSString *lBody = CDReadTextSafe(lp, &lStatus);
        if (lBody.length) {
            anyLog = YES;
            [out appendFormat:@"(Source: %@)\n%@\n", lp, lBody];
        }
    }
    if (!anyLog) {
        [out appendString:@"(No events logged yet. Pick an app and launch it to record events.)\n"];
    }
    return out;
}

+ (NSString *)exportDiagnosticReportWithJailbreakRoot:(NSString *)jbRoot error:(NSString **)error {
    NSString *report = [self buildDiagnosticReportWithJailbreakRoot:jbRoot];
    NSArray<NSString *> *targets = @[
        CDResolveJB(jbRoot, @"var/mobile/Library/ChessDaD/diag/chessdad-report.txt"),
        CDResolveJB(jbRoot, @"Library/Application Support/ChessDaD/chessdad-report.txt"),
    ];
    for (NSString *path in targets) {
        @try {
            NSString *dir = [path stringByDeletingLastPathComponent];
            [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
            if ([report writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:NULL]) {
                chmod(path.fileSystemRepresentation, 0644);
                return path;
            }
        } @catch (NSException *e) { (void)e; }
    }
    if (error) *error = @"Could not write chessdad-report.txt";
    return nil;
}

+ (void)clearLogsWithJailbreakRoot:(NSString *)jbRoot {
    for (NSString *lp in CDLogFilePaths(jbRoot)) {
        unlink(lp.fileSystemRepresentation);
    }
}

@end

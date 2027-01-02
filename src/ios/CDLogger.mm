
#include <signal.h>
#include <stdlib.h>

void CDInstallAltStackForCurrentThread(void) {
    stack_t current;
    if (sigaltstack(NULL, &current) == 0 && !(current.ss_flags & SS_DISABLE) && current.ss_sp) return;
    size_t size = 64 * 1024;
    if (size < (size_t)MINSIGSTKSZ) size = (size_t)MINSIGSTKSZ;
    void *mem = malloc(size);
    if (!mem) return;
    stack_t ss;
    ss.ss_sp = mem;
    ss.ss_size = size;
    ss.ss_flags = 0;
    if (sigaltstack(&ss, NULL) != 0) free(mem);
}

#import "CDAppProfile.h"
#import "CDLogger.h"
#include <fcntl.h>
#include <unistd.h>
#include <sys/stat.h>
#include <errno.h>
#include <string.h>
#include <time.h>
#include <signal.h>
#include <execinfo.h>
#include <limits.h>
#include <dlfcn.h>
#ifdef __APPLE__
#include <sys/ucontext.h>
#endif
#import "CDAppDiscovery.h"
#include <stdlib.h>
static NSString *CDGuardDir(NSString *jbRoot);
static NSString *CDReadSmall(NSString *path);
#ifdef __APPLE__
#include <roothide.h>
#endif

#include <pthread.h>
#include <atomic>
#include <exception>
#include <cxxabi.h>
#include <stdint.h>

static char gBreadcrumbBuf[2][256] = { "none", "none" };
static std::atomic<int> gBreadcrumbIdx{0};
static std::atomic<bool> gVerboseBreadcrumbs{false};
static pthread_mutex_t gBreadcrumbWriteMutex = PTHREAD_MUTEX_INITIALIZER;
static pthread_mutex_t gLogMutex = PTHREAD_MUTEX_INITIALIZER;
static char gCrashLogPath[PATH_MAX] = "/tmp/chessdad-dylib.log";
static NSUncaughtExceptionHandler *gPrevExceptionHandler = NULL;
static std::terminate_handler gPrevTerminateHandler = nullptr;
static BOOL gCrashHandlersInstalled = NO;

static const char *CDGetLastBreadcrumbSafe(void) {
    int idx = gBreadcrumbIdx.load(std::memory_order_acquire) & 1;
    return gBreadcrumbBuf[idx];
}

static void CDSetLastBreadcrumbSafe(const char *s) {
    if (!s || !*s) s = "unknown";
    // Only writers acquire gBreadcrumbWriteMutex; CDSignalCrashHandler calls
    // lock-free CDGetLastBreadcrumbSafe(), which reads the last published slot.
    pthread_mutex_lock(&gBreadcrumbWriteMutex);
    int next = (gBreadcrumbIdx.load(std::memory_order_relaxed) + 1) & 1;
    size_t i = 0;
    while (i < sizeof(gBreadcrumbBuf[0]) - 1 && s[i] != '\0') {
        gBreadcrumbBuf[next][i] = s[i];
        ++i;
    }
    gBreadcrumbBuf[next][i] = '\0';
    gBreadcrumbIdx.store(next, std::memory_order_release);
    pthread_mutex_unlock(&gBreadcrumbWriteMutex);
}

static void CDAppendStrToBuf(char *buf, size_t cap, size_t *pos, const char *s) {
    if (!buf || !pos || !s) return;
    while (*s && *pos + 1 < cap) buf[(*pos)++] = *s++;
}

static void CDAppendIntToBuf(char *buf, size_t cap, size_t *pos, int v) {
    char rev[20];
    int r = 0;
    unsigned int u = 0;
    if (v < 0) {
        if (*pos + 1 < cap) buf[(*pos)++] = '-';
        u = (unsigned int)(-(long long)v);
    } else {
        u = (unsigned int)v;
    }
    do {
        rev[r++] = (char)('0' + (u % 10));
        u /= 10;
    } while (u > 0 && r < 20);
    while (r > 0 && *pos + 1 < cap) buf[(*pos)++] = rev[--r];
}

static void CDAppendHexToBuf(char *buf, size_t cap, size_t *pos, uintptr_t v) {
    static const char kHex[] = "0123456789abcdef";
    CDAppendStrToBuf(buf, cap, pos, "0x");
    char rev[20];
    int r = 0;
    do {
        rev[r++] = kHex[v & 0xf];
        v >>= 4;
    } while (v != 0 && r < 20);
    while (r > 0 && *pos + 1 < cap) buf[(*pos)++] = rev[--r];
}

static const char *CDBasenameSafe(const char *path) {
    if (!path) return "?";
    const char *slash = path;
    for (const char *p = path; *p; ++p) {
        if (*p == '/') slash = p + 1;
    }
    return *slash ? slash : path;
}

static void CDWriteAllAsyncSafe(int fd, const char *s) {
    if (fd < 0 || !s) return;
    size_t len = 0;
    while (s[len]) ++len;
    size_t off = 0;
    while (off < len) {
        ssize_t n = write(fd, s + off, len - off);
        if (n <= 0) break;
        off += (size_t)n;
    }
}

static void CDAppendAddrSymbol(char *buf, size_t cap, size_t *pos, const char *label, uintptr_t addr) {
    if (!addr) return;
    CDAppendStrToBuf(buf, cap, pos, label);
    CDAppendHexToBuf(buf, cap, pos, addr);
    Dl_info dli;
    if (dladdr((const void *)addr, &dli) != 0 && dli.dli_fname) {
        CDAppendStrToBuf(buf, cap, pos, "(");
        CDAppendStrToBuf(buf, cap, pos, CDBasenameSafe(dli.dli_fname));
        if (dli.dli_fbase && addr >= (uintptr_t)dli.dli_fbase) {
            CDAppendStrToBuf(buf, cap, pos, "+");
            CDAppendHexToBuf(buf, cap, pos, addr - (uintptr_t)dli.dli_fbase);
        }
        if (dli.dli_sname) {
            CDAppendStrToBuf(buf, cap, pos, " ");
            CDAppendStrToBuf(buf, cap, pos, dli.dli_sname);
        }
        CDAppendStrToBuf(buf, cap, pos, ")");
    }
}

static void CDDumpBacktraceAsyncSafe(int fd) {
    void *frames[24];
    int count = backtrace(frames, 24);
    if (count > 0) {
        CDWriteAllAsyncSafe(fd, "[CRASH-BT]\n");
        backtrace_symbols_fd(frames, count, fd);
        CDWriteAllAsyncSafe(fd, "[/CRASH-BT]\n");
    }
}

static volatile sig_atomic_t gCrashOnce = 0;
static void CDSignalCrashInfoHandler(int sig, siginfo_t *info, void *ucontext) {
    // raise() without resetting the disposition re-enters this handler and
    // freezes the app: the log fills with the same line and the process never returns.
    if (gCrashOnce) _exit(128 + (sig & 0x7f));
    gCrashOnce = 1;
    int fd = open(gCrashLogPath, O_WRONLY | O_CREAT | O_APPEND, 0666);
    if (fd < 0) fd = open("/tmp/chessdad-dylib.log", O_WRONLY | O_CREAT | O_APPEND, 0666);
    if (fd >= 0) {
        char tname[64] = {};
#ifdef __APPLE__
        if (pthread_getname_np(pthread_self(), tname, sizeof(tname)) != 0) tname[0] = '\0';
#endif
        uintptr_t pc = 0, lr = 0, sp = 0, fp = 0;
#if defined(__APPLE__) && defined(__aarch64__)
        if (ucontext) {
            ucontext_t *uc = (ucontext_t *)ucontext;
            if (uc->uc_mcontext) {
                pc = (uintptr_t)__darwin_arm_thread_state64_get_pc(uc->uc_mcontext->__ss);
                lr = (uintptr_t)__darwin_arm_thread_state64_get_lr(uc->uc_mcontext->__ss);
                sp = (uintptr_t)__darwin_arm_thread_state64_get_sp(uc->uc_mcontext->__ss);
                fp = (uintptr_t)__darwin_arm_thread_state64_get_fp(uc->uc_mcontext->__ss);
            }
        }
#else
        (void)ucontext;
#endif
        // 1. Write core async-signal-safe crash header FIRST (before dladdr/frame walk)
        char buf[768];
        size_t pos = 0;
        CDAppendStrToBuf(buf, sizeof(buf), &pos, "[CRASH] v1.0.37 signal=");
        CDAppendIntToBuf(buf, sizeof(buf), &pos, sig);
        if (info) {
            CDAppendStrToBuf(buf, sizeof(buf), &pos, " code=");
            CDAppendIntToBuf(buf, sizeof(buf), &pos, info->si_code);
            CDAppendStrToBuf(buf, sizeof(buf), &pos, " addr=");
            CDAppendHexToBuf(buf, sizeof(buf), &pos, (uintptr_t)info->si_addr);
        }
        if (pc) { CDAppendStrToBuf(buf, sizeof(buf), &pos, " pc="); CDAppendHexToBuf(buf, sizeof(buf), &pos, pc); }
        if (lr) { CDAppendStrToBuf(buf, sizeof(buf), &pos, " lr="); CDAppendHexToBuf(buf, sizeof(buf), &pos, lr); }
        if (sp) { CDAppendStrToBuf(buf, sizeof(buf), &pos, " sp="); CDAppendHexToBuf(buf, sizeof(buf), &pos, sp); }
        if (fp) { CDAppendStrToBuf(buf, sizeof(buf), &pos, " fp="); CDAppendHexToBuf(buf, sizeof(buf), &pos, fp); }
        if (tname[0]) {
            CDAppendStrToBuf(buf, sizeof(buf), &pos, " thread=");
            CDAppendStrToBuf(buf, sizeof(buf), &pos, tname);
        }
        CDAppendStrToBuf(buf, sizeof(buf), &pos, " last_breadcrumb=");
        CDAppendStrToBuf(buf, sizeof(buf), &pos, CDGetLastBreadcrumbSafe());
        if (pos + 1 < sizeof(buf)) buf[pos++] = '\n';
        buf[pos] = '\0';
        CDWriteAllAsyncSafe(fd, buf);

        // 2. Resolve pc/lr image+offset and safely walk the faulting thread's FP chain
        // (works even on SA_ONSTACK where iOS backtrace() returns 0).
#if defined(__APPLE__) && defined(__aarch64__)
        if (pc || lr) {
            char sbuf[512];
            size_t spos = 0;
            CDAppendStrToBuf(sbuf, sizeof(sbuf), &spos, "[CRASH-REG]");
            if (pc) CDAppendAddrSymbol(sbuf, sizeof(sbuf), &spos, " pc=", pc);
            if (lr) CDAppendAddrSymbol(sbuf, sizeof(sbuf), &spos, " lr=", lr);
            if (spos + 1 < sizeof(sbuf)) sbuf[spos++] = '\n';
            sbuf[spos] = '\0';
            CDWriteAllAsyncSafe(fd, sbuf);
        }
        uintptr_t stackTop = (uintptr_t)pthread_get_stackaddr_np(pthread_self());
        size_t stackSize = pthread_get_stacksize_np(pthread_self());
        uintptr_t stackBot = (stackTop > stackSize) ? (stackTop - stackSize) : 0;
        uintptr_t curFp = fp;
        if (curFp && stackBot && curFp >= stackBot && curFp + 16 <= stackTop && (curFp & 7) == 0) {
            CDWriteAllAsyncSafe(fd, "[CRASH-FP]\n");
            for (int depth = 0; depth < 16; ++depth) {
                uintptr_t nextFp = *(const uintptr_t *)curFp;
                uintptr_t retAddr = *(const uintptr_t *)(curFp + sizeof(uintptr_t));
                // Strip arm64e PAC signature bits if present
                uintptr_t cleanRet = retAddr & 0x0000007fffffffffULL;
                if (!cleanRet) break;
                char fbuf[256];
                size_t fpos = 0;
                CDAppendStrToBuf(fbuf, sizeof(fbuf), &fpos, "#");
                CDAppendIntToBuf(fbuf, sizeof(fbuf), &fpos, depth);
                CDAppendAddrSymbol(fbuf, sizeof(fbuf), &fpos, " ", cleanRet);
                if (fpos + 1 < sizeof(fbuf)) fbuf[fpos++] = '\n';
                fbuf[fpos] = '\0';
                CDWriteAllAsyncSafe(fd, fbuf);
                if (nextFp <= curFp || nextFp < stackBot || nextFp + 16 > stackTop || (nextFp & 7) != 0) break;
                curFp = nextFp;
            }
            CDWriteAllAsyncSafe(fd, "[/CRASH-FP]\n");
        }
#endif
        CDDumpBacktraceAsyncSafe(fd);
        close(fd);
    }
    signal(sig, SIG_DFL);
    raise(sig);
}

static void CDTerminateHandler(void) {
    if (!gCrashOnce) {
        gCrashOnce = 1;
        int fd = open(gCrashLogPath, O_WRONLY | O_CREAT | O_APPEND, 0666);
        if (fd < 0) fd = open("/tmp/chessdad-dylib.log", O_WRONLY | O_CREAT | O_APPEND, 0666);
        if (fd >= 0) {
            char buf[768];
            size_t pos = 0;
            CDAppendStrToBuf(buf, sizeof(buf), &pos, "[CRASH] v1.0.37 std::terminate last_breadcrumb=");
            CDAppendStrToBuf(buf, sizeof(buf), &pos, CDGetLastBreadcrumbSafe());
            std::type_info *ti = abi::__cxa_current_exception_type();
            if (ti && ti->name()) {
                CDAppendStrToBuf(buf, sizeof(buf), &pos, " type=");
                CDAppendStrToBuf(buf, sizeof(buf), &pos, ti->name());
            }
            if (std::current_exception()) {
                try {
                    std::rethrow_exception(std::current_exception());
                } catch (const std::exception &e) {
                    CDAppendStrToBuf(buf, sizeof(buf), &pos, " what=");
                    CDAppendStrToBuf(buf, sizeof(buf), &pos, e.what() ? e.what() : "");
                } catch (...) {
                    CDAppendStrToBuf(buf, sizeof(buf), &pos, " what=<non-std>");
                }
            }
            if (pos + 1 < sizeof(buf)) buf[pos++] = '\n';
            buf[pos] = '\0';
            CDWriteAllAsyncSafe(fd, buf);
            CDDumpBacktraceAsyncSafe(fd);
            close(fd);
        }
    }
    if (gPrevTerminateHandler) gPrevTerminateHandler();
    std::abort();
}

static void CDUncaughtExceptionHandler(NSException *exception) {
    @try {
        NSString *bt = [[exception callStackSymbols] componentsJoinedByString:@"\n"];
        NSString *msg = [NSString stringWithFormat:@"NSException %@: %@ | last_breadcrumb=%s\n%@",
                         exception.name ?: @"?", exception.reason ?: @"", CDGetLastBreadcrumbSafe(), bt ?: @""];
        int fd = open(gCrashLogPath, O_WRONLY | O_CREAT | O_APPEND, 0666);
        if (fd < 0) fd = open("/tmp/chessdad-dylib.log", O_WRONLY | O_CREAT | O_APPEND, 0666);
        if (fd >= 0) {
            CDWriteAllAsyncSafe(fd, "[CRASH] ");
            CDWriteAllAsyncSafe(fd, msg.UTF8String ?: "NSException");
            CDWriteAllAsyncSafe(fd, "\n");
            fsync(fd);
            close(fd);
        }
    } @catch (NSException *e) {
        (void)e;
    }
    if (gPrevExceptionHandler) {
        gPrevExceptionHandler(exception);
    }
}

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

static BOOL CDAppendLineSync(NSString *path, NSString *line, BOOL doFsync) {
    if (!path.length || !line) return NO;
    pthread_mutex_lock(&gLogMutex);
    BOOL result = NO;
    @try {
        const char *fsPath = path.fileSystemRepresentation;
        int fd = open(fsPath, O_WRONLY | O_CREAT | O_APPEND, 0666);
        if (fd < 0 && errno == ENOENT) {
            NSString *dir = [path stringByDeletingLastPathComponent];
            [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
            chmod(dir.fileSystemRepresentation, 0777);
            fd = open(fsPath, O_WRONLY | O_CREAT | O_APPEND, 0666);
        }
        if (fd < 0) {
            pthread_mutex_unlock(&gLogMutex);
            return NO;
        }
        // Rotate if file exceeds 128 KB (keep latest 64 KB)
        struct stat st;
        BOOL isNewFile = NO;
        if (fstat(fd, &st) == 0) {
            isNewFile = (st.st_size == 0);
            if (st.st_size > 131072) {
                close(fd);
                NSData *existing = [NSData dataWithContentsOfFile:path];
                if (existing.length > 65536) {
                    NSData *tail = [existing subdataWithRange:NSMakeRange(existing.length - 65536, 65536)];
                    [tail writeToFile:path atomically:YES];
                    chmod(fsPath, 0666);
                }
                fd = open(fsPath, O_WRONLY | O_CREAT | O_APPEND, 0666);
                if (fd < 0) {
                    pthread_mutex_unlock(&gLogMutex);
                    return NO;
                }
            }
        }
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
        if (isNewFile) fchmod(fd, 0666);
        if (doFsync) (void)fsync(fd);
        close(fd);
        result = (left == 0);
    } @catch (NSException *e) {
        (void)e;
        result = NO;
    }
    pthread_mutex_unlock(&gLogMutex);
    return result;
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
            if (CDAppendLineSync(path, line, NO)) break;
        }
    } @catch (NSException *e) {
        (void)e;
    }
}

+ (void)setVerboseBreadcrumbsEnabled:(BOOL)enabled {
    gVerboseBreadcrumbs.store(enabled ? true : false, std::memory_order_release);
}

+ (void)breadcrumbWithJailbreakRoot:(NSString *)jbRoot stage:(NSString *)stage {
    const char *s = (stage && stage.UTF8String) ? stage.UTF8String : "unknown";
    CDSetLastBreadcrumbSafe(s);
    // Keep RAM breadcrumb always fresh (lock-free, ~20ns), but skip per-frame disk I/O
    // for routine capture.* steps unless diagnostics mode is enabled (or unit tests pass jbRoot).
    if (!jbRoot.length && !gVerboseBreadcrumbs.load(std::memory_order_acquire) &&
        stage.length && [stage hasPrefix:@"capture."]) {
        return;
    }
    @try {
        NSString *line = [NSString stringWithFormat:@"[%@] [%@] [STEP] %@\n",
                          CDTimestampNow(), CDProcessLabel(), stage ?: @"unknown"];
        for (NSString *path in CDLogFilePaths(jbRoot)) {
            // Skip fsync on routine step breadcrumbs to avoid stalling the main thread.
            if (CDAppendLineSync(path, line, NO)) {
                pthread_mutex_lock(&gLogMutex);
                strncpy(gCrashLogPath, path.fileSystemRepresentation, sizeof(gCrashLogPath) - 1);
                gCrashLogPath[sizeof(gCrashLogPath) - 1] = '\0';
                pthread_mutex_unlock(&gLogMutex);
                break;
            }
        }
    } @catch (NSException *e) {
        (void)e;
    }
}

+ (void)breadcrumb:(NSString *)stage {
    [self breadcrumbWithJailbreakRoot:nil stage:stage];
}

+ (NSString *)lastBreadcrumb {
    return [NSString stringWithUTF8String:CDGetLastBreadcrumbSafe()] ?: @"none";
}

+ (void)installCrashHandlersWithJailbreakRoot:(NSString *)jbRoot {
    if (gCrashHandlersInstalled) return;
    gCrashHandlersInstalled = YES;
    // Select first writable log path for async-signal-safe crash output
    for (NSString *path in CDLogFilePaths(jbRoot)) {
        if (CDAppendLineSync(path, @"", NO)) {
            pthread_mutex_lock(&gLogMutex);
            strncpy(gCrashLogPath, path.fileSystemRepresentation, sizeof(gCrashLogPath) - 1);
            gCrashLogPath[sizeof(gCrashLogPath) - 1] = '\0';
            pthread_mutex_unlock(&gLogMutex);
            break;
        }
    }
    gPrevExceptionHandler = NSGetUncaughtExceptionHandler();
    NSSetUncaughtExceptionHandler(&CDUncaughtExceptionHandler);
    gPrevTerminateHandler = std::set_terminate(&CDTerminateHandler);

    CDInstallAltStackForCurrentThread();
    struct sigaction sa;
    memset(&sa, 0, sizeof(sa));
    sa.sa_sigaction = CDSignalCrashInfoHandler;
    sigemptyset(&sa.sa_mask);
    sa.sa_flags = SA_RESETHAND | SA_ONSTACK | SA_SIGINFO;
    int sigs[] = { SIGSEGV, SIGBUS, SIGTRAP, SIGABRT, SIGILL, SIGFPE };
    for (size_t i = 0; i < sizeof(sigs) / sizeof(sigs[0]); ++i) {
        sigaction(sigs[i], &sa, NULL);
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
    [out appendFormat:@"=== ChessDaD v1.0.39 Diagnostic Report (%@) ===\n", CDTimestampNow()];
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

    // 3b. Safe mode (crash-loop guard)
    [out appendString:@"--- Safe Mode (crash-loop guard) ---\n"];
    NSArray<NSString *> *safeApps = [CDLogger safeModeBundleIDsWithJailbreakRoot:jbRoot];
    if (safeApps.count) {
        for (NSString *b in safeApps) {
            NSString *stage = CDReadSmall([CDGuardDir(jbRoot) stringByAppendingPathComponent:[NSString stringWithFormat:@"safemode-%@.txt", b]]);
            [out appendFormat:@"SAFE MODE: %@ (previous crash at stage %@)\n", b, stage.length ? stage : @"unknown"];
        }
    } else {
        [out appendString:@"No app is in safe mode.\n"];
    }
    [out appendString:@"\n"];

    // 3b2. Adaptive strategy profiles
    @try {
        NSString *prof = [CDAppProfile reportWithJailbreakRoot:jbRoot];
        if (prof.length) [out appendString:prof];
    } @catch (NSException *e) {
        [out appendFormat:@"--- Adaptive Strategy ---\n(error: %@)\n\n", e];
    }

    // 3c. Discovered apps summary (uses one-time cache — never rescans 500+ apps on log export)
    @try {
#ifdef __APPLE__
        CDAppDiscovery *disc = [CDAppDiscovery systemDiscoveryWithJailbreakRoot:jbRoot];
#else
        const char *envRoot = getenv("CHESSDAD_APP_ROOT");
        NSString *jbForApps = jbRoot.length ? jbRoot : @"/tmp/chessdad-log-fallback";
        NSString *appRoot = (envRoot && *envRoot) ? [NSString stringWithUTF8String:envRoot]
            : [[jbForApps stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"root"];
        CDAppDiscovery *disc = [CDAppDiscovery discoveryWithJailbreakRoot:jbForApps applicationRoot:appRoot];
#endif
        NSString *inv = [disc cachedAppsSummaryReport];
        if (inv.length) [out appendFormat:@"%@\n", inv];
    } @catch (NSException *e) {
        [out appendFormat:@"--- Discovered Apps ---\n(error: %@)\n\n", e];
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



#pragma mark - Crash-loop guard / safe mode

static NSString *CDGuardDir(NSString *jbRoot) {
    return CDResolveJB(jbRoot, @"var/mobile/Library/ChessDaD/diag");
}
static NSString *CDSanitizeBundle(NSString *bid) {
    NSMutableString *o = [NSMutableString string];
    NSString *s = bid.length ? bid : @"unknown";
    for (NSUInteger i = 0; i < s.length && i < 200; i++) {
        unichar c = [s characterAtIndex:i];
        BOOL ok = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '.' || c == '-' || c == '_';
        [o appendFormat:@"%C", ok ? c : (unichar)'_'];
    }
    return o;
}
static NSString *CDMarkerPath(NSString *jbRoot, NSString *bid) {
    return [CDGuardDir(jbRoot) stringByAppendingPathComponent:[NSString stringWithFormat:@"inprogress-%@.txt", CDSanitizeBundle(bid)]];
}
static NSString *CDSafeModePath(NSString *jbRoot, NSString *bid) {
    return [CDGuardDir(jbRoot) stringByAppendingPathComponent:[NSString stringWithFormat:@"safemode-%@.txt", CDSanitizeBundle(bid)]];
}
static BOOL CDWriteSync(NSString *path, NSString *text, BOOL doFsync) {
    const char *fsPath = path.fileSystemRepresentation;
    int fd = open(fsPath, O_WRONLY | O_CREAT | O_TRUNC, 0666);
    if (fd < 0 && errno == ENOENT) {
        NSString *dir = [path stringByDeletingLastPathComponent];
        [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
        chmod(dir.fileSystemRepresentation, 0777);
        fd = open(fsPath, O_WRONLY | O_CREAT | O_TRUNC, 0666);
    }
    if (fd < 0) return NO;
    NSData *d = [text dataUsingEncoding:NSUTF8StringEncoding] ?: [NSData data];
    const char *p = (const char *)d.bytes;
    size_t left = d.length;
    while (left > 0) {
        ssize_t n = write(fd, p, left);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) break;
        p += n; left -= (size_t)n;
    }
    fchmod(fd, 0666);
    if (doFsync) (void)fsync(fd);
    close(fd);
    return left == 0;
}
static NSString *CDReadSmall(NSString *path) {
    NSString *s = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:NULL];
    return [s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}



+ (void)markStageInProgress:(NSString *)stage bundleID:(NSString *)bundleID {
    // Kernel page cache persists written bytes across process crashes (SIGSEGV/SIGABRT),
    // so skipping fsync() eliminates ~16 APFS stalls/sec on the main thread without losing crash tracking.
    @try { CDWriteSync(CDMarkerPath(nil, bundleID), [NSString stringWithFormat:@"%@\n", stage ?: @"unknown"], NO); } @catch (NSException *e) { (void)e; }
}
+ (void)clearStageMarkerForBundleID:(NSString *)bundleID {
    @try { unlink(CDMarkerPath(nil, bundleID).fileSystemRepresentation); } @catch (NSException *e) { (void)e; }
}
+ (NSString *)evaluateCrashLoopForBundleID:(NSString *)bundleID {
    @try {
        NSString *marker = CDMarkerPath(nil, bundleID);
        if (access(marker.fileSystemRepresentation, F_OK) != 0) return nil;
        NSString *stage = CDReadSmall(marker);
        if (!stage.length) stage = @"unknown";
        CDWriteSync(CDSafeModePath(nil, bundleID), [NSString stringWithFormat:@"%@\n", stage], YES);
        unlink(marker.fileSystemRepresentation);
        return stage;
    } @catch (NSException *e) { (void)e; return nil; }
}
+ (NSString *)consumeCrashMarkerForBundleID:(NSString *)bundleID {
    @try {
        NSString *marker = CDMarkerPath(nil, bundleID);
        if (access(marker.fileSystemRepresentation, F_OK) != 0) return nil;
        NSString *stage = CDReadSmall(marker);
        unlink(marker.fileSystemRepresentation);
        return stage.length ? stage : @"unknown";
    } @catch (NSException *e) { (void)e; return nil; }
}
+ (BOOL)isSafeModeForBundleID:(NSString *)bundleID {
    return access(CDSafeModePath(nil, bundleID).fileSystemRepresentation, F_OK) == 0;
}
+ (NSString *)safeModeStageForBundleID:(NSString *)bundleID {
    return CDReadSmall(CDSafeModePath(nil, bundleID));
}
+ (void)resetSafeModeForBundleID:(NSString *)bundleID {
    unlink(CDSafeModePath(nil, bundleID).fileSystemRepresentation);
    unlink(CDMarkerPath(nil, bundleID).fileSystemRepresentation);
}
+ (NSArray<NSString *> *)safeModeBundleIDsWithJailbreakRoot:(NSString *)jbRoot {
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *f in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:CDGuardDir(jbRoot) error:NULL]) {
        if ([f hasPrefix:@"safemode-"] && [f hasSuffix:@".txt"]) {
            [out addObject:[f substringWithRange:NSMakeRange(9, f.length - 13)]];
        }
    }
    return out;
}
+ (void)resetAllSafeModesWithJailbreakRoot:(NSString *)jbRoot {
    NSString *dir = CDGuardDir(jbRoot);
    for (NSString *f in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:NULL]) {
        if ([f hasPrefix:@"safemode-"] || [f hasPrefix:@"inprogress-"]) {
            unlink([dir stringByAppendingPathComponent:f].fileSystemRepresentation);
        }
    }
}

@end

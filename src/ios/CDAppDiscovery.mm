#import "CDAppDiscovery.h"
#include <fcntl.h>
#include <spawn.h>
#include <sys/wait.h>
#include <unistd.h>
#include <sys/stat.h>
#include <sys/file.h>
#include <errno.h>
#include <stdlib.h>
#include <string.h>
#include <dlfcn.h>
#include <vector>
#include <string>
#ifdef __APPLE__
#include <roothide.h>
#include <objc/message.h>
#endif

static NSString *S(id d, NSString *key) {
    if (![d isKindOfClass:[NSDictionary class]]) return @"";
    id v = [(NSDictionary *)d objectForKey:key];
    return [v isKindOfClass:[NSString class]] ? v : @"";
}
static NSString *Norm(NSString *s) {
    NSMutableString *o = [NSMutableString string];
    NSString *l = [s lowercaseString];
    for (NSUInteger i=0;i<l.length;i++) {
        unichar c=[l characterAtIndex:i];
        if ((c>='a'&&c<='z')||(c>='0'&&c<='9')) [o appendFormat:@"%C",c];
    }
    return o;
}
static BOOL Has(NSString *s, NSString *p) { return [s rangeOfString:p].location != NSNotFound; }
static BOOL ValidBundleID(NSString *s) {
    // Accept unusual bundle identifiers (Unicode letters, etc.). Only reject empty, overlong,
    // path separators, "..", and control characters (which could break plist/filter handling).
    if (![s isKindOfClass:[NSString class]] || s.length < 1 || s.length > 255) return NO;
    if ([s containsString:@".."] || [s containsString:@"/"]) return NO;
    for (NSUInteger i = 0; i < s.length; i++) {
        unichar c = [s characterAtIndex:i];
        if (c < 0x20 || c == 0x7f) return NO;
    }
    return YES;
}
static BOOL ValidReverseDNSID(NSString *s) {
    if (![s isKindOfClass:[NSString class]] || s.length < 3 || s.length > 255) return NO;
    BOOL hasDot = NO;
    unichar prev = 0;
    for (NSUInteger i = 0; i < s.length; i++) {
        unichar c = [s characterAtIndex:i];
        BOOL ok = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
                  (c >= '0' && c <= '9') || c == '.' || c == '-' || c == '_';
        if (!ok) return NO;
        if (c == '.') {
            if (i == 0 || i + 1 == s.length || prev == '.') return NO;
            hasDot = YES;
        }
        prev = c;
    }
    return hasDot;
}
static NSDictionary *ReadDict(NSString *path) {
    if(!path.length)return nil;
    @try {
        NSData *data=[NSData dataWithContentsOfFile:path];
        if(!data)return nil;
        id d=[NSPropertyListSerialization propertyListWithData:data
            options:NSPropertyListImmutable format:NULL error:NULL];
        return [d isKindOfClass:[NSDictionary class]]?d:nil;
    } @catch(NSException *e) { (void)e; return nil; }
}
// When this process cannot read an app's Info.plist (sandbox/permissions), ask the root helper
// to print it. Only used for the diagnostic inventory and discovery fallback.
static NSDictionary *CDHelperReadInfo(NSString *appPath) {
#ifdef __APPLE__
    if(!appPath.length || getenv("CHESSDAD_IN_HELPER")) return nil;
    NSString *helper = jbroot(@"/usr/libexec/chessdad-helper");
    if(![[NSFileManager defaultManager] isExecutableFileAtPath:helper]) return nil;
    int fds[2];
    if(pipe(fds)!=0) return nil;
    posix_spawn_file_actions_t actions;
    posix_spawn_file_actions_init(&actions);
    posix_spawn_file_actions_adddup2(&actions,fds[1],STDOUT_FILENO);
    posix_spawn_file_actions_addclose(&actions,fds[0]);
    posix_spawn_file_actions_addclose(&actions,fds[1]);
    char *argv[] = { (char *)helper.fileSystemRepresentation, (char *)"plist", (char *)appPath.fileSystemRepresentation, NULL };
    char *env[] = { (char *)"PATH=/usr/bin:/bin", NULL };
    pid_t pid=0;
    int rc=posix_spawn(&pid, helper.fileSystemRepresentation, &actions, NULL, argv, env);
    posix_spawn_file_actions_destroy(&actions);
    close(fds[1]);
    if(rc!=0){ close(fds[0]); return nil; }
    NSMutableData *data=[NSMutableData data];
    char buf[4096];
    for(;;){
        ssize_t n=read(fds[0],buf,sizeof(buf));
        if(n<0&&errno==EINTR) continue;
        if(n<=0) break;
        if(data.length < 1024*1024) [data appendBytes:buf length:(NSUInteger)n];
    }
    close(fds[0]);
    int status=0;
    while(waitpid(pid,&status,0)<0){ if(errno!=EINTR) break; }
    if(!data.length) return nil;
    id obj=[NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:NULL error:NULL];
    return [obj isKindOfClass:[NSDictionary class]] ? obj : nil;
#else
    (void)appPath;
    return nil;
#endif
}

static BOOL Fail(NSString **error,NSString *message) {
    if(error)*error=message;
    return NO;
}
static NSString *SandboxStatus(void) {
#ifdef __APPLE__
    typedef int (*sandbox_check_fn)(pid_t, const char *, int, ...);
    sandbox_check_fn fn=(sandbox_check_fn)dlsym(RTLD_DEFAULT,"sandbox_check");
    if(!fn)return @"unknown";
    int r=fn(getpid(),NULL,0);
    if(r>0)return @"yes";
    if(r==0)return @"no";
    return [NSString stringWithFormat:@"err(%d)",errno];
#else
    return @"n/a";
#endif
}
static NSString *WriteDiag(NSString *op,NSString *path,int err) {
    return [NSString stringWithFormat:@"Could not %@ binding file at %@ (errno=%d %s, uid=%u, euid=%u, sandboxed=%@)",
            op,path,err,strerror(err),(unsigned)getuid(),(unsigned)geteuid(),SandboxStatus()];
}
static BOOL WritePlist(NSString *path,NSDictionary *dict,NSString **error) {
    NSData *data=[NSPropertyListSerialization dataWithPropertyList:dict
        format:NSPropertyListXMLFormat_v1_0 options:0 error:NULL];
    if(!data)return Fail(error,@"Could not serialize the binding.");
    NSString *dir=[path stringByDeletingLastPathComponent];
    NSFileManager *fm=[NSFileManager defaultManager];
    BOOL isDir=NO;
    if(![fm fileExistsAtPath:dir isDirectory:&isDir]||!isDir) {
        if(![fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL]) {
            int err=errno?errno:EACCES;
            return Fail(error,WriteDiag(@"create directory for",path,err));
        }
    }
    NSString *templ=[dir stringByAppendingPathComponent:@".chessdad-XXXXXX"];
    std::vector<char> name(strlen(templ.fileSystemRepresentation)+1);
    strcpy(name.data(),templ.fileSystemRepresentation);
    int fd=mkstemp(name.data());
    if(fd<0)return Fail(error,WriteDiag(@"create",path,errno));
    const char *bytes=(const char *)data.bytes;
    size_t left=data.length;
    BOOL ok=YES;
    int savedErr=0;
    NSString *failedOp=@"write";
    while(left) {
        ssize_t n=write(fd,bytes,left);
        if(n<0&&errno==EINTR)continue;
        if(n<=0){ok=NO;savedErr=errno?errno:EIO;failedOp=@"write";break;}
        bytes+=n;left-=(size_t)n;
    }
    if(ok&&fchmod(fd,0644)!=0){ok=NO;savedErr=errno;failedOp=@"chmod";}
    if(ok&&geteuid()==0){(void)fchown(fd,0,(gid_t)-1);}
    if(ok&&fsync(fd)!=0){/* ignore fsync failure on virtual fs */}
    if(close(fd)!=0&&ok){ok=NO;savedErr=errno;failedOp=@"close";}
    if(ok&&rename(name.data(),path.fileSystemRepresentation)!=0){ok=NO;savedErr=errno;failedOp=@"rename";}
    if(!ok) {
        unlink(name.data());
        return Fail(error,WriteDiag(failedOp,path,savedErr?savedErr:EIO));
    }
    return YES;
}
static NSArray *Sorted(NSString *dir) {
    NSArray *a=[[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:NULL];
    return a?[a sortedArrayUsingSelector:@selector(compare:)]:@[];
}
static NSArray<NSString *> *FilterIDs(NSDictionary *filter) {
    id f=[filter objectForKey:@"Filter"];
    if(![f isKindOfClass:[NSDictionary class]])return nil;
    id b=[f objectForKey:@"Bundles"];
    if(![b isKindOfClass:[NSArray class]]||![b count])return nil;
    NSMutableArray<NSString *> *out=[NSMutableArray array];
    for(id item in (NSArray *)b) {
        if([item isKindOfClass:[NSString class]] && [(NSString *)item length]) [out addObject:(NSString *)item];
    }
    return out.count ? out : nil;
}
static NSString *FilterID(NSDictionary *filter) {
    NSArray<NSString *> *ids=FilterIDs(filter);
    return ids.count ? [ids objectAtIndex:0] : nil;
}
static NSDictionary *Find(NSArray *apps,NSString *bid) {
    if(!bid.length)return nil;
    for(NSDictionary *a in apps)if([[a objectForKey:@"bundleID"] isEqualToString:bid])return a;
    return nil;
}

@implementation CDAppDiscovery
@synthesize filterPath=_filterPath, statePath=_statePath, fallbackStatePaths=_fallbackStatePaths, scanDirectories=_scanDirectories;

+ (NSString *)sandboxStatusDescription { return SandboxStatus(); }

+ (BOOL)isValidBundleID:(NSString *)bundleID {
    return ValidBundleID(bundleID);
}

+ (BOOL)isValidReverseDNSBundleID:(NSString *)bundleID {
    return ValidReverseDNSID(bundleID);
}

+ (instancetype)discoveryWithJailbreakRoot:(NSString *)jb applicationRoot:(NSString *)appRoot {
    CDAppDiscovery *d=[[CDAppDiscovery alloc] init];
    d.filterPath=[jb stringByAppendingPathComponent:@"Library/MobileSubstrate/DynamicLibraries/ChessDaD.plist"];
    d.statePath=[jb stringByAppendingPathComponent:@"var/mobile/Library/ChessDaD/binding.plist"];
    d.fallbackStatePaths=@[
        [jb stringByAppendingPathComponent:@"Library/Application Support/ChessDaD/binding.plist"],
        [jb stringByAppendingPathComponent:@"usr/libexec/chessdad-binding.plist"]
    ];
    d.scanDirectories=@[
        [appRoot stringByAppendingPathComponent:@"var/containers/Bundle/Application"],
        [appRoot stringByAppendingPathComponent:@"Applications"],
        [appRoot stringByAppendingPathComponent:@"var/containers/Bundle/trollstore"],
        [appRoot stringByAppendingPathComponent:@"var/mobile/Containers/Bundle/Application"],
        [appRoot stringByAppendingPathComponent:@"var/jb/Applications"]
    ];
#if !__has_feature(objc_arc)
    return [d autorelease];
#else
    return d;
#endif
}

+ (instancetype)systemDiscovery { return [self systemDiscoveryWithJailbreakRoot:nil]; }

+ (instancetype)systemDiscoveryWithJailbreakRoot:(NSString *)jbRoot {
#ifdef __APPLE__
    CDAppDiscovery *d=[[CDAppDiscovery alloc] init];
    BOOL useSelf=jbRoot.length && [[NSFileManager defaultManager] fileExistsAtPath:
        [jbRoot stringByAppendingPathComponent:@"Library/MobileSubstrate/DynamicLibraries"]];
    auto jbJoin=^NSString *(NSString *rel) {
        if(useSelf)return [jbRoot stringByAppendingPathComponent:rel];
        return jbroot([@"/" stringByAppendingString:rel]);
    };
    d.filterPath=jbJoin(@"Library/MobileSubstrate/DynamicLibraries/ChessDaD.plist");
    d.statePath=jbJoin(@"var/mobile/Library/ChessDaD/binding.plist");
    d.fallbackStatePaths=@[
        jbJoin(@"Library/Application Support/ChessDaD/binding.plist"),
        jbJoin(@"usr/libexec/chessdad-binding.plist")
    ];
    NSMutableArray *dirs=[NSMutableArray array];
    for(NSString *p in @[@"/var/containers/Bundle/Application",
                         rootfs(@"/var/containers/Bundle/Application"),
                         @"/Applications",
                         rootfs(@"/Applications"),
                         jbroot(@"/Applications"),
                         // TrollStore / sideload locations (read Info.plist on disk directly)
                         rootfs(@"/var/containers/Bundle/trollstore"),
                         @"/var/containers/Bundle/trollstore",
                         rootfs(@"/var/mobile/Containers/Bundle/Application"),
                         @"/var/mobile/Containers/Bundle/Application",
                         rootfs(@"/var/jb/Applications"),
                         @"/var/jb/Applications"]) {
        if(p.length&&![dirs containsObject:p])[dirs addObject:p];
    }
    d.scanDirectories=dirs;
    return d;
#else
    (void)jbRoot;
    return nil;
#endif
}

+ (BOOL)isBlockedBundleID:(NSString *)bid {
    if(![bid isKindOfClass:[NSString class]]||!ValidBundleID(bid))return YES;
    NSString *l=bid.lowercaseString;
    // Only exclude Settings itself (where ChessDaD preferences live) and the inert placeholder ID.
    if([l isEqualToString:@"com.apple.preferences"] || [l isEqualToString:@"com.doo2h.chessdad.disabled"]) return YES;
    return NO;
}

+ (BOOL)isBlockedBundleID:(NSString *)bid executable:(NSString *)exe {
    (void)exe;
    return [self isBlockedBundleID:bid];
}

+ (BOOL)isBlockedAppAtPath:(NSString *)appPath info:(NSDictionary *)info {
    (void)appPath;
    if([info isKindOfClass:[NSDictionary class]]) {
        NSString *bid=S(info,@"CFBundleIdentifier");
        if([self isBlockedBundleID:bid]) return YES;
    }
    return NO;
}

+ (BOOL)isSystemAppPath:(NSString *)appPath {
    if(![appPath isKindOfClass:[NSString class]]||!appPath.length)return NO;
    // System and jailbreak /Applications directories (including /System/Applications and /.jbroot-.../Applications)
    if([appPath hasPrefix:@"/Applications/"]||[appPath hasPrefix:@"/System/"]||
       [appPath rangeOfString:@"/Applications/"].location!=NSNotFound) {
        return YES;
    }
    return NO;
}

+ (NSInteger)scoreForBundleID:(NSString *)bid executable:(NSString *)exe {
    if([self isBlockedBundleID:bid executable:exe])return 0;
    NSString *b=Norm(bid),*e=Norm(exe?:@"");
    for(NSString *known in @[@"com.chessairumble.app",@"com.chessairumble"])
        if([bid.lowercaseString isEqualToString:known])return 100;
    if([e isEqualToString:@"chessairumble"])return 90;
    if(Has(b,@"chessairumble"))return 85;
    if(Has(e,@"chessairumble"))return 80;
    if(Has(b,@"chess")&&Has(b,@"rumble"))return 75;
    if(Has(e,@"chess")&&Has(e,@"rumble"))return 70;
    if((Has(b,@"chess")||Has(e,@"chess"))&&(Has(b,@"rumble")||Has(e,@"rumble")))return 65;
    if(Has(b,@"chess"))return 40;
    if(Has(e,@"chess"))return 35;
    if(Has(b,@"rumble")||Has(e,@"rumble"))return 15;
    return 0;
}

+ (BOOL)isRuntimeTarget:(NSString *)bid executable:(NSString *)exe filter:(NSDictionary *)filter {
    return [self isRuntimeTarget:bid executable:exe filter:filter state:nil];
}

+ (BOOL)isRuntimeTarget:(NSString *)bid executable:(NSString *)exe filter:(NSDictionary *)filter state:(NSDictionary *)state {
    (void)exe;
    if([self isBlockedBundleID:bid])return NO;
    NSArray<NSString *> *filterIDs=filter ? FilterIDs(filter) : nil;
    NSString *stateID=S(state,@"BundleID");
    BOOL stateValid=(stateID.length && ![self isBlockedBundleID:stateID]);
    BOOL hasActiveFilter=NO;
    if(filterIDs.count) {
        for(NSString *bound in filterIDs) {
            if(![self isBlockedBundleID:bound] && ![bound isEqualToString:@"com.doo2h.chessdad.disabled"]) {
                hasActiveFilter=YES;
                if([bound isEqualToString:bid]) return YES;
            }
        }
    }
    if(stateValid) {
        if([stateID isEqualToString:bid]) return YES;
        if(!hasActiveFilter) return NO;
    }
    if(filter) {
        // Filter plist was readable: only activate for bundles listed in it (never for inert disabled filter).
        return NO;
    }
    // Neither filter nor state plist was readable (e.g., strict app sandbox):
    // trust MobileSubstrate/ElleKit injection instead of dropping apps via a score heuristic.
    return YES;
}

static NSString *NormalizeAppPath(NSString *p) {
    if (![p isKindOfClass:[NSString class]] || !p.length) return @"";
    // Strip doubled roothide jbroot prefix: /.jbroot-<HEX>/var/containers/Bundle/Application/... -> /var/containers/Bundle/Application/...
    NSRange jbRange = [p rangeOfString:@"/.jbroot-"];
    if (jbRange.location != NSNotFound) {
        NSRange tail = [p rangeOfString:@"/var/containers/Bundle/Application/"
                                options:0
                                  range:NSMakeRange(jbRange.location, p.length - jbRange.location)];
        if (tail.location != NSNotFound) {
            return [p substringFromIndex:tail.location];
        }
    }
    return p;
}

- (void)addApp:(NSString *)app to:(NSMutableArray *)out seen:(NSMutableSet *)seen {
    app = NormalizeAppPath(app);
    NSDictionary *info=ReadDict([app stringByAppendingPathComponent:@"Info.plist"]);
    if(!info) info=CDHelperReadInfo(app);
    if(!info)return;
    NSString *bid=S(info,@"CFBundleIdentifier");
    NSString *exe=S(info,@"CFBundleExecutable");
    if([CDAppDiscovery isBlockedAppAtPath:app info:info])return;
    NSString *seenKey=bid.length?bid.lowercaseString:[@"path:" stringByAppendingString:app.lowercaseString];
    if([seen containsObject:seenKey])return;
    NSString *packageType=S(info,@"CFBundlePackageType");
    if(packageType.length&&![packageType isEqualToString:@"APPL"])return;
    [seen addObject:seenKey];

    NSInteger score=[CDAppDiscovery scoreForBundleID:bid executable:exe];

    // Presentation only: these values never affect discovery, selection eligibility or blocking.
    NSString *display=S(info,@"CFBundleDisplayName");
    if(!display.length)display=S(info,@"CFBundleName");
    if(!display.length)display=bid;

    NSString *icon=@"";
    NSMutableArray *iconNames=[NSMutableArray array];
    for(NSString *key in @[@"CFBundleIcons",@"CFBundleIcons~ipad"]) {
        id icons=[info objectForKey:key];
        if([icons isKindOfClass:[NSDictionary class]]) {
            id primary=[icons objectForKey:@"CFBundlePrimaryIcon"];
            if([primary isKindOfClass:[NSDictionary class]]) {
                id files=[primary objectForKey:@"CFBundleIconFiles"];
                if([files isKindOfClass:[NSArray class]])
                    for(id f in [files reverseObjectEnumerator])
                        if([f isKindOfClass:[NSString class]])[iconNames addObject:f];
            }
        }
    }
    id old=[info objectForKey:@"CFBundleIconFiles"];
    if([old isKindOfClass:[NSArray class]])
        for(id f in [old reverseObjectEnumerator])
            if([f isKindOfClass:[NSString class]])[iconNames addObject:f];
    NSString *single=S(info,@"CFBundleIconFile");
    if(single.length)[iconNames addObject:single];
    [iconNames addObjectsFromArray:@[@"AppIcon60x60",@"AppIcon",@"Icon",@"icon"]];
    NSFileManager *fm=[NSFileManager defaultManager];
    for(NSString *name in iconNames) {
        if([name containsString:@"/"]||[name containsString:@".."])continue;
        for(NSString *suffix in @[@"@3x.png",@"@2x.png",@".png",@"",@"@2x~ipad.png"]) {
            NSString *p=[app stringByAppendingPathComponent:[name stringByAppendingString:suffix]];
            BOOL dir=NO;
            if([fm fileExistsAtPath:p isDirectory:&dir]&&!dir){icon=p;break;}
        }
        if(icon.length)break;
    }
    BOOL isSystem=[CDAppDiscovery isSystemAppPath:app];
    [out addObject:@{@"bundleID":bid,@"executable":exe,@"displayName":display,
                     @"path":app,@"iconPath":icon,@"score":@(score),
                     @"isSystemApp":@(isSystem)}];
}

// Collect every *.app bundle under root, up to 3 levels deep (root/X.app, root/UUID/X.app,
// root/UUID/Wrapper/X.app, root/UUID/Payload/X.app). Reads the filesystem directly.
static void CollectApps(NSString *dir, int depth, NSMutableArray<NSString *> *found) {
    NSFileManager *fm=[NSFileManager defaultManager];
    for(NSString *entry in Sorted(dir)) {
        if([entry hasPrefix:@"."])continue;
        NSString *p=[dir stringByAppendingPathComponent:entry];
        BOOL isDir=NO;
        if(![fm fileExistsAtPath:p isDirectory:&isDir]||!isDir)continue;
        if([entry hasSuffix:@".app"]) {
            if(![found containsObject:p])[found addObject:p];
            continue;
        }
        if([entry hasPrefix:@".jbroot-"])continue; // jailbreak root lives inside the Application container
        if(depth<3)CollectApps(p,depth+1,found);
    }
}

- (NSArray<NSString *> *)allAppBundlePaths {
    NSMutableArray<NSString *> *found=[NSMutableArray array];
    for(NSString *root in self.scanDirectories) CollectApps(root,1,found);
#ifdef __APPLE__
    @try {
        dlopen("/System/Library/Frameworks/CoreServices.framework/CoreServices", RTLD_LAZY);
        Class wsCls = NSClassFromString(@"LSApplicationWorkspace");
        SEL defSel = NSSelectorFromString(@"defaultWorkspace");
        SEL allSel = NSSelectorFromString(@"allInstalledApplications");
        if (wsCls && [wsCls respondsToSelector:defSel]) {
            id ws = ((id (*)(id, SEL))objc_msgSend)(wsCls, defSel);
            if (ws && [ws respondsToSelector:allSel]) {
                id list = ((id (*)(id, SEL))objc_msgSend)(ws, allSel);
                if ([list isKindOfClass:[NSArray class]]) {
                    SEL urlSel = NSSelectorFromString(@"bundleURL");
                    for (id proxy in (NSArray *)list) {
                        if (![proxy respondsToSelector:urlSel]) continue;
                        id u = ((id (*)(id, SEL))objc_msgSend)(proxy, urlSel);
                        if ([u isKindOfClass:[NSURL class]]) {
                            NSString *bp = NormalizeAppPath([(NSURL *)u path]);
                            if (bp.length && [bp hasSuffix:@".app"] && ![found containsObject:bp]) [found addObject:bp];
                        }
                    }
                }
            }
        }
    } @catch (NSException *e) { (void)e; }
#endif
    return found;
}

static NSMutableDictionary<NSString *, NSArray<NSDictionary *> *> *CDAppsMemoryCache(void) {
    static NSMutableDictionary<NSString *, NSArray<NSDictionary *> *> *cache = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cache = [[NSMutableDictionary alloc] init];
    });
    return cache;
}

- (NSString *)appsCacheKey {
    NSString *st = self.statePath ?: @"";
    NSString *dirs = self.scanDirectories.count ? [self.scanDirectories componentsJoinedByString:@"|"] : @"";
    return [NSString stringWithFormat:@"%@::%@", st, dirs];
}

- (NSArray<NSString *> *)appsCachePaths {
    NSMutableArray<NSString *> *paths = [NSMutableArray array];
    for (NSString *sp in [self allStatePaths]) {
        NSString *dir = [sp stringByDeletingLastPathComponent];
        if (!dir.length) continue;
        NSString *p = [dir stringByAppendingPathComponent:@"apps-cache.plist"];
        if (![paths containsObject:p]) [paths addObject:p];
    }
    return paths;
}

- (NSArray<NSDictionary *> *)readAppsDiskCache {
    NSString *wantKey = [self appsCacheKey];
    for (NSString *p in [self appsCachePaths]) {
        NSDictionary *d = ReadDict(p);
        if (![d isKindOfClass:[NSDictionary class]]) continue;
        if (![[d objectForKey:@"version"] isEqual:@2]) continue;
        NSString *k = S(d, @"key");
        if (k.length && ![k isEqualToString:wantKey]) continue;
        id list = [d objectForKey:@"apps"];
        if ([list isKindOfClass:[NSArray class]] && [(NSArray *)list count] > 0) {
            return (NSArray<NSDictionary *> *)list;
        }
    }
    return nil;
}

- (void)writeAppsDiskCache:(NSArray<NSDictionary *> *)apps {
    if (!apps.count) return;
    NSDictionary *payload = @{
        @"version": @2,
        @"key": [self appsCacheKey] ?: @"",
        @"savedAt": @([[NSDate date] timeIntervalSince1970]),
        @"apps": apps
    };
    for (NSString *p in [self appsCachePaths]) {
        if (WritePlist(p, payload, NULL)) break;
    }
}

- (NSArray<NSDictionary *> *)cachedAppsIfPresent {
    NSString *key = [self appsCacheKey];
    @synchronized([CDAppDiscovery class]) {
        NSArray<NSDictionary *> *mem = [CDAppsMemoryCache() objectForKey:key];
        if (mem.count) return mem;
    }
    NSArray<NSDictionary *> *disk = [self readAppsDiskCache];
    if (disk.count) {
        @synchronized([CDAppDiscovery class]) {
            [CDAppsMemoryCache() setObject:disk forKey:key];
        }
        return disk;
    }
    return nil;
}

- (BOOL)hasCachedApps {
    return [self cachedAppsIfPresent] != nil;
}

- (void)invalidateAppsCache {
    NSString *key = [self appsCacheKey];
    @synchronized([CDAppDiscovery class]) {
        [CDAppsMemoryCache() removeObjectForKey:key];
    }
    for (NSString *p in [self appsCachePaths]) {
        unlink(p.fileSystemRepresentation);
    }
}

- (NSArray<NSDictionary *> *)scanAllAvailableApps {
    NSMutableArray *out=[NSMutableArray array];
    NSMutableSet *seen=[NSMutableSet set];
    for(NSString *p in [self allAppBundlePaths]) [self addApp:p to:out seen:seen];
    for(NSUInteger i=1;i<out.count;i++) {
        NSDictionary *item=[out objectAtIndex:i];
        NSUInteger j=i;
        while(j>0) {
            NSDictionary *prev=[out objectAtIndex:j-1];
            NSInteger a=[[item objectForKey:@"score"] integerValue],b=[[prev objectForKey:@"score"] integerValue];
            BOOL before=a>b||(a==b&&[[item objectForKey:@"bundleID"] compare:[prev objectForKey:@"bundleID"]]==NSOrderedAscending);
            if(!before)break;
            [out replaceObjectAtIndex:j withObject:prev];
            --j;
        }
        [out replaceObjectAtIndex:j withObject:item];
    }
    return out;
}

- (NSArray<NSDictionary *> *)availableAppsForceRefresh:(BOOL)forceRefresh {
    if (!forceRefresh) {
        NSArray<NSDictionary *> *cached = [self cachedAppsIfPresent];
        if (cached) return cached;
    } else {
        [self invalidateAppsCache];
    }
    NSArray<NSDictionary *> *scanned = [self scanAllAvailableApps];
    if (scanned.count) {
        NSString *key = [self appsCacheKey];
        @synchronized([CDAppDiscovery class]) {
            [CDAppsMemoryCache() setObject:scanned forKey:key];
        }
        [self writeAppsDiskCache:scanned];
    }
    return scanned;
}

- (NSArray<NSDictionary *> *)availableApps {
    return [self availableAppsForceRefresh:NO];
}

+ (NSString *)hiddenReasonForAppAtPath:(NSString *)appPath info:(NSDictionary *)info {
    if(![info isKindOfClass:[NSDictionary class]]) {
        info = CDHelperReadInfo(appPath);
        if(![info isKindOfClass:[NSDictionary class]]) return @"hidden: Info.plist missing or unreadable (also unreadable via root helper)";
    }
    NSString *bid=S(info,@"CFBundleIdentifier");
    if(!bid.length)return @"hidden: missing CFBundleIdentifier";
    if(!ValidBundleID(bid))return @"hidden: invalid CFBundleIdentifier (path characters)";
    NSString *l=bid.lowercaseString;
    if([l isEqualToString:@"com.apple.preferences"])return @"excluded: ChessDaD settings live here";
    if([l isEqualToString:@"com.doo2h.chessdad.disabled"])return @"excluded: inert placeholder";
    NSString *packageType=S(info,@"CFBundlePackageType");
    if(packageType.length&&![packageType isEqualToString:@"APPL"])
        return [NSString stringWithFormat:@"hidden: CFBundlePackageType %@ (not APPL)",packageType];
    return nil;
}

- (NSArray<NSDictionary *> *)appInventory {
    NSMutableArray *out=[NSMutableArray array];
    NSMutableDictionary<NSString *,NSString *> *firstPathByID=[NSMutableDictionary dictionary];
    NSArray *visible=[self availableApps];
    NSMutableSet *visiblePaths=[NSMutableSet set];
    for(NSDictionary *a in visible) if([a objectForKey:@"path"])[visiblePaths addObject:[a objectForKey:@"path"]];
    for(NSString *raw in [self allAppBundlePaths]) {
        NSString *app=NormalizeAppPath(raw);
        NSDictionary *info=ReadDict([app stringByAppendingPathComponent:@"Info.plist"]);
        NSString *bid=S(info,@"CFBundleIdentifier");
        NSString *reason=[CDAppDiscovery hiddenReasonForAppAtPath:app info:info];
        if(!reason && bid.length) {
            NSString *k=bid.lowercaseString;
            NSString *first=[firstPathByID objectForKey:k];
            if(first && ![first isEqualToString:app]) reason=[NSString stringWithFormat:@"merged: same app also at %@",first];
            else if(!first) [firstPathByID setObject:app forKey:k];
        }
        if(!reason && ![visiblePaths containsObject:app]) reason=@"hidden: not in picker list (unknown)";
        NSString *display=S(info,@"CFBundleDisplayName");
        if(!display.length)display=S(info,@"CFBundleName");
        [out addObject:@{
            @"path":app?:@"",
            @"bundleID":bid?:@"",
            @"displayName":S(info,@"CFBundleDisplayName"),
            @"bundleName":S(info,@"CFBundleName"),
            @"executable":S(info,@"CFBundleExecutable"),
            @"section":[CDAppDiscovery isSystemAppPath:app]?@"system":@"user",
            @"status":reason?:@"shown",
        }];
        (void)display;
    }
    return out;
}

- (NSString *)discoveredAppsReport {
    NSArray *inv=[self appInventory];
    NSMutableString *s=[NSMutableString stringWithFormat:@"--- Discovered Apps (%lu found) ---\n",(unsigned long)inv.count];
    NSUInteger shown=0;
    for(NSDictionary *a in inv) {
        if([[a objectForKey:@"status"] isEqualToString:@"shown"])shown++;
        [s appendFormat:@"[%@] %@ | id=%@ | display=%@ | name=%@ | exe=%@ | %@\n  path=%@\n",
            [[a objectForKey:@"section"] isEqualToString:@"system"]?@"system":@"user",
            [a objectForKey:@"status"],
            [[a objectForKey:@"bundleID"] length]?[a objectForKey:@"bundleID"]:@"(none)",
            [[a objectForKey:@"displayName"] length]?[a objectForKey:@"displayName"]:@"(none)",
            [[a objectForKey:@"bundleName"] length]?[a objectForKey:@"bundleName"]:@"(none)",
            [[a objectForKey:@"executable"] length]?[a objectForKey:@"executable"]:@"(none)",
            @"", [a objectForKey:@"path"]];
    }
    [s appendFormat:@"Shown in picker: %lu / %lu\n",(unsigned long)shown,(unsigned long)inv.count];
    for(NSString *root in self.scanDirectories) [s appendFormat:@"scan root: %@%@\n",root,
        [[NSFileManager defaultManager] fileExistsAtPath:root]?@"":@" (missing)"];
    return s;
}

- (NSString *)cachedAppsSummaryReport {
    NSMutableString *s = [NSMutableString stringWithString:@"--- Discovered Apps (Cached Summary — Zero Rescan) ---\n"];
    NSDictionary *cur = [self currentApp];
    if (cur) {
        [s appendFormat:@"Target app: %@ (%@) path=%@\n",
         cur[@"displayName"] ?: @"(none)", cur[@"bundleID"] ?: @"(none)", cur[@"path"] ?: @""];
    } else {
        [s appendString:@"Target app: (none)\n"];
    }
    NSArray<NSDictionary *> *cached = [self cachedAppsIfPresent];
    if (cached.count) {
        NSUInteger userCount = 0, sysCount = 0;
        NSMutableArray<NSString *> *chessApps = [NSMutableArray array];
        for (NSDictionary *a in cached) {
            BOOL sys = [[a objectForKey:@"isSystemApp"] boolValue] || [CDAppDiscovery isSystemAppPath:[a objectForKey:@"path"]];
            if (sys) sysCount++; else userCount++;
            if ([[a objectForKey:@"score"] integerValue] >= 35) {
                [chessApps addObject:[NSString stringWithFormat:@"%@ (%@)", a[@"displayName"] ?: @"", a[@"bundleID"] ?: @""]];
            }
        }
        [s appendFormat:@"Cached apps: %lu total (%lu user, %lu system)\n",
         (unsigned long)cached.count, (unsigned long)userCount, (unsigned long)sysCount];
        if (chessApps.count) {
            [s appendFormat:@"Chess apps: %@\n", [chessApps componentsJoinedByString:@", "]];
        }
    } else {
        [s appendString:@"Apps cache: not populated yet (open Target Application once to build cache)\n"];
    }
    return s;
}

- (NSArray<NSString *> *)allStatePaths {
    NSMutableArray *paths=[NSMutableArray array];
    if(self.statePath.length)[paths addObject:self.statePath];
    for(NSString *p in self.fallbackStatePaths) {
        if(p.length&&![paths containsObject:p])[paths addObject:p];
    }
    return paths;
}

- (NSDictionary *)readState {
    for(NSString *p in [self allStatePaths]) {
        NSDictionary *d=ReadDict(p);
        if(d&&S(d,@"BundleID").length)return d;
    }
    return nil;
}

- (NSString *)activeStatePath {
    for(NSString *p in [self allStatePaths]) {
        NSDictionary *d=ReadDict(p);
        if(d&&S(d,@"BundleID").length)return p;
    }
    return self.statePath;
}

- (void)clearAllStateFiles {
    for(NSString *p in [self allStatePaths]) {
        unlink(p.fileSystemRepresentation);
    }
}

- (NSString *)legacyPreviousFilterPath {
    NSString *base=[self.filterPath stringByDeletingLastPathComponent]; // DynamicLibraries
    base=[base stringByDeletingLastPathComponent]; // MobileSubstrate
    base=[base stringByDeletingLastPathComponent]; // Library
    base=[base stringByDeletingLastPathComponent]; // jbroot
    return [base stringByAppendingPathComponent:@"usr/libexec/chessdad-previous-filter.plist"];
}

- (NSString *)currentBundleID {
    NSDictionary *state=[self readState];
    NSString *stateID=S(state,@"BundleID");
    NSString *filterID=FilterID(ReadDict(self.filterPath));
    BOOL filterValid=filterID.length && ![CDAppDiscovery isBlockedBundleID:filterID];
    BOOL stateValid=stateID.length && ![CDAppDiscovery isBlockedBundleID:stateID];
    if(filterValid) {
        if(stateValid && ![filterID isEqualToString:stateID]) {
            if([filterID isEqualToString:@"com.doo2h.chessdad.disabled"])
                return stateID;
        }
        return filterID;
    }
    if(stateValid)return stateID;
    return nil;
}

- (BOOL)isAutomatic {
    NSDictionary *state=[self readState];
    NSString *stateID=S(state,@"BundleID");
    if(!stateID.length||[CDAppDiscovery isBlockedBundleID:stateID])return YES;
    return ![[state objectForKey:@"Manual"] isKindOfClass:[NSNumber class]] || ![[state objectForKey:@"Manual"] boolValue];
}

// O(1) lookup for the currently bound app — never triggers a full 500-app filesystem scan!
- (NSDictionary *)currentApp {
    NSString *bid = [self currentBundleID];
    if (!bid.length) return nil;
    NSArray<NSDictionary *> *cached = [self cachedAppsIfPresent];
    if (cached.count) {
        NSDictionary *found = Find(cached, bid);
        if (found) return found;
    }
    NSDictionary *state = [self readState];
    NSString *appPath = NormalizeAppPath(S(state, @"AppPath"));
    if (appPath.length) {
        NSMutableArray *one = [NSMutableArray array];
        NSMutableSet *seen = [NSMutableSet set];
        [self addApp:appPath to:one seen:seen];
        if (one.count) return [one objectAtIndex:0];
    }
#ifdef __APPLE__
    @try {
        dlopen("/System/Library/Frameworks/CoreServices.framework/CoreServices", RTLD_LAZY);
        Class proxyCls = NSClassFromString(@"LSApplicationProxy");
        SEL sel = NSSelectorFromString(@"applicationProxyForIdentifier:");
        if (proxyCls && [proxyCls respondsToSelector:sel]) {
            id proxy = ((id (*)(id, SEL, NSString *))objc_msgSend)(proxyCls, sel, bid);
            SEL urlSel = NSSelectorFromString(@"bundleURL");
            if (proxy && [proxy respondsToSelector:urlSel]) {
                id u = ((id (*)(id, SEL))objc_msgSend)(proxy, urlSel);
                if ([u isKindOfClass:[NSURL class]] && [(NSURL *)u path].length) {
                    NSMutableArray *one = [NSMutableArray array];
                    NSMutableSet *seen = [NSMutableSet set];
                    [self addApp:[(NSURL *)u path] to:one seen:seen];
                    if (one.count) return [one objectAtIndex:0];
                }
            }
        }
    } @catch (NSException *e) { (void)e; }
#endif
    NSString *exe = S(state, @"Executable");
    return @{
        @"bundleID": bid,
        @"executable": exe ?: @"",
        @"displayName": bid,
        @"path": appPath ?: @"",
        @"iconPath": @"",
        @"score": @([CDAppDiscovery scoreForBundleID:bid executable:exe]),
        @"isSystemApp": @([CDAppDiscovery isSystemAppPath:appPath])
    };
}

- (int)lock {
    for(NSString *candidate in @[[self.filterPath stringByDeletingLastPathComponent],
                                 [self.statePath stringByDeletingLastPathComponent]]) {
        int fd=open(candidate.fileSystemRepresentation,O_RDONLY);
        if(fd>=0) {
            while(flock(fd,LOCK_EX)!=0) {
                if(errno==EINTR)continue;
                close(fd);fd=-1;break;
            }
            if(fd>=0)return fd;
        }
    }
    return -1;
}
- (void)unlock:(int)fd {if(fd>=0){flock(fd,LOCK_UN);close(fd);}}

- (BOOL)writeState:(NSDictionary *)state writtenPath:(NSString **)writtenPath error:(NSString **)error {
    NSMutableArray *errors=[NSMutableArray array];
    for(NSString *p in [self allStatePaths]) {
        NSDictionary *existing=ReadDict(p);
        if([existing isEqualToDictionary:state]) {
            if(writtenPath)*writtenPath=p;
            return YES;
        }
        NSString *err=nil;
        if(WritePlist(p,state,&err)) {
            if(writtenPath)*writtenPath=p;
            return YES;
        }
        if(err)[errors addObject:err];
    }
    return Fail(error,errors.count?[errors componentsJoinedByString:@"; "]:@"Could not write state file.");
}

- (BOOL)saveStateOnlyForBundleID:(NSString *)bid manual:(BOOL)manual error:(NSString **)error {
    if([CDAppDiscovery isBlockedBundleID:bid])
        return Fail(error,@"Refused: invalid or excluded bundle identifier.");
    NSDictionary *app=Find([self availableApps],bid);
    NSString *exe=app ? ([app objectForKey:@"executable"]?:@"") : @"";
    NSString *appPath=app ? ([app objectForKey:@"path"]?:@"") : @"";
    NSDictionary *state=@{@"BundleID":bid,@"Executable":exe,@"AppPath":appPath,@"Manual":@(manual)};
    return [self writeState:state writtenPath:NULL error:error];
}

- (BOOL)bind:(NSDictionary *)app manual:(BOOL)manual error:(NSString **)error {
    NSString *bid=[app objectForKey:@"bundleID"];
    NSString *exe=[app objectForKey:@"executable"]?:@"";
    NSString *appPath=[app objectForKey:@"path"]?:@"";
    if(![CDAppDiscovery isValidBundleID:bid] || [CDAppDiscovery isBlockedBundleID:bid]) {
        return Fail(error,@"Refused: invalid or excluded bundle identifier.");
    }
    NSDictionary *filter=@{@"Filter":@{@"Bundles":@[bid]}};
    NSDictionary *state=@{@"BundleID":bid,@"Executable":exe,@"AppPath":appPath,@"Manual":@(manual)};
    NSDictionary *oldFilter=ReadDict(self.filterPath);
    NSString *filterErr=nil;
    BOOL filterOK=YES;
    if(![oldFilter isEqualToDictionary:filter]) {
        filterOK=WritePlist(self.filterPath,filter,&filterErr);
    }
    NSString *stateErr=nil;
    NSString *writtenState=nil;
    BOOL stateOK=[self writeState:state writtenPath:&writtenState error:&stateErr];
    if(filterOK&&stateOK)return YES;
    if(!filterOK&&stateOK) {
        return Fail(error,[NSString stringWithFormat:@"Saved fallback state at %@, but %@",writtenState,filterErr?:@"filter write failed"]);
    }
    if(filterOK&&!stateOK) {
        return YES;
    }
    return Fail(error,[NSString stringWithFormat:@"%@; %@",stateErr?:@"state write failed",filterErr?:@"filter write failed"]);
}

- (BOOL)selectBundleID:(NSString *)bid error:(NSString **)error {
    if([CDAppDiscovery isBlockedBundleID:bid])
        return Fail(error,@"Refused: invalid or excluded bundle identifier.");
    int fd=[self lock];
    NSDictionary *app=Find([self availableApps],bid);
    if(!app) {
        // Even if the app was not returned by directory scan, allow binding by valid bundle ID if installed.
        app=@{@"bundleID":bid,@"executable":@"",@"path":@""};
    }
    BOOL ok=[self bind:app manual:YES error:error];
    [self unlock:fd];
    return ok;
}

- (NSDictionary *)resolveAutoResetManual:(BOOL)reset {
    NSArray *apps=[self availableApps];
    NSDictionary *state=[self readState];
    NSDictionary *current=nil;
    BOOL manual=NO;
    if(!reset) {
        if(state) {
            NSString *stateID=S(state,@"BundleID");
            if(stateID.length && ![CDAppDiscovery isBlockedBundleID:stateID]) {
                BOOL isManual=[[state objectForKey:@"Manual"] isKindOfClass:[NSNumber class]]&&[[state objectForKey:@"Manual"] boolValue];
                current=Find(apps,stateID);
                if(!current && isManual) {
                    // Preserve manual selection even if the app path is outside default scan roots.
                    current=@{@"bundleID":stateID,@"executable":S(state,@"Executable"),@"path":S(state,@"AppPath"),@"score":@0};
                }
                manual=current && isManual;
            }
        } else {
            NSString *legacy=FilterID(ReadDict(self.filterPath));
            NSDictionary *previous=ReadDict([self legacyPreviousFilterPath]);
            if(previous)legacy=FilterID(previous);
            if(legacy.length && ![CDAppDiscovery isBlockedBundleID:legacy]) {
                current=Find(apps,legacy);
                if(!current) {
                    current=@{@"bundleID":legacy,@"executable":@"",@"path":@"",@"score":@0};
                }
            }
        }
    }
    // Auto-discovery picks chess apps with score >= 35 when no manual selection is active.
    NSDictionary *best=apps.count ? [apps objectAtIndex:0] : nil;
    if(best&&[[best objectForKey:@"score"] integerValue]<35)best=nil;
    NSDictionary *chosen=current;
    if(!manual&&best&&(!current||[[best objectForKey:@"score"] integerValue]>[[current objectForKey:@"score"] integerValue]))
        chosen=best;
    if(chosen) {
        return @{@"action":@"bind",
                 @"bundleID":[chosen objectForKey:@"bundleID"],
                 @"executable":[chosen objectForKey:@"executable"]?:@"",
                 @"path":[chosen objectForKey:@"path"]?:@"",
                 @"manual":@(manual)};
    }
    NSString *existing=FilterID(ReadDict(self.filterPath));
    if(!reset && existing.length && ![CDAppDiscovery isBlockedBundleID:existing]) {
        return @{@"action":@"keep",
                 @"bundleID":existing,
                 @"executable":state?S(state,@"Executable"):@"",
                 @"path":state?S(state,@"AppPath"):@"",
                 @"manual":@(NO)};
    }
    return @{@"action":@"disable",
             @"bundleID":@"com.doo2h.chessdad.disabled",
             @"executable":@"",
             @"path":@"",
             @"manual":@(NO)};
}

- (BOOL)autoDiscover:(NSString **)error resetManual:(BOOL)reset {
    int fd=[self lock];
    NSDictionary *res=[self resolveAutoResetManual:reset];
    NSString *action=[res objectForKey:@"action"];
    BOOL ok=YES;
    if([action isEqualToString:@"bind"]) {
        NSDictionary *app=@{@"bundleID":[res objectForKey:@"bundleID"],
                            @"executable":[res objectForKey:@"executable"]?:@"",
                            @"path":[res objectForKey:@"path"]?:@""};
        ok=[self bind:app manual:[[res objectForKey:@"manual"] boolValue] error:error];
    } else if([action isEqualToString:@"disable"]) {
        [self clearAllStateFiles];
        ok=WritePlist(self.filterPath,@{@"Filter":@{@"Bundles":@[@"com.doo2h.chessdad.disabled"]}},error);
        if(error&&ok)*error=@"No supported chess application was found.";
    } else {
        NSString *keepID=[res objectForKey:@"bundleID"];
        if(keepID.length && ![CDAppDiscovery isBlockedBundleID:keepID]) {
            NSDictionary *want=@{@"Filter":@{@"Bundles":@[keepID]}};
            NSDictionary *curFilter=ReadDict(self.filterPath);
            if(![curFilter isEqualToDictionary:want]) {
                ok=WritePlist(self.filterPath,want,error);
            }
        }
        NSDictionary *state=[self readState];
        if(!state||reset) {
            NSDictionary *st=@{@"BundleID":keepID?:@"",
                               @"Executable":[res objectForKey:@"executable"]?:@"",
                               @"AppPath":[res objectForKey:@"path"]?:@"",
                               @"Manual":@(NO)};
            [self writeState:st writtenPath:NULL error:NULL];
        }
    }
    NSString *legacyPath=[self legacyPreviousFilterPath];
    if(ok&&[self readState])unlink(legacyPath.fileSystemRepresentation);
    [self unlock:fd];
    return ok;
}
@end

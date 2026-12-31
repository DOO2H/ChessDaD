#import "CDAppDiscovery.h"
#include <fcntl.h>
#include <unistd.h>
#include <sys/stat.h>
#include <sys/file.h>
#include <errno.h>
#include <stdlib.h>
#include <string.h>
#include <vector>
#include <string>
#ifdef __APPLE__
#include <roothide.h>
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
static BOOL ValidID(NSString *s) {
    if (!s.length || s.length>255) return NO;
    for (NSUInteger i=0;i<s.length;i++) {
        unichar c=[s characterAtIndex:i];
        BOOL ok=(c>='a'&&c<='z')||(c>='A'&&c<='Z')||(c>='0'&&c<='9')||c=='.'||c=='-'||c=='_';
        if(!ok)return NO;
    }
    return YES;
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
static BOOL Fail(NSString **error,NSString *message) {
    if(error)*error=message;
    return NO;
}
static BOOL WritePlist(NSString *path,NSDictionary *dict,NSString **error) {
    NSData *data=[NSPropertyListSerialization dataWithPropertyList:dict
        format:NSPropertyListXMLFormat_v1_0 options:0 error:NULL];
    if(!data)return Fail(error,@"Could not serialize the binding.");
    NSString *templ=[[path stringByDeletingLastPathComponent] stringByAppendingPathComponent:@".chessdad-XXXXXX"];
    std::vector<char> name(strlen(templ.fileSystemRepresentation)+1);
    strcpy(name.data(),templ.fileSystemRepresentation);
    int fd=mkstemp(name.data());
    if(fd<0)return Fail(error,[NSString stringWithFormat:@"Could not create binding file in %@: %s",[path stringByDeletingLastPathComponent],strerror(errno)]);
    const char *bytes=(const char *)data.bytes;
    size_t left=data.length;
    BOOL ok=YES;
    while(left) {
        ssize_t n=write(fd,bytes,left);
        if(n<0&&errno==EINTR)continue;
        if(n<=0){ok=NO;break;}
        bytes+=n;left-=(size_t)n;
    }
    if(ok&&fchmod(fd,0644)!=0)ok=NO;
    if(ok&&geteuid()==0&&fchown(fd,0,(gid_t)-1)!=0)ok=NO;
    if(ok&&fsync(fd)!=0)ok=NO;
    if(close(fd)!=0)ok=NO;
    if(ok&&rename(name.data(),path.fileSystemRepresentation)!=0)ok=NO;
    if(!ok)unlink(name.data());
    return ok?YES:Fail(error,@"Could not write the binding file.");
}
static NSArray *Sorted(NSString *dir) {
    NSArray *a=[[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:NULL];
    return a?[a sortedArrayUsingSelector:@selector(compare:)]:@[];
}
static NSString *FilterID(NSDictionary *filter) {
    id f=[filter objectForKey:@"Filter"];
    if(![f isKindOfClass:[NSDictionary class]])return nil;
    id b=[f objectForKey:@"Bundles"];
    if([b isKindOfClass:[NSArray class]]&&[b count]==1&&[[b objectAtIndex:0] isKindOfClass:[NSString class]])return [b objectAtIndex:0];
    return nil;
}
static NSDictionary *Find(NSArray *apps,NSString *bid) {
    if(!bid.length)return nil;
    for(NSDictionary *a in apps)if([[a objectForKey:@"bundleID"] isEqualToString:bid])return a;
    return nil;
}

@implementation CDAppDiscovery
@synthesize filterPath=_filterPath, statePath=_statePath, scanDirectories=_scanDirectories;

+ (instancetype)discoveryWithJailbreakRoot:(NSString *)jb applicationRoot:(NSString *)appRoot {
    CDAppDiscovery *d=[[CDAppDiscovery alloc] init];
    d.filterPath=[jb stringByAppendingPathComponent:@"Library/MobileSubstrate/DynamicLibraries/ChessDaD.plist"];
    d.statePath=[jb stringByAppendingPathComponent:@"usr/libexec/chessdad-binding.plist"];
    d.scanDirectories=@[[appRoot stringByAppendingPathComponent:@"var/containers/Bundle/Application"]];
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
    // Prefer the jailbreak root derived from the helper's own location; libroothide's jbroot()
    // can resolve to the read-only system volume in a setuid/restricted helper process.
    BOOL useSelf=jbRoot.length && [[NSFileManager defaultManager] fileExistsAtPath:
        [jbRoot stringByAppendingPathComponent:@"Library/MobileSubstrate/DynamicLibraries"]];
    d.filterPath=useSelf ? [jbRoot stringByAppendingPathComponent:@"Library/MobileSubstrate/DynamicLibraries/ChessDaD.plist"]
                         : jbroot(@"/Library/MobileSubstrate/DynamicLibraries/ChessDaD.plist");
    d.statePath=useSelf ? [jbRoot stringByAppendingPathComponent:@"usr/libexec/chessdad-binding.plist"]
                        : jbroot(@"/usr/libexec/chessdad-binding.plist");
    NSMutableArray *dirs=[NSMutableArray array];
    for(NSString *p in @[rootfs(@"/var/containers/Bundle/Application"),
                         jbroot(@"/var/containers/Bundle/Application"),
                         @"/var/containers/Bundle/Application",
                         jbroot(@"/Applications")]) {
        if(p.length&&![dirs containsObject:p])[dirs addObject:p];
    }
    d.scanDirectories=dirs;
    return d;
#else
    return nil;
#endif
}

+ (BOOL)isBlockedBundleID:(NSString *)bid {
    if(![bid isKindOfClass:[NSString class]]||!ValidID(bid))return YES;
    NSString *l=bid.lowercaseString;
    NSArray *exact=@[
        @"com.chess.iphone",@"com.chess.ipad",@"com.chess.chess",@"com.chess.chesskid",
        @"com.chessable.chessable",@"org.lichess.mobileapp",@"org.lichess.mobilev2",
        @"org.lichess.mobileapp.nightly",@"com.chess24.chess24",
        @"com.playmagnus.playmagnus",@"com.playmagnus.magnustrainer",
        @"com.chessfriends.chessonline",@"com.woodchop.chess",
        @"com.hapticapps.chess",@"com.hapticapps.ctl",@"com.miniclip.chess",
        @"com.kingsofgames.chessuniverse",@"com.kingsofgames.chessuniverseplus",
        @"com.alienforcegames.chessfusionfree",@"com.netadapt.app.redhotpawn",
        @"com.gravity.tfa",@"com.apple.springboard",@"com.apple.preferences"
    ];
    if([exact containsObject:l])return YES;
    NSArray *parts=@[@"com.chess.",@"chess.com",@"lichess",@"chess24",@"playmagnus",
        @"chesskingdom",@"socialchess",@"chessonline",@"chessfriends",@"chessuniverse",
        @"chessable",@"redhotpawn",@"com.woodchop.chess",@"com.hapticapps.chess",
        @"com.hapticapps.ctl",@"com.miniclip.chess",@"chessfusion",@"com.gravity.tfa",
        @"com.apple.",@"com.doo2h.chessdad"];
    for(NSString *p in parts)if(Has(l,p))return YES;
    if([l isEqualToString:@"com.apple"])return YES;
    NSString *n=Norm(l);
    if((Has(n,@"chess")||Has(n,@"rumble")) &&
       (Has(n,@"online")||Has(n,@"multiplayer")||Has(n,@"pvp")))return YES;
    // GRAVITY's Chess Rumble is an online multiplayer game.
    if(Has(l,@"com.gravity.")&&Has(n,@"chess"))return YES;
    return NO;
}

+ (BOOL)isBlockedBundleID:(NSString *)bid executable:(NSString *)exe {
    if([self isBlockedBundleID:bid])return YES;
    NSString *n=Norm(exe?:@"");
    for(NSString *p in @[@"lichess",@"chess24",@"playmagnus",@"chesskingdom",
                         @"socialchess",@"chessonline",@"chessfriends",@"chessuniverse",
                         @"redhotpawn",@"chessable",@"chessfusion"])
        if(Has(n,p))return YES;
    if((Has(n,@"chess")||Has(n,@"rumble"))&&
       (Has(n,@"online")||Has(n,@"multiplayer")||Has(n,@"pvp")))return YES;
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
    NSInteger score=[self scoreForBundleID:bid executable:exe];
    if(score<=0)return NO;
    if(filter) {
        NSString *bound=FilterID(filter);
        return bound&&[bound isEqualToString:bid];
    }
    // If the app sandbox cannot read the filter, accept only strong stable identifiers.
    return score>=65;
}

- (void)addApp:(NSString *)app to:(NSMutableArray *)out seen:(NSMutableSet *)seen {
    NSDictionary *info=ReadDict([app stringByAppendingPathComponent:@"Info.plist"]);
    NSString *bid=S(info,@"CFBundleIdentifier");
    NSString *exe=S(info,@"CFBundleExecutable");
    NSInteger score=[CDAppDiscovery scoreForBundleID:bid executable:exe];
    if(score<=0||[seen containsObject:bid.lowercaseString])return;
    NSString *packageType=S(info,@"CFBundlePackageType");
    if(packageType.length&&![packageType isEqualToString:@"APPL"])return;
    [seen addObject:bid.lowercaseString];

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
    [out addObject:@{@"bundleID":bid,@"executable":exe,@"displayName":display,
                     @"path":app,@"iconPath":icon,@"score":@(score)}];
}

- (NSArray<NSDictionary *> *)availableApps {
    NSMutableArray *out=[NSMutableArray array];
    NSMutableSet *seen=[NSMutableSet set];
    NSFileManager *fm=[NSFileManager defaultManager];
    for(NSString *root in self.scanDirectories) {
        for(NSString *container in Sorted(root)) {
            NSString *p=[root stringByAppendingPathComponent:container];
            BOOL dir=NO;
            if(![fm fileExistsAtPath:p isDirectory:&dir]||!dir)continue;
            if([container hasSuffix:@".app"]) {[self addApp:p to:out seen:seen];continue;}
            for(NSString *entry in Sorted(p))
                if([entry hasSuffix:@".app"])
                    [self addApp:[p stringByAppendingPathComponent:entry] to:out seen:seen];
        }
    }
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

- (NSString *)currentBundleID { return FilterID(ReadDict(self.filterPath)); }
- (BOOL)isAutomatic {
    NSDictionary *state=ReadDict(self.statePath);
    return ![[state objectForKey:@"Manual"] isKindOfClass:[NSNumber class]] || ![[state objectForKey:@"Manual"] boolValue];
}
- (NSDictionary *)currentApp { return Find([self availableApps],[self currentBundleID]); }

- (int)lock {
    NSString *dir=[self.filterPath stringByDeletingLastPathComponent];
    int fd=open(dir.fileSystemRepresentation,O_RDONLY);
    if(fd>=0) {
        while(flock(fd,LOCK_EX)!=0) {
            if(errno==EINTR)continue;
            close(fd);return -1;
        }
    }
    return fd;
}
- (void)unlock:(int)fd {if(fd>=0){flock(fd,LOCK_UN);close(fd);}}

- (BOOL)bind:(NSDictionary *)app manual:(BOOL)manual error:(NSString **)error {
    NSString *bid=[app objectForKey:@"bundleID"];
    NSString *exe=[app objectForKey:@"executable"]?:@"";
    if([CDAppDiscovery scoreForBundleID:bid executable:exe]<=0)
        return Fail(error,@"Refused: this application is blocked or is not a supported chess application.");
    NSDictionary *filter=@{@"Filter":@{@"Bundles":@[bid]}};
    NSDictionary *state=@{@"BundleID":bid,@"Executable":exe,@"Manual":@(manual)};
    NSDictionary *oldFilter=ReadDict(self.filterPath);
    NSDictionary *oldState=ReadDict(self.statePath);
    if(![oldState isEqualToDictionary:state]&&!WritePlist(self.statePath,state,error))return NO;
    if(![oldFilter isEqualToDictionary:filter]&&!WritePlist(self.filterPath,filter,error)) {
        if(oldState)WritePlist(self.statePath,oldState,NULL);
        else unlink(self.statePath.fileSystemRepresentation);
        return NO;
    }
    return YES;
}

- (BOOL)selectBundleID:(NSString *)bid error:(NSString **)error {
    if([CDAppDiscovery isBlockedBundleID:bid])
        return Fail(error,@"Refused: online chess and system applications are blocked.");
    int fd=[self lock];
    if(fd<0)return Fail(error,@"Could not lock the filter directory.");
    NSDictionary *app=Find([self availableApps],bid);
    BOOL ok=app?[self bind:app manual:YES error:error]:
        Fail(error,@"Refused: the application is not an installed, supported single-player chess application.");
    [self unlock:fd];
    return ok;
}

- (BOOL)autoDiscover:(NSString **)error resetManual:(BOOL)reset {
    int fd=[self lock];
    if(fd<0)return Fail(error,@"Could not lock the filter directory.");
    NSArray *apps=[self availableApps];
    NSDictionary *state=ReadDict(self.statePath);
    NSDictionary *current=nil;
    BOOL manual=NO;
    if(!reset) {
        if(state) {
            current=Find(apps,S(state,@"BundleID"));
            manual=current&&[[state objectForKey:@"Manual"] isKindOfClass:[NSNumber class]]&&[[state objectForKey:@"Manual"] boolValue];
        } else {
            // Migrate a binding made by v1.0.0.
            NSString *legacy=[self currentBundleID];
            NSDictionary *previous=ReadDict([[self.statePath stringByDeletingLastPathComponent]
                stringByAppendingPathComponent:@"chessdad-previous-filter.plist"]);
            if(previous)legacy=FilterID(previous);
            current=Find(apps,legacy);
        }
    }
    NSDictionary *best=apps.count ? [apps objectAtIndex:0] : nil;
    // Generic "rumble" applications can be selected manually but are not bound automatically.
    if(best&&[[best objectForKey:@"score"] integerValue]<35)best=nil;
    NSDictionary *chosen=current;
    if(!manual&&best&&(!current||[[best objectForKey:@"score"] integerValue]>[[current objectForKey:@"score"] integerValue]))
        chosen=best;

    BOOL ok=YES;
    if(chosen) {
        ok=[self bind:chosen manual:manual error:error];
    } else {
        NSString *existing=[self currentBundleID];
        // Keep a safe previous binding if a filesystem scan temporarily returns nothing.
        // Otherwise disable injection unless the filter is the harmless default.
        if(!existing||[CDAppDiscovery isBlockedBundleID:existing]) {
            ok=WritePlist(self.filterPath,@{@"Filter":@{@"Bundles":@[@"com.doo2h.chessdad.disabled"]}},error);
        } else if(!state) {
            // Preserve a legacy binding across subsequent upgrades.
            ok=WritePlist(self.statePath,@{@"BundleID":existing,@"Executable":@"",@"Manual":@(NO)},error);
        }
        if(ok&&reset&&state)
            ok=WritePlist(self.statePath,@{@"BundleID":S(state,@"BundleID"),
                @"Executable":S(state,@"Executable"),@"Manual":@(NO)},error);
        if(error&&ok)*error=@"No supported chess application was found.";
    }
    NSString *legacyPath=[[self.statePath stringByDeletingLastPathComponent]
        stringByAppendingPathComponent:@"chessdad-previous-filter.plist"];
    if(ok&&state==nil&&ReadDict(self.statePath))unlink(legacyPath.fileSystemRepresentation);
    [self unlock:fd];
    return ok;
}
@end

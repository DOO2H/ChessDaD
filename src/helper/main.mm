#include <string.h>
#import "../ios/CDAppDiscovery.h"
#import "../ios/CDLogger.h"
#include <stdio.h>
#include <stdlib.h>
#include <limits.h>
#include <unistd.h>
#include <signal.h>
#include <vector>
#include <string>
#include <fcntl.h>
#include <sys/file.h>
#ifdef __APPLE__
#include <mach-o/dyld.h>
#include <roothide.h>
#include <sys/sysctl.h>
#include <sys/proc.h>
#endif

static NSString *SelfPath(void) {
    char path[PATH_MAX]={0},resolved[PATH_MAX]={0};
#ifdef __APPLE__
    uint32_t size=sizeof(path);
    if(_NSGetExecutablePath(path,&size)!=0)return nil;
#else
    ssize_t n=readlink("/proc/self/exe",path,sizeof(path)-1);
    if(n<=0)return nil;
    path[n]=0;
#endif
    if(!realpath(path,resolved))return nil;
    return [NSString stringWithUTF8String:resolved];
}

static int StopApp(NSDictionary *app) {
    NSString *exe=[app objectForKey:@"executable"];
    NSString *bundle=[app objectForKey:@"path"];
    if(!exe.length||!bundle.length||[exe containsString:@"/"])return 1;
    NSString *expected=[bundle stringByAppendingPathComponent:exe];
    char resolved[PATH_MAX];
    if(realpath(expected.fileSystemRepresentation,resolved))
        expected=[NSString stringWithUTF8String:resolved];
    std::vector<pid_t> pids;
#ifdef __APPLE__
    int mib[3]={CTL_KERN,KERN_PROC,KERN_PROC_ALL};
    size_t len=0;
    if(sysctl(mib,3,NULL,&len,NULL,0)!=0)return 1;
    len+=32*sizeof(struct kinfo_proc);
    std::vector<struct kinfo_proc> procs(len/sizeof(struct kinfo_proc));
    len=procs.size()*sizeof(struct kinfo_proc);
    if(sysctl(mib,3,procs.data(),&len,NULL,0)!=0)return 1;
    for(size_t i=0;i<len/sizeof(struct kinfo_proc);i++) {
        pid_t pid=procs[i].kp_proc.p_pid;
        if(pid<=1||pid==getpid())continue;
        int amib[3]={CTL_KERN,KERN_PROCARGS2,pid};
        std::vector<char> buf(262144);
        size_t size=buf.size();
        if(sysctl(amib,3,buf.data(),&size,NULL,0)!=0||size<=sizeof(int))continue;
        const char *start=buf.data()+sizeof(int);
        size_t max=size-sizeof(int),n=0;
        while(n<max&&start[n])++n;
        std::string path(start,n);
        // Normalize the /private prefix used by iOS for /var.
        std::string want=expected.fileSystemRepresentation;
        auto normalize=[](const std::string& s) {
            return s.compare(0,12,"/private/var")==0?s.substr(8):s;
        };
        if(!path.empty()&&normalize(path)==normalize(want))pids.push_back(pid);
    }
#elif defined(CHESSDAD_TESTING)
    NSArray *list=[[NSFileManager defaultManager] contentsOfDirectoryAtPath:@"/proc" error:NULL];
    for(NSString *entry in list) {
        int pid=entry.intValue;
        if(pid<=1||pid==getpid())continue;
        char path[PATH_MAX];
        std::string link=std::string("/proc/")+entry.UTF8String+"/exe";
        ssize_t n=readlink(link.c_str(),path,sizeof(path)-1);
        if(n<=0)continue;
        path[n]=0;
        if(std::string(path)==expected.fileSystemRepresentation)pids.push_back(pid);
    }
#endif
    for(pid_t pid:pids)if(kill(pid,SIGTERM)!=0&&errno!=ESRCH)return 1;
    for(int i=0;i<20;i++) {
        bool alive=false;
        for(pid_t pid:pids)if(kill(pid,0)==0) {
#ifdef __linux__
            std::string link="/proc/"+std::to_string(pid)+"/exe";
            char path[PATH_MAX];
            if(readlink(link.c_str(),path,sizeof(path)-1)>0)alive=true;
#else
            alive=true;
#endif
        }
        if(!alive)return 0;
        usleep(50000);
    }
    for(pid_t pid:pids)kill(pid,SIGKILL);
    usleep(50000);
    return 0;
}

int main(int argc,char **argv) {
    setenv("CHESSDAD_IN_HELPER","1",1);
 @autoreleasepool {
    if(argc==3 && strcmp(argv[1],"plist")==0) {
        // Print an app bundle's Info.plist (XML) for callers that cannot read it themselves.
        // Strictly restrict to Info.plist inside a .app bundle under allowed application directories.
        NSString *arg=[NSString stringWithUTF8String:argv[2]];
        if(!arg.length) return 1;
        NSString *candidate=[arg hasSuffix:@"/Info.plist"] ? arg : [arg stringByAppendingPathComponent:@"Info.plist"];
        char resolvedBuf[PATH_MAX]={0};
        if(!realpath(candidate.fileSystemRepresentation, resolvedBuf)) return 1;
        NSString *resolved=[NSString stringWithUTF8String:resolvedBuf];
        if(![resolved hasSuffix:@".app/Info.plist"]) return 1;
        auto normalizeVar=^NSString *(NSString *p) {
            if([p hasPrefix:@"/private/var/"]) return [p substringFromIndex:8];
            return p;
        };
        NSString *normResolved=normalizeVar(resolved);
        NSMutableArray<NSString *> *allowedRoots=[NSMutableArray array];
        auto addAllowedRoot=^(NSString *dir) {
            if(!dir.length) return;
            char rb[PATH_MAX]={0};
            NSString *p=realpath(dir.fileSystemRepresentation, rb) ? [NSString stringWithUTF8String:rb] : dir;
            p=normalizeVar(p);
            if(![p hasSuffix:@"/"]) p=[p stringByAppendingString:@"/"];
            if(![allowedRoots containsObject:p]) [allowedRoots addObject:p];
        };
#ifdef __APPLE__
        for(NSString *dir in @[@"/var/containers/Bundle/Application",
                               rootfs(@"/var/containers/Bundle/Application"),
                               @"/Applications",
                               rootfs(@"/Applications"),
                               @"/System/Applications",
                               rootfs(@"/System/Applications"),
                               jbroot(@"/Applications"),
                               rootfs(@"/var/containers/Bundle/trollstore"),
                               @"/var/containers/Bundle/trollstore",
                               rootfs(@"/var/mobile/Containers/Bundle/Application"),
                               @"/var/mobile/Containers/Bundle/Application",
                               rootfs(@"/var/jb/Applications"),
                               @"/var/jb/Applications"]) {
            addAllowedRoot(dir);
        }
#else
        NSString *selfP=SelfPath();
        NSString *jbRoot=selfP ? [[[selfP stringByDeletingLastPathComponent] stringByDeletingLastPathComponent]
                                   stringByDeletingLastPathComponent] : @"";
        const char *envRoot=getenv("CHESSDAD_APP_ROOT");
        NSString *appRoot=(envRoot&&*envRoot)?[NSString stringWithUTF8String:envRoot]
            :[[jbRoot stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"root"];
        for(NSString *rel in @[@"var/containers/Bundle/Application",
                               @"Applications",
                               @"var/containers/Bundle/trollstore",
                               @"var/mobile/Containers/Bundle/Application",
                               @"var/jb/Applications"]) {
            addAllowedRoot([appRoot stringByAppendingPathComponent:rel]);
        }
#endif
        BOOL allowed=NO;
        for(NSString *prefix in allowedRoots) {
            if([normResolved hasPrefix:prefix]) { allowed=YES; break; }
        }
        if(!allowed) return 1;
        NSDictionary *d=[NSDictionary dictionaryWithContentsOfFile:resolved];
        if(!d) return 1;
        NSData *data=[NSPropertyListSerialization dataWithPropertyList:d format:NSPropertyListXMLFormat_v1_0 options:0 error:NULL];
        if(!data) return 1;
        fwrite(data.bytes,1,data.length,stdout);
        return 0;
    }
    if(argc<2) {
        fprintf(stderr,"Usage: chessdad-helper auto|reset|resolve|list|select <bundle-id>|stop <bundle-id>\n");
        return 2;
    }
    NSString *selfPath=SelfPath();
    if(!selfPath)return 1;
    NSString *jb=[[[selfPath stringByDeletingLastPathComponent] stringByDeletingLastPathComponent]
                   stringByDeletingLastPathComponent];
    CDAppDiscovery *d=nil;
#ifdef __APPLE__
    NSString *cmdCheck=[NSString stringWithUTF8String:argv[1]];
    BOOL readOnly=([cmdCheck isEqualToString:@"resolve"]||[cmdCheck isEqualToString:@"list"]);
    if(!readOnly&&geteuid()!=0){fprintf(stderr,"ChessDaD helper requires root privileges (uid=%u euid=%u sandboxed=%s).\n",(unsigned)getuid(),(unsigned)geteuid(),[CDAppDiscovery sandboxStatusDescription].UTF8String);return 1;}
    d=[CDAppDiscovery systemDiscoveryWithJailbreakRoot:jb];
#else
    const char *envRoot=getenv("CHESSDAD_APP_ROOT");
    NSString *appRoot=(envRoot&&*envRoot)?[NSString stringWithUTF8String:envRoot]
        :[[jb stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"root"];
    d=[CDAppDiscovery discoveryWithJailbreakRoot:jb applicationRoot:appRoot];
#endif
    NSString *cmd=[NSString stringWithUTF8String:argv[1]];
    NSString *error=nil;
    BOOL ok=NO;
    if(argc==2&&[cmd isEqualToString:@"auto"])ok=[d autoDiscover:&error resetManual:NO];
    else if(argc==2&&[cmd isEqualToString:@"reset"])ok=[d autoDiscover:&error resetManual:YES];
    else if(argc==2&&[cmd isEqualToString:@"resolve"]) {
        NSDictionary *res=[d resolveAutoResetManual:NO];
        NSString *action=[res objectForKey:@"action"]?:@"";
        NSString *bid=[res objectForKey:@"bundleID"]?:@"";
        NSString *exe=[res objectForKey:@"executable"]?:@"";
        int manual=[[res objectForKey:@"manual"] boolValue]?1:0;
        printf("%s|%s|%s|%d\n",action.UTF8String,bid.UTF8String,exe.UTF8String,manual);
        return 0;
    } else if(argc==2&&[cmd isEqualToString:@"list"]) {
        NSData *data=[NSPropertyListSerialization dataWithPropertyList:[d availableApps]
            format:NSPropertyListXMLFormat_v1_0 options:0 error:NULL];
        if(data)fwrite(data.bytes,1,data.length,stdout);
        return data?0:1;
    } else if(argc==3&&[cmd isEqualToString:@"select"]) {
        NSString *bid=[NSString stringWithUTF8String:argv[2]];
        ok=[d selectBundleID:bid?:@"" error:&error];
    } else if(argc==3&&[cmd isEqualToString:@"stop"]) {
        NSString *bid=[NSString stringWithUTF8String:argv[2]];
        NSDictionary *app=[d currentApp];
        if(!app||![[app objectForKey:@"bundleID"] isEqualToString:bid]||
           [CDAppDiscovery isBlockedBundleID:bid?:@""]) {
            fprintf(stderr,"Refused: only the currently bound application can be stopped.\n");
            return 1;
        }
        return StopApp(app);
    } else {
        fprintf(stderr,"Invalid helper command.\n");
        return 2;
    }
    if(!ok){
        [CDLogger logWithJailbreakRoot:jb tag:@"HELPER" message:[NSString stringWithFormat:@"cmd=%@ FAILED: %@", cmd, error ?: @"Operation failed"]];
        fprintf(stderr,"[ChessDaD] %s\n",error?error.UTF8String:"Operation failed");
        return 1;
    }
    NSString *current=[d currentBundleID];
    [CDLogger logWithJailbreakRoot:jb tag:@"HELPER" message:[NSString stringWithFormat:@"cmd=%@ OK bound=%@ filter=%@", cmd, current ?: @"disabled", d.filterPath ?: @""]];
    if(error)printf("[ChessDaD] %s\n",error.UTF8String);
    else printf("[ChessDaD] Bound to %s\n",current?current.UTF8String:"");
    printf("[ChessDaD] Filter: %s\n",d.filterPath.UTF8String);
    printf("[ChessDaD] State: %s\n",[d activeStatePath].UTF8String);
    return 0;
 }
}

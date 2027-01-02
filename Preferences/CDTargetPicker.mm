#import "CDTargetPicker.h"
#import "../src/ios/CDAppDiscovery.h"
#include <roothide.h>
#include <spawn.h>
#include <sys/wait.h>
#include <unistd.h>
#include <errno.h>
#include <dlfcn.h>
#include <objc/message.h>
#include <vector>

@protocol CDWorkspace <NSObject>
+ (id)defaultWorkspace;
- (void)openApplicationWithBundleID:(NSString *)bundleID;
@end

@interface CDTargetPicker ()
@property (nonatomic, strong) NSArray<NSDictionary *> *apps;
@property (nonatomic, strong) NSArray<NSDictionary *> *userApps;
@property (nonatomic, strong) NSArray<NSDictionary *> *systemApps;
@property (nonatomic, copy) NSString *selectedID;
@property (nonatomic, assign) BOOL automatic;
@property (nonatomic, assign) BOOL busy;
@property (nonatomic, copy) NSString *status;
@end

@implementation CDTargetPicker
- (instancetype)init {
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

+ (int)runHelper:(NSArray<NSString *> *)arguments output:(NSString **)output {
    NSString *helper=jbroot(@"/usr/libexec/chessdad-helper");
    std::vector<std::string> storage;
    storage.push_back(helper.fileSystemRepresentation);
    for(NSString *a in arguments)storage.push_back(a.UTF8String?:"");
    std::vector<char *> argv;
    for(auto &s:storage)argv.push_back((char *)s.c_str());
    argv.push_back(nullptr);

    int fds[2];
    if(pipe(fds)!=0) {
        if(output)*output=@"Could not start the ChessDaD helper.";
        return -1;
    }
    posix_spawn_file_actions_t actions;
    posix_spawn_file_actions_init(&actions);
    posix_spawn_file_actions_adddup2(&actions,fds[1],STDOUT_FILENO);
    posix_spawn_file_actions_adddup2(&actions,fds[1],STDERR_FILENO);
    posix_spawn_file_actions_addclose(&actions,fds[0]);
    posix_spawn_file_actions_addclose(&actions,fds[1]);
    char *env[]={(char *)"PATH=/usr/bin:/bin",(char *)nullptr};
    pid_t pid=0;
    int rc=posix_spawn(&pid,helper.fileSystemRepresentation,&actions,nullptr,argv.data(),env);
    posix_spawn_file_actions_destroy(&actions);
    close(fds[1]);
    NSMutableData *data=[NSMutableData data];
    if(rc==0) {
        char buf[1024];
        for(;;) {
            ssize_t n=read(fds[0],buf,sizeof(buf));
            if(n<0&&errno==EINTR)continue;
            if(n<=0)break;
            if(data.length<65536)[data appendBytes:buf length:(NSUInteger)n];
        }
        int status=0;
        while(waitpid(pid,&status,0)<0) {
            if(errno!=EINTR){rc=-1;break;}
        }
        if(rc==0)rc=WIFEXITED(status)?WEXITSTATUS(status):1;
    }
    close(fds[0]);
    NSString *text=[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if(output)*output=text.length?[text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]:
        (rc?[NSString stringWithFormat:@"ChessDaD helper failed (%d).",rc]:@"");
    return rc;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title=@"التطبيق المستهدف";
    self.tableView.rowHeight=UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight=64;
    UIBarButtonItem *refreshBtn = [[UIBarButtonItem alloc]
        initWithBarButtonSystemItem:UIBarButtonSystemItemRefresh
                             target:self
                             action:@selector(manualRefreshApps)];
    if (self.navigationItem.rightBarButtonItem) {
        self.navigationItem.rightBarButtonItems = @[self.navigationItem.rightBarButtonItem, refreshBtn];
    } else {
        self.navigationItem.rightBarButtonItem = refreshBtn;
    }
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    // Load cached list immediately without rescanning 500+ apps; only scan once if cache is empty.
    [self readStateForceRefresh:NO];
}

- (void)manualRefreshApps {
    [self readStateForceRefresh:YES];
}

- (void)applyApps:(NSArray<NSDictionary *> *)apps discovery:(CDAppDiscovery *)d {
    self.apps = apps ?: @[];
    NSMutableArray<NSDictionary *> *u=[NSMutableArray array];
    NSMutableArray<NSDictionary *> *s=[NSMutableArray array];
    for(NSDictionary *app in self.apps) {
        BOOL sys=[app[@"isSystemApp"] boolValue] || [CDAppDiscovery isSystemAppPath:app[@"path"]];
        if(sys)[s addObject:app];
        else [u addObject:app];
    }
    self.userApps=u;
    self.systemApps=s;
    self.selectedID=[d currentBundleID];
    self.automatic=[d isAutomatic];
    [self.tableView reloadData];
    if(self.onChange)self.onChange();
}

- (void)readState {
    [self readStateForceRefresh:NO];
}

- (void)readStateForceRefresh:(BOOL)forceRefresh {
    CDAppDiscovery *d=[CDAppDiscovery systemDiscovery];
    if (!forceRefresh && [d hasCachedApps]) {
        // Instant 0ms load from one-time memory/disk cache — zero rescan lag!
        [self applyApps:[d availableApps] discovery:d];
        return;
    }
    if (self.busy) return;
    self.busy = YES;
    self.status = forceRefresh
        ? @"جاري تحديث قائمة التطبيقات... • Refreshing apps..."
        : @"جاري فحص التطبيقات مرة واحدة وحفظها... • Scanning apps once...";
    [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:0] withRowAnimation:UITableViewRowAnimationNone];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSArray<NSDictionary *> *scanned = [d availableAppsForceRefresh:forceRefresh];
        dispatch_async(dispatch_get_main_queue(), ^{
            self.busy = NO;
            self.status = nil;
            [self applyApps:scanned discovery:d];
        });
    });
}

- (void)refreshDiscovering:(BOOL)discover {
    if(self.busy)return;
    self.busy=YES;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
        NSString *out=nil;
        int rc=discover?[CDTargetPicker runHelper:@[@"auto"] output:&out]:0;
        dispatch_async(dispatch_get_main_queue(), ^{
            self.busy=NO;
            self.status=rc?out:nil;
            [self readState];
        });
    });
}

- (NSArray<NSDictionary *> *)appsForSection:(NSInteger)section {
    if(section==1)return self.userApps ?: @[];
    if(section==2)return self.systemApps ?: @[];
    return @[];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {return 3;}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if(section==0)return 1;
    return [self appsForSection:section].count;
}
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if(section==1)return @"التطبيقات العادية • User Apps";
    if(section==2)return @"تطبيقات النظام • System Apps";
    return nil;
}
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if(section==0)return self.status;
    if(section==1&&!self.userApps.count)return @"لا توجد تطبيقات عادية مثبّتة.\nNo user apps found.";
    if(section==2) {
        if(!self.systemApps.count)return @"لا توجد تطبيقات نظام متاحة.\nNo system apps found.";
        return @"اختر أي تطبيق تريد حقن الأداة فيه.\nPick any application to inject ChessDaD into.";
    }
    return nil;
}

- (UIImage *)iconForApp:(NSDictionary *)app {
    UIImage *image=nil;
    NSString *path=app[@"iconPath"];
    if(path.length)image=[UIImage imageWithContentsOfFile:path];
    if(!image) {
        @try {
            SEL sel=NSSelectorFromString(@"_applicationIconImageForBundleIdentifier:format:scale:");
            if([UIImage respondsToSelector:sel]) {
                image=((UIImage *(*)(id,SEL,NSString *,NSInteger,CGFloat))objc_msgSend)(
                    [UIImage class],sel,app[@"bundleID"],0,UIScreen.mainScreen.scale);
            }
        } @catch(NSException *e) {(void)e;}
    }
    if(!image)image=[UIImage systemImageNamed:@"app.fill"];
    if(!image)return nil;
    UIGraphicsImageRenderer *r=[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(40,40)];
    return [r imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0,0,40,40) cornerRadius:9] addClip];
        [image drawInRect:CGRectMake(0,0,40,40)];
    }];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    cell.textLabel.numberOfLines=2;
    cell.detailTextLabel.numberOfLines=2;
    cell.detailTextLabel.textColor=UIColor.secondaryLabelColor;
    cell.detailTextLabel.font=[UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    if(indexPath.section==0) {
        cell.textLabel.text=@"اكتشاف تلقائي • Automatic detection";
        cell.detailTextLabel.text=self.selectedID?:@"";
        cell.imageView.image=[UIImage systemImageNamed:@"wand.and.stars"];
        cell.accessoryType=self.automatic?UITableViewCellAccessoryCheckmark:UITableViewCellAccessoryNone;
    } else {
        NSArray<NSDictionary *> *list=[self appsForSection:indexPath.section];
        if(indexPath.row>=(NSInteger)list.count)return cell;
        NSDictionary *app=list[indexPath.row];
        cell.textLabel.text=app[@"displayName"];
        cell.detailTextLabel.text=app[@"bundleID"];
        cell.imageView.image=[self iconForApp:app];
        cell.accessoryType=[app[@"bundleID"] isEqualToString:self.selectedID]?
            UITableViewCellAccessoryCheckmark:UITableViewCellAccessoryNone;
    }
    return cell;
}

- (void)alert:(NSString *)title message:(NSString *)message {
    UIAlertController *ac=[UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"حسناً • OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if(self.busy)return;
    NSArray<NSString *> *args;
    if(indexPath.section==0)args=@[@"reset"];
    else {
        NSArray<NSDictionary *> *list=[self appsForSection:indexPath.section];
        if(indexPath.row>=(NSInteger)list.count)return;
        NSDictionary *app=list[indexPath.row];
        NSString *bid=app[@"bundleID"];
        if(![CDAppDiscovery isValidBundleID:bid] || [CDAppDiscovery isBlockedBundleID:bid]) {
            [self alert:@"ChessDaD" message:@"معرّف هذا التطبيق غير صالح أو مستثنى (تطبيق الإعدادات).\nThis application has an invalid or excluded bundle ID."];
            [self readState];
            return;
        }
        args=@[@"select",bid];
    }
    self.busy=YES;
    self.tableView.userInteractionEnabled=NO;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
        NSString *out=nil;
        int rc=[CDTargetPicker runHelper:args output:&out];
        dispatch_async(dispatch_get_main_queue(), ^{
            self.busy=NO;
            self.tableView.userInteractionEnabled=YES;
            [self readState];
            if(rc) {
                if(args.count==2&&[args[0] isEqualToString:@"select"]) {
                    NSString *fbErr=nil;
                    if([[CDAppDiscovery systemDiscovery] saveStateOnlyForBundleID:args[1] manual:YES error:&fbErr]) {
                        [self readState];
                        [self alert:@"ChessDaD" message:[NSString stringWithFormat:@"تم حفظ الاختيار في المسار البديل. لتحديث فلتر النظام شغّل chessdad-bind.\nSaved selection to fallback state. Run chessdad-bind if needed.\n\n%@",out?:@""]];
                        return;
                    }
                }
                [self alert:@"تعذّر تغيير التطبيق • Could not change application" message:out];
                return;
            }
            NSDictionary *app=[[CDAppDiscovery systemDiscovery] currentApp];
            if(!app) {
                [self alert:@"ChessDaD" message:out];
                return;
            }
            NSString *bid=app[@"bundleID"];
            NSString *message=[NSString stringWithFormat:@"تم اختيار %@.\n%@\n\nهل تريد إعادة تشغيل التطبيق الآن؟\nRelaunch the application now?",app[@"displayName"],bid];
            UIAlertController *ac=[UIAlertController alertControllerWithTitle:@"التطبيق المستهدف • Target Application"
                message:message preferredStyle:UIAlertControllerStyleAlert];
            [ac addAction:[UIAlertAction actionWithTitle:@"لاحقاً • Later" style:UIAlertActionStyleCancel handler:nil]];
            [ac addAction:[UIAlertAction actionWithTitle:@"إعادة التشغيل • Relaunch" style:UIAlertActionStyleDefault
                handler:^(UIAlertAction *action){[self relaunch:bid];}]];
            [self presentViewController:ac animated:YES completion:nil];
        });
    });
}

- (void)relaunch:(NSString *)bid {
    if([CDAppDiscovery isBlockedBundleID:bid])return;
    self.busy=YES;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
        NSString *out=nil;
        int rc=[CDTargetPicker runHelper:@[@"stop",bid] output:&out];
        dispatch_async(dispatch_get_main_queue(), ^{
            self.busy=NO;
            if(rc) {
                [self alert:@"ChessDaD" message:[@"تعذّر إغلاق التطبيق. أغلقه يدوياً ثم افتحه.\nCould not close the app. Close and reopen it manually.\n" stringByAppendingString:out?:@""]];
                return;
            }
            dlopen("/System/Library/Frameworks/CoreServices.framework/CoreServices",RTLD_NOW);
            Class cls=NSClassFromString(@"LSApplicationWorkspace");
            if(cls&&[cls respondsToSelector:@selector(defaultWorkspace)]) {
                id<CDWorkspace> ws=[(id<CDWorkspace>)cls defaultWorkspace];
                if([ws respondsToSelector:@selector(openApplicationWithBundleID:)]) {
                    [ws openApplicationWithBundleID:bid];
                    return;
                }
            }
            [self alert:@"ChessDaD" message:@"تم إغلاق التطبيق. افتحه من الشاشة الرئيسية.\nThe app was closed. Open it from the Home Screen."];
        });
    });
}
@end

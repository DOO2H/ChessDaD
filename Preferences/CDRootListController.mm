#import "CDRootListController.h"
#import "CDTargetPicker.h"
#import "CDLogViewController.h"
#import "../src/ios/CDAppDiscovery.h"
#include <roothide.h>
#include <notify.h>

static NSString *CDPrefsPath(void) {
    return jbroot(@"/var/mobile/Library/Preferences/com.doo2h.chessdad.plist");
}

static NSString *CDUserDataPrefsPath(void) {
    return jbroot(@"/var/mobile/Library/ChessDaD/prefs.plist");
}

static NSString *CDSharedMirrorPath(void) {
    return jbroot(@"/Library/Application Support/ChessDaD/prefs.plist");
}

static NSDictionary *CDReadNewestPrefs(void) {
    NSDictionary *best = nil;
    NSTimeInterval bestTime = -1.0;
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *path in @[CDPrefsPath(), CDUserDataPrefsPath(), CDSharedMirrorPath()]) {
        @try {
            NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:path];
            if (![d isKindOfClass:[NSDictionary class]] || !d.count) continue;
            NSTimeInterval ts = 0;
            id mod = d[@"_modifiedAt"];
            if ([mod isKindOfClass:[NSNumber class]]) {
                ts = [mod doubleValue];
            } else {
                NSDate *m = [fm attributesOfItemAtPath:path error:nil][NSFileModificationDate];
                if ([m isKindOfClass:[NSDate class]]) ts = m.timeIntervalSince1970;
            }
            if (!best || ts > bestTime) {
                best = d;
                bestTime = ts;
            }
        } @catch (NSException *e) {
            (void)e;
        }
    }
    return best;
}

@interface CDRootListController ()
@property (nonatomic, assign) BOOL discovering;
@end

@implementation CDRootListController

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    if(self.discovering)return;
    self.discovering=YES;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
        NSString *out=nil;
        int rc=[CDTargetPicker runHelper:@[@"auto"] output:&out];
        dispatch_async(dispatch_get_main_queue(), ^{
            self.discovering=NO;
            if(rc)NSLog(@"[ChessDaD] Automatic discovery failed: %@",out);
            [self reloadSpecifiers];
        });
    });
}

- (void)openTargetPicker:(PSSpecifier *)specifier {
    CDTargetPicker *picker=[[CDTargetPicker alloc] init];
    if(self.navigationController) {
        [self.navigationController pushViewController:picker animated:YES];
    } else {
        UINavigationController *nav=[[UINavigationController alloc] initWithRootViewController:picker];
        __weak UINavigationController *weakNav=nav;
        picker.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc]
            initWithBarButtonSystemItem:UIBarButtonSystemItemDone primaryAction:
            [UIAction actionWithHandler:^(UIAction *action) {
                [weakNav dismissViewControllerAnimated:YES completion:nil];
            }]];
        [self presentViewController:nav animated:YES completion:nil];
    }
}

- (void)openDiagnosticLogs:(PSSpecifier *)specifier {
    CDLogViewController *vc = [[CDLogViewController alloc] init];
    if (self.navigationController) {
        [self.navigationController pushViewController:vc animated:YES];
    } else {
        UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
        __weak UINavigationController *weakNav = nav;
        vc.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc]
            initWithBarButtonSystemItem:UIBarButtonSystemItemDone primaryAction:
            [UIAction actionWithHandler:^(UIAction *action) {
                [weakNav dismissViewControllerAnimated:YES completion:nil];
            }]];
        [self presentViewController:nav animated:YES completion:nil];
    }
}

- (NSArray *)specifiers {
    if (!_specifiers) {
        _specifiers = [self loadSpecifiersFromPlistName:@"Root" target:self];
    }
    NSDictionary *app=[[CDAppDiscovery systemDiscovery] currentApp];
    for(PSSpecifier *specifier in _specifiers) {
        id action=[specifier propertyForKey:@"action"];
        if([action isEqual:@"openTargetPicker:"]) {
            NSString *label=@"التطبيق المستهدف • Target Application";
            if(app)label=[label stringByAppendingFormat:@" — %@",app[@"displayName"]];
            [specifier setProperty:label forKey:@"label"];
        }
    }
    return _specifiers;
}

- (id)readPreferenceValue:(PSSpecifier *)specifier {
    NSDictionary *prefs = CDReadNewestPrefs();
    NSString *key = [specifier propertyForKey:@"key"];
    if (key && prefs[key] != nil) {
        return prefs[key];
    }
    return [specifier propertyForKey:@"default"];
}

- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier {
    NSString *key = [specifier propertyForKey:@"key"];
    if (!key) return;

    NSMutableDictionary *prefs = [CDReadNewestPrefs() mutableCopy] ?: [NSMutableDictionary dictionary];
    prefs[key] = value;
    prefs[@"_modifiedAt"] = @([[NSDate date] timeIntervalSince1970]);

    NSData *data = [NSPropertyListSerialization dataWithPropertyList:prefs
                                                              format:NSPropertyListBinaryFormat_v1_0
                                                             options:0
                                                               error:nil];
    if (data) {
        for (NSString *path in @[CDPrefsPath(), CDUserDataPrefsPath(), CDSharedMirrorPath()]) {
            NSString *dir = [path stringByDeletingLastPathComponent];
            [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
            [data writeToFile:path atomically:YES];
        }
    }
    notify_post("com.doo2h.chessdad/prefsChanged");
}

- (void)triggerRecalibrate:(PSSpecifier *)specifier {
    notify_post("com.doo2h.chessdad/recalibrate");
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"ChessDaD"
                                                                message:@"تم إرسال طلب إعادة المعايرة إلى التطبيق المستهدف.\nRecalibration signal sent to the target app."
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

@end

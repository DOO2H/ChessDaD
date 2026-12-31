#import "CDRootListController.h"
#include <roothide.h>
#include <notify.h>

static NSString *CDPrefsPath(void) {
    return jbroot(@"/var/mobile/Library/Preferences/com.doo2h.chessdad.plist");
}

static NSString *CDSharedMirrorPath(void) {
    return jbroot(@"/Library/Application Support/ChessDaD/prefs.plist");
}

@implementation CDRootListController

- (NSArray *)specifiers {
    if (!_specifiers) {
        _specifiers = [self loadSpecifiersFromPlistName:@"Root" target:self];
    }
    return _specifiers;
}

- (id)readPreferenceValue:(PSSpecifier *)specifier {
    NSDictionary *prefs = [NSDictionary dictionaryWithContentsOfFile:CDPrefsPath()];
    if (!prefs) prefs = [NSDictionary dictionaryWithContentsOfFile:CDSharedMirrorPath()];
    NSString *key = [specifier propertyForKey:@"key"];
    if (key && prefs[key] != nil) {
        return prefs[key];
    }
    return [specifier propertyForKey:@"default"];
}

- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier {
    NSString *key = [specifier propertyForKey:@"key"];
    if (!key) return;

    NSMutableDictionary *prefs = [NSMutableDictionary dictionaryWithContentsOfFile:CDPrefsPath()];
    if (!prefs) prefs = [NSMutableDictionary dictionaryWithContentsOfFile:CDSharedMirrorPath()];
    if (!prefs) prefs = [NSMutableDictionary dictionary];
    prefs[key] = value;

    NSData *data = [NSPropertyListSerialization dataWithPropertyList:prefs
                                                              format:NSPropertyListBinaryFormat_v1_0
                                                             options:0
                                                               error:nil];
    if (data) {
        for (NSString *path in @[CDPrefsPath(), CDSharedMirrorPath()]) {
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
                                                                message:@"تم إرسال طلب إعادة المعايرة إلى ChessAIRumble.\nRecalibration signal sent to ChessAIRumble."
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

@end

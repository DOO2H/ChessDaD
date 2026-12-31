#import "CDPaths.h"
#include <roothide.h>

@implementation CDPaths

+ (NSString *)jbRootPath:(NSString *)relativePath {
    if (!relativePath.length) return jbroot(@"/");
    return jbroot(relativePath);
}

+ (NSString *)prefsPlistPath {
    return [self jbRootPath:@"/var/mobile/Library/Preferences/com.doo2h.chessdad.plist"];
}

+ (NSString *)userDataPrefsPath {
    return [self jbRootPath:@"/var/mobile/Library/ChessDaD/prefs.plist"];
}

+ (NSString *)sharedPrefsMirrorPath {
    return [self jbRootPath:@"/Library/Application Support/ChessDaD/prefs.plist"];
}

+ (NSString *)appSupportDir {
    return [self jbRootPath:@"/Library/Application Support/ChessDaD"];
}

+ (NSString *)nnueNetworkPath {
    return [self jbRootPath:@"/Library/Application Support/ChessDaD/nn-1a298aa575a0.nnue"];
}

+ (NSString *)resolvedNNUEPath {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray<NSString *> *candidates = @[
        [self nnueNetworkPath],
        [self jbRootPath:@"/var/mobile/Library/ChessDaD/nn-1a298aa575a0.nnue"],
        [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"nn-1a298aa575a0.nnue"]
    ];
    for (NSString *cand in candidates) {
        BOOL isDir = NO;
        if (cand.length && [fm fileExistsAtPath:cand isDirectory:&isDir] && !isDir && [fm isReadableFileAtPath:cand]) {
            return cand;
        }
    }
    return [self nnueNetworkPath];
}

+ (NSString *)calibrationPathForBundle:(NSString *)bundleID {
    NSString *safe = [[bundleID componentsSeparatedByCharactersInSet:
                       [[NSCharacterSet alphanumericCharacterSet] invertedSet]]
                      componentsJoinedByString:@"_"];
    if (!safe.length) safe = @"default";
    NSString *rel = [NSString stringWithFormat:@"/var/mobile/Library/ChessDaD/cal_%@.dat", safe];
    return [self jbRootPath:rel];
}

+ (NSString *)diagnosticsDir {
    return [self jbRootPath:@"/var/mobile/Library/ChessDaD/diag/"];
}

@end

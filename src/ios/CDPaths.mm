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

+ (NSString *)sharedPrefsMirrorPath {
    return [self jbRootPath:@"/Library/Application Support/ChessDaD/prefs.plist"];
}

+ (NSString *)appSupportDir {
    return [self jbRootPath:@"/Library/Application Support/ChessDaD"];
}

+ (NSString *)nnueNetworkPath {
    return [self jbRootPath:@"/Library/Application Support/ChessDaD/nn-1a298aa575a0.nnue"];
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

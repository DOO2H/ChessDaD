#import "CDScopeGuard.h"
#import "CDAppDiscovery.h"

@implementation CDScopeGuard

+ (BOOL)isBundleIDBlocked:(NSString *)bundleID {
    return [CDAppDiscovery isBlockedBundleID:bundleID ?: @""];
}

+ (BOOL)isCurrentProcessBlocked {
    NSBundle *bundle=NSBundle.mainBundle;
    NSString *bid=bundle.bundleIdentifier;
    id exe=[bundle objectForInfoDictionaryKey:@"CFBundleExecutable"];
    if(![exe isKindOfClass:[NSString class]])exe=bundle.executablePath.lastPathComponent;
    return [CDAppDiscovery isBlockedBundleID:bid ?: @"" executable:exe ?: @""];
}

+ (BOOL)scanViewForOnlineKeywords:(UIView *)view depth:(int)depth {
    if (!view || view.hidden || view.alpha < 0.05 || depth > 8) return NO;
    NSString *text = nil;
    if ([view isKindOfClass:[UILabel class]]) {
        text = ((UILabel *)view).text;
    } else if ([view isKindOfClass:[UIButton class]]) {
        text = [((UIButton *)view) titleForState:UIControlStateNormal];
    }
    if (text.length > 0 && text.length < 64) {
        NSString *lower = text.lowercaseString;
        NSArray<NSString *> *pvpTokens = @[
            @"online match", @"ranked match", @"find opponent", @"searching for opponent",
            @"live pvp", @"multiplayer", @"player vs player", @"online pvp",
            @"مباراة أونلاين", @"لعب أونلاين", @"بحث عن خصم", @"مباراة مصنفة"
        ];
        for (NSString *tok in pvpTokens) {
            if ([lower containsString:tok]) return YES;
        }
    }
    for (UIView *sub in view.subviews) {
        if ([self scanViewForOnlineKeywords:sub depth:depth + 1]) return YES;
    }
    return NO;
}

+ (BOOL)isOnlinePvPModeVisibleInWindow:(UIWindow *)window {
    if (!window) return NO;
    return [self scanViewForOnlineKeywords:window depth:0];
}

@end

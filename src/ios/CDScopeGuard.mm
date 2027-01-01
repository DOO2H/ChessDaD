#import "CDScopeGuard.h"
#import "CDAppDiscovery.h"

@implementation CDScopeGuard

+ (BOOL)isBundleIDBlocked:(NSString *)bundleID {
    return [CDAppDiscovery isBlockedBundleID:bundleID ?: @""];
}

+ (BOOL)isCurrentProcessBlocked {
    NSBundle *bundle = NSBundle.mainBundle;
    if (!bundle) return YES;
    return [CDAppDiscovery isBlockedAppAtPath:bundle.bundlePath info:bundle.infoDictionary];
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

+ (BOOL)isVisionOnlyHostBundleID:(NSString *)bundleID {
    NSString *l = (bundleID && bundleID.length) ? bundleID.lowercaseString : @"";
    if (l.length) {
        NSArray<NSString *> *exact = @[
            @"com.google.chrome.ios",
            @"com.brave.ios.browser",
            @"com.apple.mobilesafari",
            @"org.mozilla.ios.firefox",
            @"com.microsoft.msedge",
            @"com.opera.operatouch",
            @"com.duckduckgo.mobile.ios",
            @"com.vivaldi.vivaldi",
            @"com.hammerandchisel.discord",
            @"com.crazymind90.jliwcpy"
        ];
        if ([exact containsObject:l]) return YES;
        for (NSString *tok in @[@"chrome", @"safari", @"firefox", @"brave", @"msedge",
                                @"browser", @"webkit", @"discord", @"opera", @"vivaldi", @"duckduckgo"]) {
            if ([l containsString:tok]) return YES;
        }
    }
    // Detect React Native / Flutter / Unity / Chromium / Discord runtime hosts
    for (NSString *clsName in @[@"CRWWebController", @"RCTBridge", @"RCTRootView",
                                @"FlutterViewController", @"UnityFramework", @"DCDAppDelegate"]) {
        if (NSClassFromString(clsName) != Nil) return YES;
    }
    return NO;
}

+ (BOOL)isVisionOnlyHost {
    return [self isVisionOnlyHostBundleID:NSBundle.mainBundle.bundleIdentifier];
}

+ (BOOL)isOnlinePvPModeVisibleInWindow:(UIWindow *)window {
    if (!window || [self isVisionOnlyHost]) return NO;
    @try {
        return [self scanViewForOnlineKeywords:window depth:0];
    } @catch (NSException *e) {
        (void)e;
        return NO;
    }
}

@end

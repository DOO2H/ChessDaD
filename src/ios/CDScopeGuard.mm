#import "CDScopeGuard.h"
#import "CDAppDiscovery.h"

@implementation CDScopeGuard

+ (BOOL)isBundleIDBlocked:(NSString *)bundleID {
    return [CDAppDiscovery isBlockedBundleID:bundleID ?: @""];
}

+ (BOOL)isCurrentProcessBlocked {
    NSBundle *bundle = NSBundle.mainBundle;
    if (!bundle) return NO;
    return [CDAppDiscovery isBlockedBundleID:bundle.bundleIdentifier ?: @""];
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

+ (BOOL)isBrowserHost {
    NSString *l = NSBundle.mainBundle.bundleIdentifier.lowercaseString ?: @"";
    if (!l.length) return NO;
    NSArray<NSString *> *exact = @[
        @"com.google.chrome.ios",
        @"com.brave.ios.browser",
        @"com.apple.mobilesafari",
        @"org.mozilla.ios.firefox",
        @"com.microsoft.msedge",
        @"com.opera.operatouch",
        @"com.duckduckgo.mobile.ios",
        @"com.vivaldi.vivaldi",
        @"com.hammerandchisel.discord"
    ];
    if ([exact containsObject:l]) return YES;
    for (NSString *tok in @[@"chrome", @"safari", @"firefox", @"brave", @"msedge",
                            @"browser", @"webkit", @"opera", @"vivaldi", @"duckduckgo", @"discord"]) {
        if ([l containsString:tok]) return YES;
    }
    return NO;
}

+ (BOOL)forbidsWindowDrawing {
    if ([self isBrowserHost]) return YES;
    // Unity draws through a Metal surface. drawViewHierarchyInRect: kills the process.
    if (NSClassFromString(@"UnityFramework") != Nil) return YES;
    return NO;
}

+ (BOOL)isVisionOnlyHost {
    return [self isVisionOnlyHostBundleID:NSBundle.mainBundle.bundleIdentifier];
}

+ (BOOL)isOnlinePvPModeVisibleInWindow:(UIWindow *)window {
    (void)window;
    return NO;
}

@end

#pragma once
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface CDScopeGuard : NSObject
// Returns YES if the current process is strictly blocked (online chess apps, system daemons, etc.)
+ (BOOL)isCurrentProcessBlocked;
+ (BOOL)isBundleIDBlocked:(NSString *)bundleID;
// Heuristic scan of visible UI labels/buttons to detect if an in-app online/PvP mode is active
+ (BOOL)isOnlinePvPModeVisibleInWindow:(nullable UIWindow *)window;
// Returns YES for browsers (Chrome/Brave/Safari/Firefox/Edge/WKWebView hosts) and Discord/RN/Flutter/Unity hosts.
// In these hosts ChessDaD uses vision-only capture with ZERO ObjC reflection and ZERO host view-hierarchy walking.
+ (BOOL)isVisionOnlyHost;
+ (BOOL)isVisionOnlyHostBundleID:(nullable NSString *)bundleID;
// Real browsers and Discord. Chess.com is React Native and is NOT one of these.
+ (BOOL)isBrowserHost;
// Window drawing crashes these processes. Capture must use a web snapshot or skip the frame.
+ (BOOL)forbidsWindowDrawing;
@end

NS_ASSUME_NONNULL_END

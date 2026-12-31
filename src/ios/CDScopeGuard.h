#pragma once
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface CDScopeGuard : NSObject
// Returns YES if the current process is strictly blocked (online chess apps, system daemons, etc.)
+ (BOOL)isCurrentProcessBlocked;
+ (BOOL)isBundleIDBlocked:(NSString *)bundleID;
// Heuristic scan of visible UI labels/buttons to detect if an in-app online/PvP mode is active
+ (BOOL)isOnlinePvPModeVisibleInWindow:(nullable UIWindow *)window;
@end

NS_ASSUME_NONNULL_END

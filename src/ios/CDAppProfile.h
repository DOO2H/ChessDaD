#pragma once
#import <Foundation/Foundation.h>
#include "../core/CDStrategyLadder.hpp"

NS_ASSUME_NONNULL_BEGIN

// Per-app adaptive profile persisted at <jbroot>/var/mobile/Library/ChessDaD/diag/profile-<bundle>.plist
@interface CDAppProfile : NSObject

+ (chessdad::Strategy)strategyForBundleID:(NSString *)bundleID visionOnly:(BOOL)visionOnly;
+ (chessdad::Strategy)strategyForBundleID:(NSString *)bundleID visionOnly:(BOOL)visionOnly jailbreakRoot:(nullable NSString *)jbRoot;

// Records a crash at stage and demotes to the next strategy that does not use that stage.
// Returns the new strategy. Logs "AUTO-HEAL: ...".
+ (chessdad::Strategy)healCrashForBundleID:(NSString *)bundleID stage:(NSString *)stage visionOnly:(BOOL)visionOnly;

// Records a non-crash failure (empty snapshot / no board). insisted = user tapped the floating button again.
// Demotes when failures reach the threshold. Returns YES if the strategy changed.
+ (BOOL)noteFailureForBundleID:(NSString *)bundleID kind:(NSString *)kind insisted:(BOOL)insisted visionOnly:(BOOL)visionOnly;
+ (void)noteSuccessForBundleID:(NSString *)bundleID;

+ (BOOL)windowSnapshotCrashedForBundleID:(NSString *)bundleID;
+ (void)resetProfilesWithJailbreakRoot:(nullable NSString *)jbRoot;
+ (NSString *)reportWithJailbreakRoot:(nullable NSString *)jbRoot;

@end

NS_ASSUME_NONNULL_END

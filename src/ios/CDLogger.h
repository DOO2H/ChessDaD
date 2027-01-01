#pragma once
#import <Foundation/Foundation.h>

@interface CDLogger : NSObject

+ (void)logWithJailbreakRoot:(NSString *)jbRoot tag:(NSString *)tag message:(NSString *)message;
+ (void)logTag:(NSString *)tag format:(NSString *)format, ... NS_FORMAT_FUNCTION(2, 3);
+ (void)breadcrumb:(NSString *)stage;
+ (void)breadcrumbWithJailbreakRoot:(NSString *)jbRoot stage:(NSString *)stage;
+ (NSString *)lastBreadcrumb;
+ (void)installCrashHandlersWithJailbreakRoot:(NSString *)jbRoot;
+ (NSString *)buildDiagnosticReportWithJailbreakRoot:(NSString *)jbRoot;
+ (NSString *)exportDiagnosticReportWithJailbreakRoot:(NSString *)jbRoot error:(NSString **)error;
+ (void)clearLogsWithJailbreakRoot:(NSString *)jbRoot;

// Crash-loop guard: an "in-progress" marker (per bundle id, fsync) is written before each risky
// stage and removed after it. If the marker is still present on the next launch, the previous
// process died inside ChessDaD -> that app enters safe mode (no capture/reflection).
+ (void)markStageInProgress:(NSString *)stage bundleID:(NSString *)bundleID;
+ (void)clearStageMarkerForBundleID:(NSString *)bundleID;
+ (NSString *)evaluateCrashLoopForBundleID:(NSString *)bundleID;
+ (BOOL)isSafeModeForBundleID:(NSString *)bundleID;
+ (NSString *)safeModeStageForBundleID:(NSString *)bundleID;
+ (void)resetSafeModeForBundleID:(NSString *)bundleID;
+ (NSArray<NSString *> *)safeModeBundleIDsWithJailbreakRoot:(NSString *)jbRoot;
+ (void)resetAllSafeModesWithJailbreakRoot:(NSString *)jbRoot;

@end

#define CDLog(TAG, FMT, ...) [CDLogger logTag:(TAG) format:(FMT), ##__VA_ARGS__]
#define CDLogBreadcrumb(STAGE) [CDLogger breadcrumb:(STAGE)]

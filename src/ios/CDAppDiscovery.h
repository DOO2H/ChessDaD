#pragma once
#import <Foundation/Foundation.h>

// Stable identification and binding. Display names are only returned for presentation.
@interface CDAppDiscovery : NSObject {
    NSString *_filterPath;
    NSString *_statePath;
    NSArray *_fallbackStatePaths;
    NSArray *_scanDirectories;
}
@property (nonatomic, copy) NSString *filterPath;
@property (nonatomic, copy) NSString *statePath;
@property (nonatomic, strong) NSArray<NSString *> *fallbackStatePaths;
@property (nonatomic, strong) NSArray<NSString *> *scanDirectories;

+ (instancetype)systemDiscovery;
+ (instancetype)systemDiscoveryWithJailbreakRoot:(NSString *)jbRoot;
+ (instancetype)discoveryWithJailbreakRoot:(NSString *)jbRoot applicationRoot:(NSString *)applicationRoot;
- (BOOL)isAutomatic;

+ (BOOL)isValidBundleID:(NSString *)bundleID;
+ (BOOL)isValidReverseDNSBundleID:(NSString *)bundleID;
+ (BOOL)isBlockedBundleID:(NSString *)bundleID;
+ (BOOL)isBlockedBundleID:(NSString *)bundleID executable:(NSString *)executable;
+ (BOOL)isBlockedAppAtPath:(NSString *)appPath info:(NSDictionary *)info;
+ (BOOL)isSystemAppPath:(NSString *)appPath;
+ (NSInteger)scoreForBundleID:(NSString *)bundleID executable:(NSString *)executable;
+ (BOOL)isRuntimeTarget:(NSString *)bundleID executable:(NSString *)executable filter:(NSDictionary *)filter;
+ (BOOL)isRuntimeTarget:(NSString *)bundleID executable:(NSString *)executable filter:(NSDictionary *)filter state:(NSDictionary *)state;
+ (NSString *)sandboxStatusDescription;

- (NSArray<NSDictionary *> *)availableApps;
- (NSArray<NSDictionary *> *)availableAppsForceRefresh:(BOOL)forceRefresh;
- (void)invalidateAppsCache;
- (BOOL)hasCachedApps;
- (NSArray<NSString *> *)allAppBundlePaths;
- (NSArray<NSDictionary *> *)appInventory;
- (NSString *)discoveredAppsReport;
- (NSString *)cachedAppsSummaryReport;
+ (NSString *)hiddenReasonForAppAtPath:(NSString *)appPath info:(NSDictionary *)info;
- (NSArray<NSString *> *)allStatePaths;
- (NSDictionary *)readState;
- (NSString *)activeStatePath;
- (NSString *)currentBundleID;
- (NSDictionary *)resolveAutoResetManual:(BOOL)reset;
- (BOOL)autoDiscover:(NSString **)error resetManual:(BOOL)reset;
- (BOOL)selectBundleID:(NSString *)bundleID error:(NSString **)error;
- (BOOL)saveStateOnlyForBundleID:(NSString *)bundleID manual:(BOOL)manual error:(NSString **)error;
- (NSDictionary *)currentApp;
@end

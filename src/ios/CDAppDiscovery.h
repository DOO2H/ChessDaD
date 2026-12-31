#pragma once
#import <Foundation/Foundation.h>

// Stable identification and binding. Display names are only returned for presentation.
@interface CDAppDiscovery : NSObject {
    NSString *_filterPath;
    NSString *_statePath;
    NSArray *_scanDirectories;
}
@property (nonatomic, copy) NSString *filterPath;
@property (nonatomic, copy) NSString *statePath;
@property (nonatomic, strong) NSArray<NSString *> *scanDirectories;

+ (instancetype)systemDiscovery;
+ (instancetype)systemDiscoveryWithJailbreakRoot:(NSString *)jbRoot;
+ (instancetype)discoveryWithJailbreakRoot:(NSString *)jbRoot applicationRoot:(NSString *)applicationRoot;
- (BOOL)isAutomatic;

+ (BOOL)isBlockedBundleID:(NSString *)bundleID;
+ (BOOL)isBlockedBundleID:(NSString *)bundleID executable:(NSString *)executable;
+ (NSInteger)scoreForBundleID:(NSString *)bundleID executable:(NSString *)executable;
+ (BOOL)isRuntimeTarget:(NSString *)bundleID executable:(NSString *)executable filter:(NSDictionary *)filter;

- (NSArray<NSDictionary *> *)availableApps;
- (NSString *)currentBundleID;
- (BOOL)autoDiscover:(NSString **)error resetManual:(BOOL)reset;
- (BOOL)selectBundleID:(NSString *)bundleID error:(NSString **)error;
- (NSDictionary *)currentApp;
@end

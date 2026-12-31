#pragma once
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface CDPaths : NSObject
+ (NSString *)jbRootPath:(NSString *)relativePath;
+ (NSString *)prefsPlistPath;
+ (NSString *)sharedPrefsMirrorPath;
+ (NSString *)appSupportDir;
+ (NSString *)nnueNetworkPath;
+ (NSString *)calibrationPathForBundle:(NSString *)bundleID;
+ (NSString *)diagnosticsDir;
@end

NS_ASSUME_NONNULL_END

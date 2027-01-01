#pragma once
#import <Foundation/Foundation.h>

@interface CDLogger : NSObject

+ (void)logWithJailbreakRoot:(NSString *)jbRoot tag:(NSString *)tag message:(NSString *)message;
+ (void)logTag:(NSString *)tag format:(NSString *)format, ... NS_FORMAT_FUNCTION(2, 3);
+ (NSString *)buildDiagnosticReportWithJailbreakRoot:(NSString *)jbRoot;
+ (NSString *)exportDiagnosticReportWithJailbreakRoot:(NSString *)jbRoot error:(NSString **)error;
+ (void)clearLogsWithJailbreakRoot:(NSString *)jbRoot;

@end

#define CDLog(TAG, FMT, ...) [CDLogger logTag:(TAG) format:(FMT), ##__VA_ARGS__]

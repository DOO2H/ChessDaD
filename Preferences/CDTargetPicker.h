#pragma once
#import <UIKit/UIKit.h>

@interface CDTargetPicker : UITableViewController
@property (nonatomic, copy) void (^onChange)(void);
+ (int)runHelper:(NSArray<NSString *> *)arguments output:(NSString **)output;
@end

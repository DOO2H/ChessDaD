#pragma once
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface CDController : NSObject

+ (instancetype)sharedController;
- (void)startIfAllowed;

// Low-latency triggers called from Tweak.xm hooks
- (void)notifyLayerChanged;
- (void)handleTouchBeganAtPoint:(CGPoint)pt;
- (void)handleTouchMovedAtPoint:(CGPoint)pt;
- (void)handleTouchEndedAtPoint:(CGPoint)pt;

@end

NS_ASSUME_NONNULL_END

#pragma once
#import <UIKit/UIKit.h>
#include "../core/CDBoardRecognizer.hpp"

NS_ASSUME_NONNULL_BEGIN

@interface CDBoardCapture : NSObject

// Find the primary game UIWindow (ignoring our own CDOverlayWindow)
+ (nullable UIWindow *)findHostGameWindow;

// Locate the chessboard frame in window point coordinates (UIView/SKView/SCNView hierarchy scan first, else CGRectZero)
+ (CGRect)findBoardFrameInViewHierarchy:(UIWindow *)window;

// Capture the host window into a 1x-scale RGBImage (fast: ~390x844 on iPhone 13 Pro Max)
+ (chessdad::RGBImage)captureWindowRGB:(UIWindow *)window;

// Map a screen point (in window coordinates) to a chess square 0..63 given boardRect & orientation; -1 if outside
+ (int)squareForPoint:(CGPoint)pt inBoardFrame:(CGRect)boardFrame whiteAtBottom:(BOOL)whiteAtBottom;

@end

NS_ASSUME_NONNULL_END

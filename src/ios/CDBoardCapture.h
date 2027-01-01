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
// Converts any CGImage (Display P3, extended range, 16-bit, padded bytesPerRow) into 8-bit sRGB RGBA
// with bytesPerRow = width*4. Returns an invalid image if the bitmap context cannot be created.
+ (chessdad::RGBImage)rgbaImageFromCGImage:(CGImageRef)image width:(int)width height:(int)height;

// Map a screen point (in window coordinates) to a chess square 0..63 given boardRect & orientation; -1 if outside
+ (int)squareForPoint:(CGPoint)pt inBoardFrame:(CGRect)boardFrame whiteAtBottom:(BOOL)whiteAtBottom;

@end

NS_ASSUME_NONNULL_END

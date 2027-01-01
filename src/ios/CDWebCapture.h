#pragma once
#import <UIKit/UIKit.h>
#include "../core/CDBoardRecognizer.hpp"
#include "../core/CDWebPick.hpp"

NS_ASSUME_NONNULL_BEGIN

// Tracks live WKWebView instances through a minimal hook (installed only in vision-only hosts),
// so no host view-tree walking is needed. Snapshots use the official async
// -[WKWebView takeSnapshotWithConfiguration:completionHandler:].
@interface CDWebCapture : NSObject

+ (void)noteWebView:(UIView *)webView;
+ (NSUInteger)trackedCount;
// A paywall or ad web sheet. Drawing the host window while one is up crashes.
+ (BOOL)largeWebSheetIsVisible;

// Picks the visible WKWebView (window attached, not hidden, alpha > 0, largest on-screen area).
// Returns nil if none. Also fills *frameInScreenOut with its frame in screen/window points.
+ (nullable UIView *)visibleWebViewWithFrame:(nullable CGRect *)frameInScreenOut screenBounds:(nullable CGRect *)screenOut;

// Starts an async snapshot of the visible WKWebView. completion is always invoked on the main thread.
// image is nil on failure; reason explains why. Returns NO (and does not call completion) if a snapshot
// is already in flight, the call is rate limited, memory is low, or no web view exists (reason set).
+ (BOOL)snapshotVisibleWebView:(void (^)(UIImage * _Nullable image, CGRect frameInScreen, CGRect screenBounds, NSString * _Nullable reason))completion
                        reason:(NSString * _Nullable * _Nullable)reason;

// Composites the web snapshot into a screen-sized RGBImage (1 px per point) at the web view's frame.
+ (chessdad::RGBImage)screenImageFromWebSnapshot:(UIImage *)image frame:(CGRect)frame screen:(CGRect)screen;

@end

NS_ASSUME_NONNULL_END

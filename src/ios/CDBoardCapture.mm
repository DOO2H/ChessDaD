#import "CDBoardCapture.h"
#import "CDScopeGuard.h"
#import <QuartzCore/QuartzCore.h>
#ifdef __APPLE__
#include <os/proc.h>
#endif

@implementation CDBoardCapture

+ (nullable UIWindow *)findHostGameWindow {
    if (![NSThread isMainThread]) return nil;
    @try {
    UIApplication *app = UIApplication.sharedApplication;
    if (!app || app.applicationState != UIApplicationStateActive) return nil;

    // Prefer active foreground UIWindowScene on iOS 16
    for (UIScene *scene in app.connectedScenes) {
        if (scene.activationState != UISceneActivationStateForegroundActive) continue;
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        UIWindowScene *ws = (UIWindowScene *)scene;
        for (UIWindow *w in ws.windows) {
            if (w.hidden || w.alpha < 0.05) continue;
            if ([NSStringFromClass([w class]) isEqualToString:@"CDOverlayWindow"]) continue;
            if (w.isKeyWindow) return w;
        }
        for (UIWindow *w in ws.windows) {
            if (w.hidden || w.alpha < 0.05) continue;
            if ([NSStringFromClass([w class]) isEqualToString:@"CDOverlayWindow"]) continue;
            return w;
        }
    }
    return nil;
    } @catch (NSException *e) { (void)e; return nil; }
}

+ (void)scanView:(UIView *)view inWindow:(UIWindow *)window bestRect:(CGRect *)bestRect bestScore:(CGFloat *)bestScore depth:(int)depth {
    if (!view || view.hidden || view.alpha < 0.05 || depth > 14) return;
    CGRect frameInWin = [view convertRect:view.bounds toView:window];
    CGFloat w = frameInWin.size.width;
    CGFloat h = frameInWin.size.height;
    CGFloat minScreen = MIN(window.bounds.size.width, window.bounds.size.height);

    // Candidate board view: nearly square, between 55% and 102% of screen width
    if (w >= minScreen * 0.55 && h >= minScreen * 0.55 && w <= minScreen * 1.02 && h <= minScreen * 1.02) {
        CGFloat aspect = MIN(w, h) / MAX(w, h);
        if (aspect >= 0.94) {
            NSString *cls = NSStringFromClass([view class]).lowercaseString;
            CGFloat bonus = 1.0;
            if ([cls containsString:@"board"] || [cls containsString:@"chess"] ||
                [cls containsString:@"skview"] || [cls containsString:@"scnview"] || [cls containsString:@"mtkview"]) {
                bonus = 1.35;
            }
            // Prefer views that aren't the full-screen root view
            if (h < window.bounds.size.height * 0.85) bonus *= 1.2;
            CGFloat score = w * aspect * bonus;
            if (score > *bestScore) {
                *bestScore = score;
                *bestRect = frameInWin;
            }
        }
    }

    for (UIView *sub in view.subviews) {
        [self scanView:sub inWindow:window bestRect:bestRect bestScore:bestScore depth:depth + 1];
    }
}

+ (CGRect)findBoardFrameInViewHierarchy:(UIWindow *)window {
    if (!window || ![NSThread isMainThread] || [CDScopeGuard isVisionOnlyHost]) return CGRectZero;
    CGRect best = CGRectZero;
    CGFloat bestScore = 0.0;
    @try {
        [self scanView:window inWindow:window bestRect:&best bestScore:&bestScore depth:0];
    } @catch (NSException *e) { (void)e; }
    return best;
}


+ (chessdad::RGBImage)rgbaImageFromCGImage:(CGImageRef)image width:(int)width height:(int)height {
    chessdad::RGBImage out;
    if (!image || width < 1 || height < 1 || width > 4096 || height > 4096) return out;
    out.width = width; out.height = height; out.channels = 4;
    const size_t bytesPerRow = (size_t)width * 4; // explicit, no padding
    out.data.assign(bytesPerRow * (size_t)height, 255);
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    if (!cs) cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef bmp = CGBitmapContextCreate(out.data.data(), (size_t)width, (size_t)height, 8, bytesPerRow, cs,
                                             kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(cs);
    if (!bmp) { return chessdad::RGBImage(); }
    CGContextSetInterpolationQuality(bmp, kCGInterpolationMedium);
    CGContextDrawImage(bmp, CGRectMake(0, 0, width, height), image);
    CGContextRelease(bmp);
    return out;
}

+ (chessdad::RGBImage)captureWindowRGB:(UIWindow *)window {
    chessdad::RGBImage out;
    if (![NSThread isMainThread] || !window || window.hidden) return out;
    if ([NSStringFromClass([window class]) isEqualToString:@"CDOverlayWindow"]) return out;
    // Browsers, Discord and Unity crash inside drawViewHierarchyInRect:. Never call it there.
    if ([CDScopeGuard forbidsWindowDrawing]) return out;
    if (!window.windowScene || window.windowScene.activationState != UISceneActivationStateForegroundActive) return out;
    // drawViewHierarchyInRect: deadlocks the main thread if it is re-entered
    // from layout, display, or a second timer fire.
    static BOOL inCapture = NO;
    if (inCapture) return out;
#ifdef __APPLE__
    // Memory guard: refuse snapshot only under severe Jetsam pressure (< 32 MB available; 1x snapshot is ~1.5 MB).
    size_t avail = os_proc_available_memory();
    if (avail > 0 && avail < (32u * 1024u * 1024u)) return out;
#endif
    @autoreleasepool {
    inCapture = YES;
    @try {

    CGSize sz = window.bounds.size;
    int W = (int)floor(sz.width);
    int H = (int)floor(sz.height);
    if (W < 64 || H < 64 || W > 2048 || H > 2048) return out;

    // Render at 1.0x point scale into RGBA bitmap; reuse renderer across identical frame dimensions.
    // Never fall back to [window.layer renderInContext:] — it crashes WKWebView / CAMetalLayer hosts.
    static UIGraphicsImageRenderer *cachedRenderer = nil;
    static int cachedW = 0, cachedH = 0;
    if (!cachedRenderer || cachedW != W || cachedH != H) {
        UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
        fmt.scale = 1.0;
        fmt.opaque = YES;
        cachedRenderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(W, H) format:fmt];
        cachedW = W;
        cachedH = H;
    }

    __block BOOL drewOK = NO;
    UIImage *snapshot = [cachedRenderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        (void)ctx;
        drewOK = [window drawViewHierarchyInRect:CGRectMake(0, 0, W, H) afterScreenUpdates:NO];
    }];
    if (!drewOK || !snapshot) return out;

    CGImageRef cgImg = snapshot.CGImage;
    if (!cgImg) return out;

    out = [self rgbaImageFromCGImage:cgImg width:W height:H];
    } @catch (NSException *e) {
        NSLog(@"[ChessDaD] captureWindowRGB exception guarded: %@", e);
        out.data.clear();
        out.width = out.height = 0;
    } @finally {
        inCapture = NO;
    }
    }
    return out;
}

+ (int)squareForPoint:(CGPoint)pt inBoardFrame:(CGRect)boardFrame whiteAtBottom:(BOOL)whiteAtBottom {
    if (CGRectIsEmpty(boardFrame) || !CGRectContainsPoint(boardFrame, pt)) return -1;
    CGFloat sqW = boardFrame.size.width / 8.0;
    CGFloat sqH = boardFrame.size.height / 8.0;
    int col = (int)floor((pt.x - boardFrame.origin.x) / sqW);
    int row = (int)floor((pt.y - boardFrame.origin.y) / sqH);
    if (col < 0 || col > 7 || row < 0 || row > 7) return -1;
    int file = whiteAtBottom ? col : (7 - col);
    int rank = whiteAtBottom ? (7 - row) : row;
    return chessdad::makeSquare(file, rank);
}

@end

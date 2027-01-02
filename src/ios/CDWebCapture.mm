#import "CDWebCapture.h"
#import "CDSafeSend.h"
#import <WebKit/WebKit.h>
#import <QuartzCore/QuartzCore.h>
#include <os/proc.h>
#include <atomic>
#include <memory>

static NSHashTable<UIView *> *CDTrackedWebViews(void) {
    static NSHashTable<UIView *> *t;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ t = [NSHashTable weakObjectsHashTable]; });
    return t;
}

static BOOL gSnapshotInFlight = NO;
static NSTimeInterval gLastSnapshotStart = 0;

@implementation CDWebCapture

+ (void)noteWebView:(UIView *)webView {
    if (!webView) return;
    @synchronized (CDTrackedWebViews()) {
        [CDTrackedWebViews() addObject:webView];
    }
}

+ (NSUInteger)trackedCount {
    @synchronized (CDTrackedWebViews()) { return CDTrackedWebViews().count; }
}

+ (BOOL)largeWebSheetIsVisible {
    CGRect frame = CGRectZero, screen = CGRectZero;
    UIView *view = [self visibleWebViewWithFrame:&frame screenBounds:&screen];
    if (!view || screen.size.width < 1 || screen.size.height < 1) return NO;
    CGFloat area = MAX(0, frame.size.width) * MAX(0, frame.size.height);
    CGFloat screenArea = screen.size.width * screen.size.height;
    return area > screenArea * 0.45;
}

+ (void)harvestWebViewsInView:(UIView *)view depth:(int)depth budget:(int *)budget {
    if (!view || !budget || *budget <= 0 || depth > 18) return;
    @try {
        (*budget)--;
        if (CDObjectIsKindOfClassNamed(view, "WKWebView")) [self noteWebView:view];
        NSArray *subs = nil;
        if ([view respondsToSelector:@selector(subviews)]) subs = ((UIView *)view).subviews;
        int n = 0;
        for (UIView *sub in subs) {
            if (++n > 50 || *budget <= 0) break;
            [self harvestWebViewsInView:sub depth:depth + 1 budget:budget];
        }
    } @catch (NSException *e) { (void)e; }
}

+ (void)harvestHostWebViews {
    if (![NSThread isMainThread]) return;
    int budget = 400;
    @try {
        for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
            if (![scene isKindOfClass:[UIWindowScene class]]) continue;
            for (UIWindow *w in ((UIWindowScene *)scene).windows) {
                if ([NSStringFromClass(w.class) isEqualToString:@"CDOverlayWindow"]) continue;
                [self harvestWebViewsInView:w depth:0 budget:&budget];
            }
        }
    } @catch (NSException *e) { (void)e; }
}

+ (UIView *)visibleWebViewWithFrame:(CGRect *)frameInScreenOut screenBounds:(CGRect *)screenOut {
    if (![NSThread isMainThread]) return nil;
    NSArray<UIView *> *all;
    @synchronized (CDTrackedWebViews()) { all = CDTrackedWebViews().allObjects; }
    std::vector<chessdad::WebCandidate> cands;
    NSMutableArray<UIView *> *views = [NSMutableArray array];
    NSMutableArray<NSValue *> *frames = [NSMutableArray array];
    NSMutableArray<NSValue *> *screens = [NSMutableArray array];
    for (UIView *v in all) {
        @try {
            if (!CDObjectIsKindOfClassNamed(v, "UIView")) continue;
            UIWindow *win = (UIWindow *)CDSafeSendObject(v, "window");
            chessdad::WebCandidate c;
            c.hasWindow = (win != nil);
            c.hidden = CDSafeSendBool(v, "isHidden", NO);
            c.alpha = CDSafeSendDouble(v, "alpha", 1.0);
            // Check ancestors for hidden/transparent containers without enumerating children.
            UIView *p = (UIView *)CDSafeSendObject(v, "superview");
            for (int d = 0; p && d < 40; d++, p = (UIView *)CDSafeSendObject(p, "superview")) {
                if (CDSafeSendBool(p, "isHidden", NO)) c.hidden = YES;
                if (CDSafeSendDouble(p, "alpha", 1.0) <= 0.05) c.alpha = 0;
            }
            CGRect bounds = CDSafeSendRect(v, "bounds");
            CGRect f = win ? CDSafeConvertRectToView(v, bounds, win) : bounds;
            CGRect screen = win ? CDSafeSendRect(win, "bounds") : CGRectZero;
            c.x = f.origin.x; c.y = f.origin.y; c.w = f.size.width; c.h = f.size.height;
            CGRect vis = CGRectIntersection(f, screen);
            c.visibleArea = CGRectIsNull(vis) ? 0 : vis.size.width * vis.size.height;
            if (win && win.hidden) c.hidden = YES;
            cands.push_back(c);
            [views addObject:v];
            [frames addObject:[NSValue valueWithCGRect:f]];
            [screens addObject:[NSValue valueWithCGRect:screen]];
        } @catch (NSException *e) { (void)e; }
    }
    int idx = chessdad::pickVisibleWebView(cands);
    if (idx < 0) idx = chessdad::pickFallbackWebView(cands);
    if (idx < 0) return nil;
    if (frameInScreenOut) *frameInScreenOut = [frames[(NSUInteger)idx] CGRectValue];
    if (screenOut) *screenOut = [screens[(NSUInteger)idx] CGRectValue];
    return views[(NSUInteger)idx];
}

+ (BOOL)snapshotVisibleWebView:(void (^)(UIImage *, CGRect, CGRect, NSString *))completion
                        reason:(NSString **)reason {
    if (![NSThread isMainThread]) { if (reason) *reason = @"not main thread"; return NO; }
    if (gSnapshotInFlight) { if (reason) *reason = @"snapshot already in flight"; return NO; }
    NSTimeInterval now = CACurrentMediaTime();
    if (gLastSnapshotStart > 0 && now - gLastSnapshotStart < 0.45) { if (reason) *reason = @"rate limited"; return NO; }
    size_t avail = os_proc_available_memory();
    if (avail > 0 && avail < (48u * 1024u * 1024u)) { if (reason) *reason = @"low memory"; return NO; }

    CGRect frame = CGRectZero, screen = CGRectZero;
    UIView *view = [self visibleWebViewWithFrame:&frame screenBounds:&screen];
    if (!view) {
        static NSTimeInterval lastHarvest = 0;
        if (now - lastHarvest > 1.0) {
            lastHarvest = now;
            [self harvestHostWebViews];
            view = [self visibleWebViewWithFrame:&frame screenBounds:&screen];
        }
    }
    if (!view) {
        if (reason) *reason = [NSString stringWithFormat:@"no webview (tracked=%lu)", (unsigned long)[self trackedCount]];
        return NO;
    }
    if (!CDObjectIsKindOfClassNamed(view, "WKWebView") ||
        !CDCanSend(view, @selector(takeSnapshotWithConfiguration:completionHandler:), 'v')) {
        if (reason) *reason = @"web view does not support takeSnapshot";
        return NO;
    }
    WKWebView *wv = (WKWebView *)view;
    gSnapshotInFlight = YES;
    gLastSnapshotStart = now;
    CGRect f = frame, s = screen;
    auto gate = std::make_shared<std::atomic<int>>(0);
    void (^deliver)(UIImage *, NSString *) = ^(UIImage *image, NSString *why) {
        if (gate->exchange(1) != 0) return;
        void (^finish)(void) = ^{
            gSnapshotInFlight = NO;
            if (completion) completion(why ? nil : image, f, s, why);
        };
        if ([NSThread isMainThread]) finish();
        else dispatch_async(dispatch_get_main_queue(), finish);
    };
    @try {
        [wv takeSnapshotWithConfiguration:nil completionHandler:^(UIImage *image, NSError *error) {
            NSString *why = nil;
            if (!image || !image.CGImage) {
                why = error ? [NSString stringWithFormat:@"snapshot nil (%@)", error.localizedDescription ?: @"error"] : @"snapshot nil";
            }
            deliver(image, why);
        }];
    } @catch (NSException *e) {
        gSnapshotInFlight = NO;
        if (reason) *reason = [NSString stringWithFormat:@"takeSnapshot exception: %@", e.reason ?: @"?"];
        return NO;
    }
    // Watchdog: if WebKit never calls back, release the in-flight slot once.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (CACurrentMediaTime() - gLastSnapshotStart >= 1.9)
            deliver(nil, @"snapshot timeout");
    });
    return YES;
}

+ (chessdad::RGBImage)screenImageFromWebSnapshot:(UIImage *)image frame:(CGRect)frame screen:(CGRect)screen {
    chessdad::RGBImage out;
    if (!image || !image.CGImage) return out;
    chessdad::ScreenPlacement p = chessdad::placeWebSnapshot(screen.size.width, screen.size.height,
                                                            frame.origin.x, frame.origin.y,
                                                            frame.size.width, frame.size.height);
    if (!p.valid) return out;
    @autoreleasepool {
        size_t W = (size_t)p.screenW, H = (size_t)p.screenH;
        out.width = (int)W; out.height = (int)H; out.channels = 4;
        out.data.assign(W * H * 4, 255); // white background
        CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        if (!cs) cs = CGColorSpaceCreateDeviceRGB();
        CGContextRef ctx = CGBitmapContextCreate(out.data.data(), W, H, 8, W * 4, cs,
                                                 kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
        CGColorSpaceRelease(cs);
        if (!ctx) { out = chessdad::RGBImage(); return out; }
        // Bitmap contexts are bottom-up in user space; flip so y grows downward like UIKit.
        CGContextTranslateCTM(ctx, 0, (CGFloat)H);
        CGContextScaleCTM(ctx, 1, -1);
        CGContextDrawImage(ctx, CGRectMake(p.dstX, p.dstY, p.dstW, p.dstH), image.CGImage);
        CGContextRelease(ctx);
    }
    return out;
}

@end

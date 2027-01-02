#import <UIKit/UIKit.h>
#import "CDScopeGuard.h"
#import "CDController.h"
#import "CDModelReader.h"
#import "CDLogger.h"
#import "CDWebCapture.h"
#import <objc/runtime.h>

static BOOL gChessDaDAllowed = NO;
static BOOL gWebTrackerInstalled = NO;

// Record live WKWebView instances without walking the host view tree.
// Safe to call repeatedly until WebKit is loaded.
static void CDInstallWebViewTracker(void) {
    if (gWebTrackerInstalled) return;
    Class cls = objc_getClass("WKWebView");
    if (!cls) return;
    SEL sel = sel_registerName("didMoveToWindow");
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) return;
    Class superCls = class_getSuperclass(cls);
    Method superMethod = superCls ? class_getInstanceMethod(superCls, sel) : NULL;
    IMP orig = method_getImplementation(m);
    const char *types = method_getTypeEncoding(m);
    IMP repl = imp_implementationWithBlock(^(id webSelf) {
        if (orig) ((void (*)(id, SEL))orig)(webSelf, sel);
        @try {
            if ([webSelf isKindOfClass:cls]) {
                [CDWebCapture noteWebView:(UIView *)webSelf];
            }
        } @catch (NSException *e) { (void)e; }
    });
    if (m != superMethod) {
        method_setImplementation(m, repl);
    } else if (types) {
        class_addMethod(cls, sel, repl, types);
    }
    gWebTrackerInstalled = YES;
}

%group ChessDaDHooks

%hook UIWindow

- (void)sendEvent:(UIEvent *)event {
    %orig;
    if (!gChessDaDAllowed || !event || event.type != UIEventTypeTouches) return;
    @try {
        if ([NSStringFromClass([self class]) isEqualToString:@"CDOverlayWindow"]) return;

        for (UITouch *touch in [event allTouches]) {
            CGPoint pt = [touch locationInView:self];
            switch (touch.phase) {
                case UITouchPhaseBegan:
                    [[CDController sharedController] handleTouchBeganAtPoint:pt];
                    break;
                case UITouchPhaseMoved:
                    [[CDController sharedController] handleTouchMovedAtPoint:pt];
                    break;
                case UITouchPhaseEnded:
                case UITouchPhaseCancelled:
                    [[CDController sharedController] handleTouchEndedAtPoint:pt];
                    break;
                default:
                    break;
            }
        }
    } @catch (NSException *e) {
        NSLog(@"[ChessDaD] sendEvent exception guarded: %@", e);
    }
}

- (void)makeKeyAndVisible {
    %orig;
    if (!gChessDaDAllowed) return;
    @try {
        if ([NSStringFromClass([self class]) isEqualToString:@"CDOverlayWindow"]) return;
        CDInstallWebViewTracker();
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            @try {
                CDInstallWebViewTracker();
                [[CDController sharedController] startIfAllowed];
            } @catch (NSException *e) {
                NSLog(@"[ChessDaD] startIfAllowed exception guarded: %@", e);
            }
        });
    } @catch (NSException *e) {
        NSLog(@"[ChessDaD] makeKeyAndVisible exception guarded: %@", e);
    }
}

%end

%end

%ctor {
    @autoreleasepool {
        @try {
            NSString *bid = NSBundle.mainBundle.bundleIdentifier ?: @"nil";
            CDLog(@"CTOR", @"dylib loaded in %@ (pid=%d)", bid, (int)getpid());
            // Only guard against Settings itself (com.apple.preferences) and inert/mismatched filter
            BOOL blocked = [CDScopeGuard isCurrentProcessBlocked];
            BOOL isTarget = !blocked && [CDModelReader isTargetApplication];
            if (blocked || !isTarget) {
                gChessDaDAllowed = NO;
                CDLog(@"CTOR", @"Gated OUT (blocked=%d target=%d bundle=%@)", blocked ? 1 : 0, isTarget ? 1 : 0, bid);
                return;
            }
            gChessDaDAllowed = YES;
            [CDLogger installCrashHandlersWithJailbreakRoot:nil];
            CDLog(@"CTOR", @"Gated IN (bundle=%@ path=%@)", bid, NSBundle.mainBundle.bundlePath ?: @"nil");
            %init(ChessDaDHooks);
            CDInstallWebViewTracker();

            // Fallback attach in case keyWindow was already visible before ctor finished
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                @try {
                    CDInstallWebViewTracker();
                    [[CDController sharedController] startIfAllowed];
                } @catch (NSException *e) {
                    NSLog(@"[ChessDaD] ctor fallback startIfAllowed exception guarded: %@", e);
                }
            });
        } @catch (NSException *e) {
            gChessDaDAllowed = NO;
            CDLog(@"ERROR", @"ctor exception guarded: %@", e);
            NSLog(@"[ChessDaD] ctor exception guarded: %@", e);
        }
    }
}

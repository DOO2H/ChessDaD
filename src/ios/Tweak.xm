#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import "CDScopeGuard.h"
#import "CDController.h"
#import "CDModelReader.h"

static BOOL gChessDaDAllowed = NO;

%group ChessDaDHooks

%hook UIWindow

- (void)sendEvent:(UIEvent *)event {
    %orig;
    if (!gChessDaDAllowed || event.type != UIEventTypeTouches) return;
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
}

- (void)makeKeyAndVisible {
    %orig;
    if (!gChessDaDAllowed) return;
    if ([NSStringFromClass([self class]) isEqualToString:@"CDOverlayWindow"]) return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [[CDController sharedController] startIfAllowed];
    });
}

%end

%hook CALayer

- (void)setNeedsDisplay {
    %orig;
    if (gChessDaDAllowed) {
        [[CDController sharedController] notifyLayerChanged];
    }
}

%end

%end

%ctor {
    // Hard-block known online chess apps & system processes even if filter plist is manually edited
    if ([CDScopeGuard isCurrentProcessBlocked] || ![CDModelReader isTargetApplication]) {
        gChessDaDAllowed = NO;
        return;
    }
    gChessDaDAllowed = YES;
    %init(ChessDaDHooks);

    // Fallback attach in case keyWindow was already visible before ctor finished
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [[CDController sharedController] startIfAllowed];
    });
}

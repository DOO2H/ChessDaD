#pragma once
#import <UIKit/UIKit.h>
#import "CDConfig.h"
#include "../core/CDChessEngineCore.hpp"
#include "../core/CDExplainer.hpp"

NS_ASSUME_NONNULL_BEGIN

@protocol CDOverlayActionDelegate <NSObject>
- (void)overlayDidChangeConfig:(CDConfig *)config;
- (void)overlayDidRequestCalibrate;
- (void)overlayDidRequestResync;
- (void)overlayDidToggleOrientation:(BOOL)whiteAtBottom;
@optional
- (void)overlayDidTapFloatingButton;
- (void)overlayDidTapFloatingButton:(BOOL)openingMenu;
@end

@interface CDOverlayWindow : UIWindow

@property (nonatomic, weak, nullable) id<CDOverlayActionDelegate> actionDelegate;
@property (nonatomic, assign) CGRect boardFrame;

- (instancetype)initWithWindowScene:(nullable UIWindowScene *)scene;

- (void)updateAnalysis:(const chessdad::AnalysisResult &)analysis
                 board:(const chessdad::ChessBoard &)board
           explanation:(const chessdad::MoveExplanation &)explanation
                config:(CDConfig *)config;

- (void)showWaitingForTurn:(BOOL)whiteToMove config:(CDConfig *)config;
- (void)showBlunderWarning:(const chessdad::BlunderWarning &)warning config:(CDConfig *)config;
- (void)hideBlunderWarning;
- (void)showStatusToast:(NSString *)message;
- (void)clearBoardOverlay;
- (void)applyConfig:(CDConfig *)config;

@end

NS_ASSUME_NONNULL_END

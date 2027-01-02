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
- (void)overlayDidRequestShowHints;
- (void)overlayDidToggleStandbyMode:(BOOL)active;
- (void)overlayDidRequestCopyFEN;
- (void)overlayDidRequestCopyPGN;
@end

@interface CDOverlayWindow : UIWindow

@property (nonatomic, weak, nullable) id<CDOverlayActionDelegate> actionDelegate;
@property (nonatomic, assign) CGRect boardFrame;
@property (nonatomic, assign) BOOL reviewMode;
@property (nonatomic, assign) BOOL hintsActive;
@property (nonatomic, assign) BOOL standbyMode;

- (instancetype)initWithWindowScene:(nullable UIWindowScene *)scene;

- (void)updateAnalysis:(const chessdad::AnalysisResult &)analysis
                 board:(const chessdad::ChessBoard &)board
           explanation:(const chessdad::MoveExplanation &)explanation
                config:(CDConfig *)config;

- (void)updateThreatMove:(const chessdad::Move &)threatMove forBoard:(const chessdad::ChessBoard &)board;
- (void)clearThreatMove;
- (void)showMoveQualityBadge:(const chessdad::MoveQualityBadge &)badge;
- (void)clearMoveQualityBadge;
- (void)setBoardOverlayFaded:(BOOL)faded;

- (void)showWaitingForTurn:(BOOL)whiteToMove config:(CDConfig *)config;
- (void)showBlunderWarning:(const chessdad::BlunderWarning &)warning config:(CDConfig *)config;
- (void)hideBlunderWarning;
- (void)showStatusToast:(NSString *)message;
- (void)clearBoardOverlay;
- (void)applyConfig:(CDConfig *)config;

@end

NS_ASSUME_NONNULL_END

#pragma once
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#include "../core/CDStockfishWrapper.hpp"
#include "../core/CDExplainer.hpp"

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, CDEnginePreset) {
    CDEnginePresetBalanced    = 0, // 2 threads, 64MB, 1.0s
    CDEnginePresetFast        = 1, // 2 threads, 32MB, 0.4s
    CDEnginePresetMaxAccuracy = 2, // 2 threads, 64MB, 2.5s / depth 22
    CDEnginePresetTrainingElo = 3  // UCI_LimitStrength + UCI_Elo
};

typedef NS_ENUM(NSInteger, CDBlunderSensitivity) {
    CDBlunderSensitivityOff         = 0,
    CDBlunderSensitivityStrict      = 1, // 35 / 80 / 150 cp
    CDBlunderSensitivityNormal      = 2, // 50 / 100 / 200 cp
    CDBlunderSensitivityBlunderOnly = 3  // 200 cp only
};

typedef NS_ENUM(NSInteger, CDArrowStyle) {
    CDArrowStyleClassic = 0,
    CDArrowStyleNeon    = 1,
    CDArrowStyleMinimal = 2
};

typedef NS_ENUM(NSInteger, CDThemeStyle) {
    CDThemeStyleMidnight = 0,
    CDThemeStyleEmerald  = 1,
    CDThemeStyleRoyal    = 2
};

typedef NS_ENUM(NSInteger, CDHintSide) {
    CDHintSideBoth      = 0,
    CDHintSideMySide    = 1,
    CDHintSideWhiteOnly = 2,
    CDHintSideBlackOnly = 3
};

@interface CDConfig : NSObject

@property (nonatomic, assign) BOOL enabled;
@property (nonatomic, assign) NSInteger language; // 0 = Arabic, 1 = English
@property (nonatomic, assign) CDEnginePreset preset;
@property (nonatomic, assign) NSInteger trainingElo;
@property (nonatomic, assign) NSInteger skillLevel;
@property (nonatomic, assign) NSInteger threads;
@property (nonatomic, assign) NSInteger hashMB;
@property (nonatomic, assign) NSInteger moveTimeMs;
@property (nonatomic, assign) NSInteger maxDepth;
@property (nonatomic, assign) NSInteger multiPV;
@property (nonatomic, assign) BOOL showEvalBar;
@property (nonatomic, assign) BOOL showPVPreview;
@property (nonatomic, assign) BOOL showExplanationPanel;
@property (nonatomic, assign) BOOL showThreatArrow;
@property (nonatomic, assign) BOOL showHangingPieces;
@property (nonatomic, assign) BOOL showMoveQuality;
@property (nonatomic, assign) BOOL smartFadeOnTouch;
@property (nonatomic, assign) BOOL ponderOnOpponentTurn;
@property (nonatomic, assign) CGFloat arrowOpacity;
@property (nonatomic, assign) CDBlunderSensitivity blunderSensitivity;
@property (nonatomic, assign) CDArrowStyle arrowStyle;
@property (nonatomic, assign) CDThemeStyle theme;
@property (nonatomic, assign) CDHintSide hintSide;
@property (nonatomic, assign) NSInteger panelPosition; // 0 = Top, 1 = Bottom
@property (nonatomic, assign) BOOL whiteAtBottom;
@property (nonatomic, assign) BOOL diagnosticsEnabled;
@property (nonatomic, assign) CGFloat floatingButtonX;
@property (nonatomic, assign) CGFloat floatingButtonY;
@property (nonatomic, assign, readonly) NSTimeInterval lastLocalSaveTime;

+ (instancetype)sharedConfig;
- (void)reload;
- (void)save;

- (chessdad::EngineConfig)toEngineConfigApplyingThermalCap:(BOOL)applyThermalCap;
- (chessdad::BlunderThresholds)toBlunderThresholds;
- (chessdad::Language)toCoreLanguage;

@end

NS_ASSUME_NONNULL_END

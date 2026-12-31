#import "CDConfig.h"
#import "CDPaths.h"
#include <notify.h>

static NSString *const kCDPrefsChangedNotification = @"com.doo2h.chessdad/prefsChanged";

@implementation CDConfig

+ (instancetype)sharedConfig {
    static CDConfig *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[CDConfig alloc] init];
    });
    return instance;
}

- (instancetype)init {
    if ((self = [super init])) {
        [self applyDefaults];
        [self reload];
    }
    return self;
}

- (void)applyDefaults {
    self.enabled              = YES;
    self.language             = 0; // Arabic default
    self.preset               = CDEnginePresetBalanced;
    self.trainingElo          = 1600;
    self.skillLevel           = 20;
    self.threads              = 2;  // A15 2 P-cores
    self.hashMB               = 64; // Jetsam-safe
    self.moveTimeMs           = 1000;
    self.maxDepth             = 0;
    self.multiPV              = 3;
    self.showEvalBar          = YES;
    self.showPVPreview        = YES;
    self.showExplanationPanel = YES;
    self.blunderSensitivity   = CDBlunderSensitivityNormal;
    self.arrowStyle           = CDArrowStyleClassic;
    self.theme                = CDThemeStyleMidnight;
    self.panelPosition        = 0;
    self.whiteAtBottom        = YES;
    self.diagnosticsEnabled   = NO;
    self.floatingButtonX      = -1.0; // auto-place
    self.floatingButtonY      = -1.0;
}

- (NSDictionary *)loadDict {
    NSString *primary = [CDPaths prefsPlistPath];
    NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:primary];
    if (d.count > 0) return d;
    NSString *mirror = [CDPaths sharedPrefsMirrorPath];
    d = [NSDictionary dictionaryWithContentsOfFile:mirror];
    return d ?: @{};
}

- (void)reload {
    NSDictionary *d = [self loadDict];
    if (!d.count) return;
    if (d[@"enabled"])              self.enabled              = [d[@"enabled"] boolValue];
    if (d[@"language"])             self.language             = [d[@"language"] integerValue];
    if (d[@"preset"])               self.preset               = (CDEnginePreset)[d[@"preset"] integerValue];
    if (d[@"trainingElo"])          self.trainingElo          = [d[@"trainingElo"] integerValue];
    if (d[@"skillLevel"])           self.skillLevel           = [d[@"skillLevel"] integerValue];
    if (d[@"threads"])              self.threads              = [d[@"threads"] integerValue];
    if (d[@"hashMB"])               self.hashMB               = [d[@"hashMB"] integerValue];
    if (d[@"moveTimeMs"])           self.moveTimeMs           = [d[@"moveTimeMs"] integerValue];
    if (d[@"maxDepth"])             self.maxDepth             = [d[@"maxDepth"] integerValue];
    if (d[@"multiPV"])              self.multiPV              = [d[@"multiPV"] integerValue];
    if (d[@"showEvalBar"])          self.showEvalBar          = [d[@"showEvalBar"] boolValue];
    if (d[@"showPVPreview"])        self.showPVPreview        = [d[@"showPVPreview"] boolValue];
    if (d[@"showExplanationPanel"]) self.showExplanationPanel = [d[@"showExplanationPanel"] boolValue];
    if (d[@"blunderSensitivity"])   self.blunderSensitivity   = (CDBlunderSensitivity)[d[@"blunderSensitivity"] integerValue];
    if (d[@"arrowStyle"])           self.arrowStyle           = (CDArrowStyle)[d[@"arrowStyle"] integerValue];
    if (d[@"theme"])                self.theme                = (CDThemeStyle)[d[@"theme"] integerValue];
    if (d[@"panelPosition"])        self.panelPosition        = [d[@"panelPosition"] integerValue];
    if (d[@"diagnosticsEnabled"])   self.diagnosticsEnabled   = [d[@"diagnosticsEnabled"] boolValue];
    if (d[@"whiteAtBottom"])        self.whiteAtBottom        = [d[@"whiteAtBottom"] boolValue];
    if (d[@"floatingButtonX"])      self.floatingButtonX      = [d[@"floatingButtonX"] doubleValue];
    if (d[@"floatingButtonY"])      self.floatingButtonY      = [d[@"floatingButtonY"] doubleValue];
}

- (void)save {
    NSDictionary *d = @{
        @"enabled": @(self.enabled),
        @"language": @(self.language),
        @"preset": @(self.preset),
        @"trainingElo": @(self.trainingElo),
        @"skillLevel": @(self.skillLevel),
        @"threads": @(self.threads),
        @"hashMB": @(self.hashMB),
        @"moveTimeMs": @(self.moveTimeMs),
        @"maxDepth": @(self.maxDepth),
        @"multiPV": @(self.multiPV),
        @"showEvalBar": @(self.showEvalBar),
        @"showPVPreview": @(self.showPVPreview),
        @"showExplanationPanel": @(self.showExplanationPanel),
        @"blunderSensitivity": @(self.blunderSensitivity),
        @"arrowStyle": @(self.arrowStyle),
        @"theme": @(self.theme),
        @"panelPosition": @(self.panelPosition),
        @"whiteAtBottom": @(self.whiteAtBottom),
        @"diagnosticsEnabled": @(self.diagnosticsEnabled),
        @"floatingButtonX": @(self.floatingButtonX),
        @"floatingButtonY": @(self.floatingButtonY),
    };

    NSData *plistData = [NSPropertyListSerialization dataWithPropertyList:d
                                                                   format:NSPropertyListBinaryFormat_v1_0
                                                                  options:0
                                                                    error:nil];
    if (!plistData) return;

    NSArray<NSString *> *targets = @[[CDPaths prefsPlistPath], [CDPaths sharedPrefsMirrorPath]];
    for (NSString *path in targets) {
        NSString *dir = [path stringByDeletingLastPathComponent];
        [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
        [plistData writeToFile:path atomically:YES];
    }
    notify_post(kCDPrefsChangedNotification.UTF8String);
}

- (chessdad::EngineConfig)toEngineConfigApplyingThermalCap:(BOOL)applyThermalCap {
    chessdad::EngineConfig cfg;
    switch (self.preset) {
        case CDEnginePresetFast:
            cfg = chessdad::StockfishWrapper::presetFast();
            break;
        case CDEnginePresetMaxAccuracy:
            cfg = chessdad::StockfishWrapper::presetMaxAccuracy();
            break;
        case CDEnginePresetTrainingElo:
            cfg = chessdad::StockfishWrapper::presetTrainingElo((int)self.trainingElo);
            break;
        case CDEnginePresetBalanced:
        default:
            cfg = chessdad::StockfishWrapper::presetBalanced();
            if (self.moveTimeMs >= 200) cfg.moveTimeMs = (int)self.moveTimeMs;
            if (self.maxDepth > 0) cfg.maxDepth = (int)self.maxDepth;
            break;
    }
    cfg.threads = (int)MAX(1, MIN(3, self.threads));
    cfg.hashMB  = (int)MAX(16, MIN(128, self.hashMB));
    cfg.multiPV = (int)MAX(1, MIN(3, self.multiPV));
    if (!cfg.limitStrength) {
        cfg.skillLevel = (int)MAX(0, MIN(20, self.skillLevel));
    }

    // iPhone 13 Pro Max (A15) thermal-throttling protection
    if (applyThermalCap) {
        NSProcessInfoThermalState thermal = NSProcessInfo.processInfo.thermalState;
        if (thermal == NSProcessInfoThermalStateSerious) {
            cfg.threads = MIN(cfg.threads, 2);
            cfg.moveTimeMs = MIN(cfg.moveTimeMs, 1000);
        } else if (thermal == NSProcessInfoThermalStateCritical) {
            cfg.threads = 1;
            cfg.moveTimeMs = MIN(cfg.moveTimeMs, 500);
        }
    }
    return cfg;
}

- (chessdad::BlunderThresholds)toBlunderThresholds {
    chessdad::BlunderThresholds t;
    switch (self.blunderSensitivity) {
        case CDBlunderSensitivityStrict:
            t.inaccuracyCp = 35; t.mistakeCp = 80; t.blunderCp = 150;
            break;
        case CDBlunderSensitivityBlunderOnly:
            t.inaccuracyCp = 9999; t.mistakeCp = 9999; t.blunderCp = 200;
            break;
        case CDBlunderSensitivityNormal:
        default:
            t.inaccuracyCp = 50; t.mistakeCp = 100; t.blunderCp = 200;
            break;
    }
    return t;
}

- (chessdad::Language)toCoreLanguage {
    return (self.language == 1) ? chessdad::Language::English : chessdad::Language::Arabic;
}

@end

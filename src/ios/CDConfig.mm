#import "CDConfig.h"
#import "CDPaths.h"
#include <notify.h>
#include <sys/stat.h>

static NSString *const kCDPrefsChangedNotification = @"com.doo2h.chessdad/prefsChanged";
static NSString *const kCDLocalDefaultsKey = @"com.doo2h.chessdad.localPrefs";

@interface CDConfig ()
@property (nonatomic, assign, readwrite) NSTimeInterval lastLocalSaveTime;
@end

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
    self.threads              = 2;  // A15 2 Avalanche P-cores
    self.hashMB               = 32; // Balanced for 6 GB RAM (auto-clamped on lower-RAM devices)
    self.moveTimeMs           = 1000;
    self.maxDepth             = 0;
    self.multiPV              = 3;
    self.showEvalBar          = YES;
    self.showPVPreview        = YES;
    self.showExplanationPanel = YES;
    self.showThreatArrow      = YES;
    self.showHangingPieces    = YES;
    self.showMoveQuality      = YES;
    self.smartFadeOnTouch     = YES;
    self.ponderOnOpponentTurn = YES;
    self.arrowOpacity         = 0.92;
    self.blunderSensitivity   = CDBlunderSensitivityNormal;
    self.arrowStyle           = CDArrowStyleClassic;
    self.theme                = CDThemeStyleMidnight;
    self.hintSide             = CDHintSideBoth;
    self.panelPosition        = 0;
    self.whiteAtBottom        = YES;
    self.diagnosticsEnabled   = NO;
    self.floatingButtonX      = -1.0; // auto-place
    self.floatingButtonY      = -1.0;
}

static NSDictionary *CDReadPlistSafe(NSString *path, NSTimeInterval *mtimeOut) {
    if (!path.length) return nil;
    @try {
        BOOL isDir = NO;
        NSFileManager *fm = [NSFileManager defaultManager];
        if (![fm fileExistsAtPath:path isDirectory:&isDir] || isDir) return nil;
        NSData *data = [NSData dataWithContentsOfFile:path];
        if (!data.length) return nil;
        id obj = [NSPropertyListSerialization propertyListWithData:data
                                                           options:NSPropertyListImmutable
                                                            format:NULL
                                                             error:NULL];
        if (![obj isKindOfClass:[NSDictionary class]]) return nil;
        NSDictionary *dict = (NSDictionary *)obj;
        if (!dict.count) return nil;
        if (mtimeOut) {
            NSTimeInterval ts = 0;
            id mod = dict[@"_modifiedAt"];
            if ([mod isKindOfClass:[NSNumber class]]) {
                ts = [mod doubleValue];
            } else {
                NSDictionary *attrs = [fm attributesOfItemAtPath:path error:nil];
                NSDate *d = attrs[NSFileModificationDate];
                if ([d isKindOfClass:[NSDate class]]) ts = d.timeIntervalSince1970;
            }
            *mtimeOut = ts;
        }
        return dict;
    } @catch (NSException *e) {
        (void)e;
        return nil;
    }
}

- (NSDictionary *)loadDict {
    NSDictionary *best = nil;
    NSTimeInterval bestTime = -1.0;

    NSArray<NSString *> *paths = @[
        [CDPaths prefsPlistPath],
        [CDPaths userDataPrefsPath],
        [CDPaths sharedPrefsMirrorPath],
    ];
    for (NSString *path in paths) {
        NSTimeInterval ts = 0;
        NSDictionary *d = CDReadPlistSafe(path, &ts);
        if (d.count > 0 && (!best || ts > bestTime)) {
            best = d;
            bestTime = ts;
        }
    }

    // In-app sandbox-writable fallback (used when the host app's sandbox denies writing to jbroot prefs)
    id localObj = [[NSUserDefaults standardUserDefaults] objectForKey:kCDLocalDefaultsKey];
    if ([localObj isKindOfClass:[NSDictionary class]]) {
        NSDictionary *local = (NSDictionary *)localObj;
        id mod = local[@"_modifiedAt"];
        NSTimeInterval ts = [mod isKindOfClass:[NSNumber class]] ? [mod doubleValue] : 0;
        if (local.count > 0 && (!best || ts > bestTime)) {
            best = local;
            bestTime = ts;
        }
    }
    return best ?: @{};
}

- (void)reload {
    @synchronized (self) {
        NSDictionary *d = [self loadDict];
        if (!d.count) return;
        if (d[@"enabled"])              self.enabled              = [d[@"enabled"] boolValue];
        if (d[@"language"])             self.language             = [d[@"language"] integerValue];
        if (d[@"preset"])               self.preset               = (CDEnginePreset)[d[@"preset"] integerValue];
        if (d[@"trainingElo"])          self.trainingElo          = MAX(1320, MIN(3190, [d[@"trainingElo"] integerValue]));
        if (d[@"skillLevel"])           self.skillLevel           = MAX(0, MIN(20, [d[@"skillLevel"] integerValue]));
        if (d[@"threads"])              self.threads              = MAX(1, MIN(3, [d[@"threads"] integerValue]));
        if (d[@"hashMB"])               self.hashMB               = MAX(16, MIN(128, [d[@"hashMB"] integerValue]));
        if (d[@"moveTimeMs"])           self.moveTimeMs           = MAX(100, MIN(10000, [d[@"moveTimeMs"] integerValue]));
        if (d[@"maxDepth"])             self.maxDepth             = MAX(0, MIN(40, [d[@"maxDepth"] integerValue]));
        if (d[@"multiPV"])              self.multiPV              = MAX(1, MIN(3, [d[@"multiPV"] integerValue]));
        if (d[@"showEvalBar"])          self.showEvalBar          = [d[@"showEvalBar"] boolValue];
        if (d[@"showPVPreview"])        self.showPVPreview        = [d[@"showPVPreview"] boolValue];
        if (d[@"showExplanationPanel"]) self.showExplanationPanel = [d[@"showExplanationPanel"] boolValue];
        if (d[@"showThreatArrow"])      self.showThreatArrow      = [d[@"showThreatArrow"] boolValue];
        if (d[@"showHangingPieces"])    self.showHangingPieces    = [d[@"showHangingPieces"] boolValue];
        if (d[@"showMoveQuality"])      self.showMoveQuality      = [d[@"showMoveQuality"] boolValue];
        if (d[@"smartFadeOnTouch"])     self.smartFadeOnTouch     = [d[@"smartFadeOnTouch"] boolValue];
        if (d[@"ponderOnOpponentTurn"]) self.ponderOnOpponentTurn = [d[@"ponderOnOpponentTurn"] boolValue];
        if (d[@"arrowOpacity"])         self.arrowOpacity         = MAX(0.35, MIN(1.0, [d[@"arrowOpacity"] doubleValue]));
        if (d[@"blunderSensitivity"])   self.blunderSensitivity   = (CDBlunderSensitivity)MAX(0, MIN(3, [d[@"blunderSensitivity"] integerValue]));
        if (d[@"arrowStyle"])           self.arrowStyle           = (CDArrowStyle)MAX(0, MIN(2, [d[@"arrowStyle"] integerValue]));
        if (d[@"theme"])                self.theme                = (CDThemeStyle)MAX(0, MIN(2, [d[@"theme"] integerValue]));
        if (d[@"hintSide"])             self.hintSide             = (CDHintSide)MAX(0, MIN(3, [d[@"hintSide"] integerValue]));
        if (d[@"panelPosition"])        self.panelPosition        = MAX(0, MIN(1, [d[@"panelPosition"] integerValue]));
        if (d[@"diagnosticsEnabled"])   self.diagnosticsEnabled   = [d[@"diagnosticsEnabled"] boolValue];
        if (d[@"whiteAtBottom"])        self.whiteAtBottom        = [d[@"whiteAtBottom"] boolValue];
        if (d[@"floatingButtonX"])      self.floatingButtonX      = [d[@"floatingButtonX"] doubleValue];
        if (d[@"floatingButtonY"])      self.floatingButtonY      = [d[@"floatingButtonY"] doubleValue];
    }
}

- (void)save {
    NSDictionary *d = nil;
    @synchronized (self) {
        NSTimeInterval nowEpoch = [[NSDate date] timeIntervalSince1970];
        d = @{
            @"_modifiedAt": @(nowEpoch),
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
            @"showThreatArrow": @(self.showThreatArrow),
            @"showHangingPieces": @(self.showHangingPieces),
            @"showMoveQuality": @(self.showMoveQuality),
            @"smartFadeOnTouch": @(self.smartFadeOnTouch),
            @"ponderOnOpponentTurn": @(self.ponderOnOpponentTurn),
            @"arrowOpacity": @(self.arrowOpacity),
            @"blunderSensitivity": @(self.blunderSensitivity),
            @"arrowStyle": @(self.arrowStyle),
            @"theme": @(self.theme),
            @"hintSide": @(self.hintSide),
            @"panelPosition": @(self.panelPosition),
            @"whiteAtBottom": @(self.whiteAtBottom),
            @"diagnosticsEnabled": @(self.diagnosticsEnabled),
            @"floatingButtonX": @(self.floatingButtonX),
            @"floatingButtonY": @(self.floatingButtonY),
        };
        self.lastLocalSaveTime = CFAbsoluteTimeGetCurrent();
    }

    // Always persist to the app's own sandbox container first so in-app toggles never revert.
    [[NSUserDefaults standardUserDefaults] setObject:d forKey:kCDLocalDefaultsKey];

    NSData *plistData = [NSPropertyListSerialization dataWithPropertyList:d
                                                                   format:NSPropertyListBinaryFormat_v1_0
                                                                  options:0
                                                                    error:nil];
    if (!plistData) return;

    BOOL wroteShared = NO;
    NSArray<NSString *> *targets = @[
        [CDPaths prefsPlistPath],
        [CDPaths userDataPrefsPath],
        [CDPaths sharedPrefsMirrorPath],
    ];
    for (NSString *path in targets) {
        NSString *dir = [path stringByDeletingLastPathComponent];
        [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
        if ([plistData writeToFile:path atomically:YES]) {
            chmod(path.fileSystemRepresentation, 0666);
            wroteShared = YES;
        }
    }
    if (wroteShared) {
        notify_post(kCDPrefsChangedNotification.UTF8String);
    }
}

- (chessdad::EngineConfig)toEngineConfigApplyingThermalCap:(BOOL)applyThermalCap {
    chessdad::EngineConfig cfg;
    @synchronized (self) {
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
        // Respect user-selected engine parameters across all presets.
        cfg.threads = (int)MAX(1, MIN(3, self.threads));
        cfg.hashMB  = (int)MAX(16, MIN(128, self.hashMB));
        cfg.multiPV = (int)MAX(1, MIN(3, self.multiPV));
        if (self.preset == CDEnginePresetTrainingElo) {
            cfg.limitStrength = true;
            cfg.elo = (int)MAX(1320, MIN(3190, self.trainingElo));
        } else {
            cfg.limitStrength = false;
            cfg.skillLevel = (int)MAX(0, MIN(20, self.skillLevel));
        }
    }
    if (applyThermalCap) {
        NSProcessInfoThermalState thermal = NSProcessInfo.processInfo.thermalState;
        if (thermal == NSProcessInfoThermalStateSerious) {
            cfg.threads = MIN(cfg.threads, 1);
            cfg.hashMB = MIN(cfg.hashMB, 32);
            cfg.moveTimeMs = MIN(cfg.moveTimeMs, 1200);
        } else if (thermal == NSProcessInfoThermalStateCritical) {
            cfg.threads = 1;
            cfg.hashMB = MIN(cfg.hashMB, 16);
            cfg.moveTimeMs = MIN(cfg.moveTimeMs, 600);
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

#import "CDScopeGuard.h"

@implementation CDScopeGuard

+ (NSSet<NSString *> *)hardBlockedBundleIDs {
    static NSSet<NSString *> *blocked = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        blocked = [NSSet setWithArray:@[
            // Chess.com family
            @"com.chess.iphone",
            @"com.chess.ipad",
            @"com.chess.chess",
            @"com.chess.chesskid",
            @"com.chessable.chessable",
            // Lichess family
            @"org.lichess.mobileapp",
            @"org.lichess.mobileV2",
            @"org.lichess.mobileapp.nightly",
            // Play Magnus / chess24
            @"com.chess24.chess24",
            @"com.playmagnus.playmagnus",
            @"com.playmagnus.magnustrainer",
            // Online multiplayer chess apps
            @"com.chessfriends.chessonline",
            @"com.woodchop.chess",
            @"com.hapticapps.chess",
            @"com.hapticapps.ctl",
            @"com.miniclip.chess",
            @"com.kingsofgames.chessuniverse",
            @"com.kingsofgames.chessuniverseplus",
            @"com.Alienforcegames.ChessFusionFree",
            @"com.netadapt.app.redhotpawn",
            @"com.gravity.tfa",
            // Apple system processes
            @"com.apple.springboard",
            @"com.apple.Preferences"
        ]];
    });
    return blocked;
}

+ (BOOL)isBundleIDBlocked:(NSString *)bundleID {
    if (!bundleID.length) return YES;
    if ([[self hardBlockedBundleIDs] containsObject:bundleID]) return YES;

    NSString *lower = bundleID.lowercaseString;
    NSArray<NSString *> *blockedSubstrings = @[
        @"chess.com", @"lichess", @"chess24", @"playmagnus",
        @"chesskingdom", @"socialchess", @"chessonline",
        @"chessfriends", @"chessuniverse", @"redhotpawn",
        @"com.apple."
    ];
    for (NSString *sub in blockedSubstrings) {
        if ([lower containsString:sub]) return YES;
    }
    return NO;
}

+ (BOOL)isCurrentProcessBlocked {
    NSString *bid = NSBundle.mainBundle.bundleIdentifier;
    return [self isBundleIDBlocked:bid ?: @""];
}

+ (BOOL)scanViewForOnlineKeywords:(UIView *)view depth:(int)depth {
    if (!view || view.hidden || view.alpha < 0.05 || depth > 8) return NO;
    NSString *text = nil;
    if ([view isKindOfClass:[UILabel class]]) {
        text = ((UILabel *)view).text;
    } else if ([view isKindOfClass:[UIButton class]]) {
        text = [((UIButton *)view) titleForState:UIControlStateNormal];
    }
    if (text.length > 0 && text.length < 64) {
        NSString *lower = text.lowercaseString;
        NSArray<NSString *> *pvpTokens = @[
            @"online match", @"ranked match", @"find opponent", @"searching for opponent",
            @"live pvp", @"multiplayer", @"player vs player", @"online pvp",
            @"مباراة أونلاين", @"لعب أونلاين", @"بحث عن خصم", @"مباراة مصنفة"
        ];
        for (NSString *tok in pvpTokens) {
            if ([lower containsString:tok]) return YES;
        }
    }
    for (UIView *sub in view.subviews) {
        if ([self scanViewForOnlineKeywords:sub depth:depth + 1]) return YES;
    }
    return NO;
}

+ (BOOL)isOnlinePvPModeVisibleInWindow:(UIWindow *)window {
    if (!window) return NO;
    return [self scanViewForOnlineKeywords:window depth:0];
}

@end

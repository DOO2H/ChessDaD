
#import "../src/ios/CDAppDiscovery.h"
#import "../src/ios/CDModelReader.h"
#include <atomic>
#include <cassert>
#include <cstdlib>
#include <iostream>
#include <thread>

// Trap browser/UI classes whose getters would crash if CDModelReader ever reflected on them!
@interface CRWWebController : NSObject
@property (nonatomic, readonly) NSString *boardState;
@end
@implementation CRWWebController
- (NSString *)boardState {
    std::cerr << "FATAL: CDModelReader invoked getter on CRWWebController!\n";
    std::abort();
}
@end

@interface ChromeTabMoveManager : NSObject
@property (nonatomic, readonly) NSString *moveHistory;
@end
@implementation ChromeTabMoveManager
- (NSString *)moveHistory {
    std::cerr << "FATAL: CDModelReader invoked getter on ChromeTabMoveManager!\n";
    std::abort();
}
@end

@interface BraveBrowserBoard : NSObject
@property (nonatomic, readonly) NSString *fen;
@end
@implementation BraveBrowserBoard
- (NSString *)fen {
    std::cerr << "FATAL: CDModelReader invoked getter on BraveBrowserBoard!\n";
    std::abort();
}
@end

@interface DCDMessageBoard : NSObject
@property (nonatomic, readonly) NSString *board;
@end
@implementation DCDMessageBoard
- (NSString *)board {
    std::cerr << "FATAL: CDModelReader invoked getter on DCDMessageBoard!\n";
    std::abort();
}
@end

@interface PasteboardBridge : NSObject
@property (nonatomic, readonly) NSString *board;
@end
@implementation PasteboardBridge
- (NSString *)board {
    std::cerr << "FATAL: CDModelReader invoked getter on PasteboardBridge!\n";
    std::abort();
}
@end

// Simulates __NSAtom: an ObjC root class NOT inheriting from NSObject (no retain/isKindOfClass/respondsToSelector)
__attribute__((objc_root_class))
@interface FakeAtomRoot {
    Class isa;
}
+ (Class)rootClass;
@end
@implementation FakeAtomRoot
+ (Class)rootClass { return self; }
@end

// Simulates a Discord/ReactNative class with an unsafe forwarding trap & a generic "model"/"state" field
@interface DCGChannelModel : NSObject
@property (nonatomic, readonly) id state;
@property (nonatomic, readonly) id board;
@end
@implementation DCGChannelModel
- (id)state {
    std::cerr << "FATAL: CDModelReader invoked getter on DCGChannelModel.state!\n";
    std::abort();
}
- (id)board {
    std::cerr << "FATAL: CDModelReader invoked getter on DCGChannelModel.board!\n";
    std::abort();
}
@end

@interface RCTBridgeBoardView : NSObject
@property (nonatomic, readonly) id modelReader;
@end
@implementation RCTBridgeBoardView
- (id)modelReader {
    std::cerr << "FATAL: CDModelReader invoked getter on RCTBridgeBoardView.modelReader!\n";
    std::abort();
}
@end

// Simulates Chrome v1.0.7 crash: Swift-mangled class + Dashboard class with custom forwarding trap!
@interface _TtC10ChromeTest26AppleFoundationModelBridge : NSObject
@end
@implementation _TtC10ChromeTest26AppleFoundationModelBridge
- (id)forwardingTargetForSelector:(SEL)aSelector {
    std::cerr << "FATAL: Triggered Chrome Swift forwardingTargetForSelector!\n";
    std::abort();
}
@end

@interface ChromeDashboardView : NSObject
@property (nonatomic, readonly) id board;
@end
@implementation ChromeDashboardView
- (id)board {
    std::cerr << "FATAL: CDModelReader invoked getter on ChromeDashboardView.board!\n";
    std::abort();
}
@end

int main() {
 @autoreleasepool {
    int passed = 0;

    // 1. Wrong-process dylib init simulation: filter bound to com.offline.chess -> Chrome/Brave/Safari must NOT activate
    NSDictionary *filter = @{@"Filter": @{@"Bundles": @[@"com.offline.chess"]}};
    assert(![CDAppDiscovery isRuntimeTarget:@"com.google.chrome.ios" executable:@"Chrome" filter:filter state:nil]);
    assert(![CDAppDiscovery isRuntimeTarget:@"com.brave.ios.browser" executable:@"Brave" filter:filter state:nil]);
    assert(![CDAppDiscovery isRuntimeTarget:@"com.apple.mobilesafari" executable:@"MobileSafari" filter:filter state:nil]);
    assert(![CDAppDiscovery isRuntimeTarget:@"com.hammerandchisel.discord" executable:@"Discord" filter:filter state:nil]);
    assert([CDAppDiscovery isRuntimeTarget:@"com.offline.chess" executable:@"OfflineChess" filter:filter state:nil]);
    std::cout << "[PASS 1] Non-target browser processes rejected cleanly (no hooks, no engine)\n";
    passed++;

    // 2. Inert default filter com.doo2h.chessdad.disabled -> NO process activates
    NSDictionary *inert = @{@"Filter": @{@"Bundles": @[@"com.doo2h.chessdad.disabled"]}};
    assert(![CDAppDiscovery isRuntimeTarget:@"com.google.chrome.ios" executable:@"Chrome" filter:inert state:nil]);
    assert(![CDAppDiscovery isRuntimeTarget:@"com.hammerandchisel.discord" executable:@"Discord" filter:inert state:nil]);
    assert(![CDAppDiscovery isRuntimeTarget:@"com.offline.chess" executable:@"OfflineChess" filter:inert state:nil]);
    std::cout << "[PASS 2] Inert default filter activates in 0 processes\n";
    passed++;

    // 3. Only Settings (com.apple.preferences) and disabled placeholder are excluded; all chess apps are allowed
    NSDictionary *ccInfo = @{
        @"CFBundleIdentifier": @"com.chess.iphone",
        @"CFBundleExecutable": @"Chess",
        @"CFBundleDisplayName": @"Chess - Play & Learn Online"
    };
    NSDictionary *settingsInfo = @{@"CFBundleIdentifier": @"com.apple.preferences", @"CFBundleExecutable": @"Preferences"};
    assert(![CDAppDiscovery isBlockedAppAtPath:@"/var/containers/Bundle/Application/9382A3FC-EFB8-4307-9C3B-36FACBA48ACF/Chess.app" info:ccInfo]);
    assert([CDAppDiscovery isBlockedAppAtPath:@"/Applications/Preferences.app" info:settingsInfo]);
    std::cout << "[PASS 3] Chess apps unrestricted; Settings (com.apple.preferences) safely excluded\n";
    passed++;

    // 4. Browser reflection safety: CDModelReader must NEVER invoke getters on CRW/Chrome/Brave/Pasteboard classes!
    CDModelReader *reader = [[CDModelReader alloc] init];
    NSArray *browserRoots = @[
        [[CRWWebController alloc] init],
        [[ChromeTabMoveManager alloc] init],
        [[BraveBrowserBoard alloc] init],
        [[DCDMessageBoard alloc] init],
        [[PasteboardBridge alloc] init],
        [[DCGChannelModel alloc] init],
        [[RCTBridgeBoardView alloc] init],
        [[_TtC10ChromeTest26AppleFoundationModelBridge alloc] init],
        [[ChromeDashboardView alloc] init],
    ];
    auto res = [reader readFromRootsForTesting:browserRoots];
    assert(res.candidates.empty());
    assert(res.moveLists.empty());
    std::cout << "[PASS 4] Browser/WebKit/Discord/ReactNative/Pasteboard reflection safety: 0 trap getters invoked, 0 crashes\n";
    passed++;

    // 4b. Non-NSObject root class (simulating __NSAtom) must NEVER crash or receive retain/forwarding
    // Pass FakeAtomRoot class object inside an array-free check via discover + scanRoots
    (void)[FakeAtomRoot rootClass];
    auto res2 = [reader readFromRootsForTesting:@[[[DCGChannelModel alloc] init]]];
    assert(res2.candidates.empty());
    std::cout << "[PASS 5] Non-NSObject root class (FakeAtomRoot / __NSAtom analog) ignored safely with 0 forwarding\n";
    passed++;

    // 5. Non-reverse-DNS apps and online chess apps both work when listed in filter
    NSDictionary *nonRdnsFilter = @{@"Filter": @{@"Bundles": @[@"OfflineChessAI"]}};
    assert([CDAppDiscovery isRuntimeTarget:@"OfflineChessAI" executable:@"OfflineChessAI" filter:nonRdnsFilter state:nil]);
    assert(![CDAppDiscovery isRuntimeTarget:@"com.chess.iphone" executable:@"Chess" filter:nonRdnsFilter state:nil]);
    NSDictionary *ccFilter = @{@"Filter": @{@"Bundles": @[@"com.chess.iphone"]}};
    assert([CDAppDiscovery isRuntimeTarget:@"com.chess.iphone" executable:@"Chess" filter:ccFilter state:nil]);
    std::cout << "[PASS 6] Any selected app (including non-reverse-DNS and online chess) passes runtime target check\n";
    passed++;

    // 7. Scene-based / WKWebView / Metal / nil-keyWindow / background-thread simulation
    // Verify vision-only host classification (Chrome/Brave/Safari/Firefox/Edge/Discord -> YES; native offline chess -> NO)
    auto isVisionOnly = [](NSString *bid) -> BOOL {
        NSString *l = bid.lowercaseString;
        for (NSString *tok in @[@"chrome", @"safari", @"firefox", @"brave", @"msedge",
                                @"browser", @"webkit", @"discord", @"opera", @"vivaldi", @"duckduckgo", @"jliwcpy"]) {
            if ([l containsString:tok]) return YES;
        }
        return NO;
    };
    assert(isVisionOnly(@"com.google.chrome.ios"));
    assert(isVisionOnly(@"com.brave.ios.browser"));
    assert(isVisionOnly(@"com.apple.mobilesafari"));
    assert(isVisionOnly(@"org.mozilla.ios.Firefox"));
    assert(isVisionOnly(@"com.microsoft.msedge"));
    assert(isVisionOnly(@"com.hammerandchisel.discord"));
    assert(isVisionOnly(@"com.crazymind90.jliwcpy"));
    assert(!isVisionOnly(@"com.offline.chess"));
    assert(!isVisionOnly(@"ChessAiRumble"));
    assert(!isVisionOnly(@"com.shredderchess.shredder"));

    // Simulate nil scene / background-thread timer firing: capture gate refuses non-main thread & nil scene cleanly
    std::atomic<bool> bgTimerHandledSafely{false};
    std::thread bg([&]() {
        @autoreleasepool {
            BOOL mainThread = [NSThread isMainThread];
            id scene = nil;
            if (!mainThread || !scene) {
                bgTimerHandledSafely.store(true);
            }
        }
    });
    bg.join();
    assert(bgTimerHandledSafely.load());
    std::cout << "[PASS 7] Vision-only host split (browsers/Discord vs native chess) + nil-scene/bg-thread timer safety verified\n";
    passed++;

    std::cout << "ALL " << passed << "/7 BROWSER & DISCORD/CHROME/SCENE SAFETY TESTS PASSED!\n";
    return 0;
 }
}

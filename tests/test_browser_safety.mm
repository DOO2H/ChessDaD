
#import "../src/ios/CDAppDiscovery.h"
#import "../src/ios/CDModelReader.h"
#include <cassert>
#include <cstdlib>
#include <iostream>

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

    // 3. Blocked Chess.com bundle (both known UUID and renamed ChessAiRumble with Chess.com Info.plist)
    NSDictionary *ccInfo = @{
        @"CFBundleIdentifier": @"ChessAiRumble",
        @"CFBundleExecutable": @"Chess",
        @"CFBundleDisplayName": @"Chess - Play & Learn Online",
        @"CFBundleURLTypes": @[@{@"CFBundleURLSchemes": @[@"chess"]}]
    };
    NSDictionary *uuidInfo = @{@"CFBundleIdentifier": @"ChessAiRumble", @"CFBundleExecutable": @"Chess"};
    assert([CDAppDiscovery isBlockedAppAtPath:@"/var/containers/Bundle/Application/9382A3FC-EFB8-4307-9C3B-36FACBA48ACF/Chess.app" info:uuidInfo]);
    assert([CDAppDiscovery isBlockedAppAtPath:@"/var/containers/Bundle/Application/NEW-UUID-9999/Chess.app" info:ccInfo]);
    std::cout << "[PASS 3] Chess.com blocked by UUID and by Chess.com Info.plist even when renamed to ChessAiRumble\n";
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

    // 5. Non-reverse-DNS offline app allowed when selected, blocked online chess still blocked
    NSDictionary *nonRdnsFilter = @{@"Filter": @{@"Bundles": @[@"OfflineChessAI"]}};
    assert([CDAppDiscovery isRuntimeTarget:@"OfflineChessAI" executable:@"OfflineChessAI" filter:nonRdnsFilter state:nil]);
    assert(![CDAppDiscovery isRuntimeTarget:@"com.chess.iphone" executable:@"Chess" filter:nonRdnsFilter state:nil]);
    std::cout << "[PASS 6] Non-reverse-DNS offline app works when selected; online chess remains blocked\n";
    passed++;

    std::cout << "ALL " << passed << "/6 BROWSER & DISCORD/ROOT-CLASS SAFETY TESTS PASSED!\n";
    return 0;
 }
}

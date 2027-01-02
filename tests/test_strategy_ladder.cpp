#include "../src/core/CDStrategyLadder.hpp"
#include "../src/core/CDWebPick.hpp"
#include <cassert>
#include <iostream>
using namespace chessdad;
static int passed = 0;
static void ok(bool c, const char* n) { if (!c) { std::cerr << "FAIL " << n << "\n"; std::exit(1);} std::cout << "PASS " << n << "\n"; passed++; }

int main() {
    ok(defaultStrategy(true) == Strategy::WindowSnapshot, "vision-only host starts at window-snapshot");
    ok(defaultStrategy(false) == Strategy::NativeReflection, "native host starts at native-reflection");

    Strategy s = nextStrategy(Strategy::WindowSnapshot, "capture.snapshot", true);
    ok(s == Strategy::WebViewSnapshot, "window-snapshot crash at capture.snapshot demotes to wkwebview-snapshot");
    s = nextStrategy(s, "capture.snapshot.web", true);
    ok(s == Strategy::ManualTap, "wkwebview crash demotes to screen-only-manual");
    s = nextStrategy(s, "capture.vision.detect", true);
    ok(s == Strategy::ManualTap, "ladder floors at screen-only-manual and never permanently disables");

    s = nextStrategy(Strategy::NativeReflection, "capture.reflect", false);
    ok(s == Strategy::WindowSnapshot, "native reflection crash demotes to window-snapshot");

    s = nextStrategy(Strategy::WindowSnapshot, "capture.discovery.report", true);
    ok(s == Strategy::WindowSnapshot, "shared stage does not demote");
    s = nextStrategy(Strategy::WebViewSnapshot, "capture.vision.detect", true);
    ok(s == Strategy::WebViewSnapshot, "vision crash does not demote");

    ok(!strategyUsesStage(Strategy::WebViewSnapshot, "capture.snapshot"), "wkwebview strategy does not use window snapshot stage");
    ok(strategyUsesStage(Strategy::WindowSnapshot, "capture.snapshot"), "window strategy uses window snapshot stage");
    ok(!strategyUsesStage(Strategy::WindowSnapshot, "capture.reflect"), "window strategy does not reflect");
    ok(strategyFromName("disabled", Strategy::WindowSnapshot) == Strategy::ManualTap, "legacy disabled profile recovers to manual-tap");

    Strategy cur = Strategy::WindowSnapshot;
    for (int i = 0; i < 6; ++i) {
        cur = nextStrategy(cur, "capture.snapshot", true);
    }
    ok(cur == Strategy::ManualTap, "repeated crash healing settles safely at screen-only-manual");

    WebCandidate hiddenBoard;
    hiddenBoard.hasWindow = true;
    hiddenBoard.hidden = true;
    hiddenBoard.w = 390;
    hiddenBoard.h = 390;
    hiddenBoard.visibleArea = 390 * 390;
    WebCandidate tiny;
    tiny.hasWindow = true;
    tiny.w = 20;
    tiny.h = 20;
    tiny.visibleArea = 400;
    std::vector<WebCandidate> cands = {tiny, hiddenBoard};
    ok(pickVisibleWebView(cands) < 0, "hidden board is not the strict pick");
    ok(pickFallbackWebView(cands) == 1, "large attached web view is the fallback pick");

    std::cout << "ladder tests passed: " << passed << "\n";
    return 0;
}

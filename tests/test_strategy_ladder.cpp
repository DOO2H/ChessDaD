#include "../src/core/CDStrategyLadder.hpp"
#include <cassert>
#include <iostream>
using namespace chessdad;
static int passed = 0;
static void ok(bool c, const char* n) { if (!c) { std::cerr << "FAIL " << n << "\n"; std::exit(1);} std::cout << "PASS " << n << "\n"; passed++; }

int main() {
    ok(defaultStrategy(true) == Strategy::WindowSnapshot, "vision-only host starts at window-snapshot");
    ok(defaultStrategy(false) == Strategy::NativeReflection, "native host starts at native-reflection");

    // Chrome v1.0.8 crash stage was capture.snapshot (marker not yet advanced), even though snapshot succeeded.
    Strategy s = nextStrategy(Strategy::WindowSnapshot, "capture.snapshot", true);
    ok(s == Strategy::WebViewSnapshot, "window-snapshot crash at capture.snapshot demotes to wkwebview-snapshot");
    s = nextStrategy(s, "capture.snapshot.web", true);
    ok(s == Strategy::ManualTap, "wkwebview crash demotes to screen-only-manual");
    s = nextStrategy(s, "capture.vision.detect", true);
    ok(s == Strategy::Disabled, "manual crash at shared stage disables only after ladder exhausted");

    s = nextStrategy(Strategy::NativeReflection, "capture.reflect", false);
    ok(s == Strategy::WindowSnapshot, "native reflection crash demotes to window-snapshot");

    // Shared post-snapshot stage: every later strategy still runs it, so demotion walks one step.
    s = nextStrategy(Strategy::WindowSnapshot, "capture.discovery.report", true);
    ok(s == Strategy::WebViewSnapshot, "shared stage demotes one step");

    ok(!strategyUsesStage(Strategy::WebViewSnapshot, "capture.snapshot"), "wkwebview strategy does not use window snapshot stage");
    ok(strategyUsesStage(Strategy::WindowSnapshot, "capture.snapshot"), "window strategy uses window snapshot stage");
    ok(!strategyUsesStage(Strategy::WindowSnapshot, "capture.reflect"), "window strategy does not reflect");

    // Simulate repeated crash loop: each launch demotes; must terminate at Disabled, never loop.
    Strategy cur = Strategy::WindowSnapshot;
    int steps = 0;
    while (cur != Strategy::Disabled && steps < 10) {
        cur = nextStrategy(cur, "capture.snapshot", true);
        steps++;
    }
    ok(cur == Strategy::Disabled && steps <= 3, "crash loop terminates at disabled within ladder length");
    std::cout << "ladder tests passed: " << passed << "\n";
    return 0;
}

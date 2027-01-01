#pragma once
// Adaptive per-app strategy ladder (pure logic, no ObjC). Unit tested on Linux, used by CDAppProfile on device.
#include <string>
#include <vector>

namespace chessdad {

enum class Strategy {
    NativeReflection = 0,   // native chess apps: view-hierarchy hint + window snapshot + guarded model reflection
    WindowSnapshot   = 1,   // vision only: window snapshot (drawViewHierarchyInRect), no reflection, no view walking
    WebViewSnapshot  = 2,   // vision only: WKWebView takeSnapshotWithConfiguration (no host window drawing)
    ManualTap        = 3,   // capture only when the floating button is tapped (no timer)
    Disabled         = 4    // retained for enum compatibility; ladder never auto-disables
};

inline const char* strategyName(Strategy s) {
    switch (s) {
        case Strategy::NativeReflection: return "native-reflection";
        case Strategy::WindowSnapshot:   return "window-snapshot";
        case Strategy::WebViewSnapshot:  return "wkwebview-snapshot";
        case Strategy::ManualTap:        return "screen-only-manual";
        case Strategy::Disabled:         return "disabled";
    }
    return "unknown";
}

inline Strategy strategyFromName(const std::string& n, Strategy fallback) {
    if (n == "native-reflection") return Strategy::NativeReflection;
    if (n == "window-snapshot") return Strategy::WindowSnapshot;
    if (n == "wkwebview-snapshot") return Strategy::WebViewSnapshot;
    if (n == "screen-only-manual") return Strategy::ManualTap;
    if (n == "disabled") return Strategy::ManualTap; // Never stay locked in disabled
    return fallback;
}

inline Strategy defaultStrategy(bool visionOnlyHost) {
    return visionOnlyHost ? Strategy::WindowSnapshot : Strategy::NativeReflection;
}

// Does this strategy execute the given crash stage?
inline bool strategyUsesStage(Strategy s, const std::string& stage) {
    auto starts = [&](const char* p) { return stage.rfind(p, 0) == 0; };
    if (s == Strategy::Disabled) return false;
    if (starts("capture.reflect") || starts("capture.view.collect") || starts("capture.view.frame"))
        return s == Strategy::NativeReflection;
    if (starts("capture.snapshot.web"))
        return s == Strategy::WebViewSnapshot;
    if (starts("capture.snapshot"))
        return s == Strategy::NativeReflection || s == Strategy::WindowSnapshot || s == Strategy::ManualTap;
    // discovery diagnostics, vision, overlay, engine: shared by every active strategy
    return true;
}

inline bool stageIsCaptureSpecific(const std::string& stage) {
    return stage.rfind("capture.snapshot", 0) == 0 || stage.rfind("capture.reflect", 0) == 0 || stage.rfind("capture.view.", 0) == 0;
}

inline std::vector<Strategy> ladderOrder(bool visionOnlyHost) {
    if (visionOnlyHost)
        return {Strategy::WindowSnapshot, Strategy::WebViewSnapshot, Strategy::ManualTap};
    return {Strategy::NativeReflection, Strategy::WindowSnapshot, Strategy::WebViewSnapshot, Strategy::ManualTap};
}

// Next strategy after current that does not use crashedStage (empty stage = any failure).
// A crash in vision, overlay, or the engine is shared by every strategy. Demoting on it
// only reaches screen-only-manual, which stops the timer and freezes the arrows.
// Clamps at Strategy::ManualTap instead of permanently disabling.
inline Strategy nextStrategy(Strategy current, const std::string& crashedStage, bool visionOnlyHost) {
    if (!crashedStage.empty() && !stageIsCaptureSpecific(crashedStage)) return current;
    auto order = ladderOrder(visionOnlyHost);
    bool seen = false;
    for (Strategy s : order) {
        if (!seen) {
            if (s == current) seen = true;
            continue;
        }
        if (crashedStage.empty() || !stageIsCaptureSpecific(crashedStage) || !strategyUsesStage(s, crashedStage)) return s;
    }
    if (!seen) {
        for (Strategy s : order) {
            if (s != current && (crashedStage.empty() || !stageIsCaptureSpecific(crashedStage) || !strategyUsesStage(s, crashedStage))) return s;
        }
    }
    return Strategy::ManualTap;
}

} // namespace chessdad

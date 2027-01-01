#pragma once
// Pure selection/coordinate logic for WebKit snapshot capture (no UIKit dependency, unit-testable).
#include <vector>
#include <cmath>
#include <algorithm>

namespace chessdad {

struct WebCandidate {
    bool hasWindow = false;
    bool hidden = false;
    double alpha = 1.0;
    double x = 0, y = 0, w = 0, h = 0;   // frame in screen/window points
    double visibleArea = 0;              // area of frame intersected with the screen
};

// Returns index of the best visible candidate, or -1 if none qualifies.
// Visible = attached to a window, not hidden, alpha > 0.05, and at least 40x40 pt on screen.
inline int pickVisibleWebView(const std::vector<WebCandidate>& c) {
    int best = -1;
    double bestArea = 0;
    for (size_t i = 0; i < c.size(); ++i) {
        const WebCandidate& k = c[i];
        if (!k.hasWindow || k.hidden || k.alpha <= 0.05) continue;
        if (k.w < 40 || k.h < 40) continue;
        if (k.visibleArea < 40.0 * 40.0) continue;
        if (k.visibleArea > bestArea) { bestArea = k.visibleArea; best = (int)i; }
    }
    return best;
}

// Last resort: a large web view that is attached to a window but was rejected because a
// container reported hidden/alpha 0 (common for in-app boards). Ignores tiny offscreen views.
inline int pickFallbackWebView(const std::vector<WebCandidate>& c) {
    int best = -1;
    double bestArea = 0;
    for (size_t i = 0; i < c.size(); ++i) {
        const WebCandidate& k = c[i];
        if (!k.hasWindow) continue;
        if (k.w < 120 || k.h < 120) continue;
        double area = k.visibleArea > 0 ? k.visibleArea : (k.w * k.h);
        if (area < 120.0 * 120.0) continue;
        if (area > bestArea) { bestArea = area; best = (int)i; }
    }
    return best;
}

struct ScreenPlacement {
    int screenW = 0, screenH = 0;  // canvas size in points (1 px per point)
    int dstX = 0, dstY = 0, dstW = 0, dstH = 0; // where the web content goes, in canvas pixels
    bool valid = false;
};

// Places a web-view snapshot (which covers the web view's bounds) into a screen-sized canvas so
// board coordinates found by vision are already in screen points (overlay coordinates).
inline ScreenPlacement placeWebSnapshot(double screenW, double screenH,
                                        double frameX, double frameY, double frameW, double frameH) {
    ScreenPlacement p;
    if (screenW < 64 || screenH < 64 || screenW > 2048 || screenH > 2048) return p;
    if (frameW < 40 || frameH < 40) return p;
    p.screenW = (int)std::lround(screenW);
    p.screenH = (int)std::lround(screenH);
    p.dstX = (int)std::lround(frameX);
    p.dstY = (int)std::lround(frameY);
    p.dstW = (int)std::lround(frameW);
    p.dstH = (int)std::lround(frameH);
    // Must overlap the screen.
    if (p.dstX >= p.screenW || p.dstY >= p.screenH || p.dstX + p.dstW <= 0 || p.dstY + p.dstH <= 0) return p;
    p.valid = true;
    return p;
}

} // namespace chessdad

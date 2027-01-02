#!/usr/bin/env python3
"""Lint: capture/vision/web paths must not call discoveryReport outside the native strategy,
and must not use renderInContext. Host WKWebView property reads must go through CDSafeSend."""
from pathlib import Path
root = Path(__file__).resolve().parents[1]
ctrl = (root/'src/ios/CDController.mm').read_text()
web = (root/'src/ios/CDWebCapture.mm').read_text()
cap = (root/'src/ios/CDBoardCapture.mm').read_text()
fail = 0
def check(cond, name):
    global fail
    print(('PASS ' if cond else 'FAIL ') + name)
    if not cond:
        fail += 1
check('cfg.diagnosticsEnabled && useReflection' in ctrl, 'discoveryReport only under native reflection strategy')
check('renderInContext' not in ctrl and 'renderInContext' not in web, 'no renderInContext in controller/web capture')
check(not any("renderInContext" in l and not l.strip().startswith("//") for l in cap.splitlines()), "no layer render fallback")
for bad in ['v.window', 'v.hidden', 'v.alpha', 'v.superview', '[v convertRect']:
    check(bad not in web, f'CDWebCapture does not directly read host {bad}')
check('CDSafeSendObject' in web and 'CDSafeSendBool' in web, 'CDWebCapture uses CDSafeSend gate')
check('capture.post.snapshot.begin' in ctrl, 'post-snapshot breadcrumb exists')
check('consumeCrashMarkerForBundleID' in ctrl and 'healCrashForBundleID' in ctrl, 'crash marker feeds auto-heal')
check('detachBecauseBindingChanged' in ctrl, 'binding change detaches')
check('std::make_shared<AnalysisResult>(prog)' in ctrl and 'updateAnalysis:prog ' not in ctrl, 'progressive AnalysisResult copied to owned shared_ptr before async dispatch')
raise SystemExit(fail)

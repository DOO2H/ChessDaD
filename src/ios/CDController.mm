#import "CDController.h"
#import "CDPaths.h"
#import "CDLogger.h"
#import "CDScopeGuard.h"
#import "CDConfig.h"
#import "CDBoardCapture.h"
#import "CDOverlayWindow.h"
#import "CDModelReader.h"
#import "CDAppProfile.h"
#import "CDWebCapture.h"
#import "CDSafeSend.h"
#import "CDWorkThread.h"
#import <Vision/Vision.h>

#include "../core/CDChessEngineCore.hpp"
#include "../core/CDBoardRecognizer.hpp"
#include "../core/CDPositionTracker.hpp"
#include "../core/CDExplainer.hpp"
#include "../core/CDStockfishWrapper.hpp"

#include <notify.h>
#include <atomic>
#include <memory>
#include <algorithm>
#include <cstring>
#include <sstream>
#include <mutex>
#include <sys/stat.h>
#include <cmath>
#include <exception>
#ifdef __APPLE__
#include <os/proc.h>
#endif

using namespace chessdad;

@interface CDController () <CDOverlayActionDelegate> {
    std::unique_ptr<StockfishWrapper> _engine;
    PositionTracker                   _tracker;
    ChessBoard                        _currentBoard;
    ChessBoard                        _lastAnalysisBoard;
    std::optional<ChessBoard>         _boardBeforeOpp;
    std::optional<Move>               _lastOppMove;
    AnalysisResult                    _lastAnalysis;
    std::mutex                        _stateLock; // Guards _currentBoard, _lastAnalysisBoard, _boardBeforeOpp, _lastOppMove, _lastBoardRect, _lastAnalysis
    RGBImage                          _lastSnapshot;
    BoardRect                         _lastBoardRect;
    std::atomic<uint64_t>             _analysisSeq;
    int                               _selectedFromSq;
    int                               _lastHoveredToSq;
    std::atomic<bool>                 _hasValidBoard;
    std::atomic<bool>                 _engineReady;
    std::atomic<bool>                 _engineInitAttempted;
    std::atomic<bool>                 _engineInitInFlight;
    std::atomic<bool>                 _engineErrorShown;
    std::atomic<bool>                 _visionBusy;
    std::atomic<bool>                 _forceCalibration;
    std::atomic<bool>                 _resync;
    std::atomic<uint64_t>             _scopeEpoch;
    std::atomic<bool>                 _suspended;
    std::atomic<bool>                 _inBackground;
    std::atomic<bool>                 _refreshDisplay;
    std::atomic<bool>                 _userActivatedCapture;
    NSTimeInterval                    _lastCaptureTime;
    NSTimeInterval                    _busySince;
    std::atomic<bool>                 _safeMode;
    std::atomic<int>                  _pendingStages;
    std::atomic<bool>                 _detached;
    std::atomic<bool>                 _insistTap;
    std::atomic<bool>                 _urgentCapture;
    std::atomic<int>                  _strategy;
    std::atomic<bool>                 _webCapturePending;
    std::atomic<int>                  _missedBoardFrames;
    std::atomic<int>                  _validRectMisses;
    std::atomic<int>                  _coveredFrames;
    std::atomic<bool>                 _gameOverShown;
    std::atomic<int>                  _stableReads;
    std::atomic<bool>                 _diagMarkerKnownClean;
    std::atomic<bool>                 _lastDiagEnabled;
    std::atomic<bool>                 _loggedDiscoverySkip;
    std::atomic<bool>                 _isReviewMode;
    std::atomic<bool>                 _standbyMode;
    std::atomic<bool>                 _waitingForOpponent;
    std::atomic<double>               _manualOrientUntil;
    NSTimeInterval                    _lastVisionDiagTime;
    std::string                       _lastVisionDiagReason;
    RGBImage                          _lastOCRImage;
    MoveList                          _cachedOCR;
    NSTimeInterval                    _lastOCRTime;
    NSString                         *_lastEngineConfigKey;
    std::string                       _lastAnalyzedFEN;
    std::string                       _lastAnalyzedEngineKey;
    std::vector<std::string>          _gameMovesSAN;
    std::vector<CalibrationData>      _themeCache;
    BOOL                              _darwinRegistered;
    BOOL                              _lifecycleRegistered;
}
@property (nonatomic, strong) CDModelReader *modelReader;
@property (nonatomic, strong) CDOverlayWindow *overlay;
@property (nonatomic, strong) CDWorkThread *visionQueue;
@property (nonatomic, strong) CDWorkThread *engineQueue;
@property (nonatomic, strong) NSTimer *pollTimer;
@property (nonatomic, assign) BOOL started;
@property (nonatomic, assign) BOOL capturePending;
@property (nonatomic, assign) NSTimeInterval lastLayerTriggerTime;
@property (nonatomic, copy) NSString *engineErrorMessage;
@property (nonatomic, copy) NSString *strategyBundleID;
- (chessdad::Strategy)currentStrategy;
- (void)detachBecauseBindingChanged:(NSString *)reason;
- (void)noteCaptureFailure:(NSString *)kind;
- (void)restoreVisibleHints;
- (void)keepHintsAfterBadCapture:(NSString *)guardBid;
- (NSString *)engineConfigKeyForConfig:(CDConfig *)cfg;
- (void)finishWebSnapshot:(UIImage *)image frame:(CGRect)frame screen:(CGRect)screen reason:(NSString *)reason guardBid:(NSString *)guardBid epoch:(uint64_t)epoch;
- (void)continueAfterSnapshotPtr:(std::shared_ptr<chessdad::RGBImage>)snapPtr viewBoardFrame:(CGRect)viewBoardFrame uiTexts:(NSMutableArray *)uiTexts model:(chessdad::ModelReadResult)model visionOnly:(BOOL)visionOnly guardBid:(NSString *)guardBid;
@end

namespace {
CGImageRef CDCreateImage(const RGBImage& im, CGRect crop) {
    if(!im.valid()||im.channels<3)return nullptr;
    if(im.data.size() < (size_t)im.width*(size_t)im.height*(size_t)im.channels)return nullptr;
    int x=std::clamp((int)floor(crop.origin.x),0,im.width-1);
    int y=std::clamp((int)floor(crop.origin.y),0,im.height-1);
    int w=std::clamp((int)ceil(crop.size.width),1,im.width-x);
    int h=std::clamp((int)ceil(crop.size.height),1,im.height-y);
    std::vector<uint8_t> rgba((size_t)w*h*4);
    for(int row=0;row<h;++row)for(int col=0;col<w;++col) {
        size_t a=((size_t)(y+row)*im.width+x+col)*im.channels;
        size_t b=((size_t)row*w+col)*4;
        rgba[b]=im.data[a];rgba[b+1]=im.data[a+1];rgba[b+2]=im.data[a+2];rgba[b+3]=255;
    }
    CFDataRef data=CFDataCreate(kCFAllocatorDefault,rgba.data(),rgba.size());
    if(!data)return nullptr;
    CGDataProviderRef provider=CGDataProviderCreateWithCFData(data);
    CGColorSpaceRef cs=CGColorSpaceCreateDeviceRGB();
    CGImageRef image=CGImageCreate(w,h,8,32,w*4,cs,
        kCGBitmapByteOrderDefault|kCGImageAlphaNoneSkipLast,provider,nullptr,false,kCGRenderingIntentDefault);
    CGColorSpaceRelease(cs);
    CGDataProviderRelease(provider);
    CFRelease(data);
    return image;
}

std::string CDString(NSString *s){return s.UTF8String?std::string(s.UTF8String):std::string();}

bool CDMoveFragment(NSString *text) {
    if(!text.length||text.length>3000)return false;
    static constexpr const char kAllowed[] = "KQRBNOabcdefghx0123456789.=+-#!? \n\t";
    std::string str=CDString(text);
    for(unsigned char c:str) {
        if(c>=128)continue; // bidirectional marks; parser removes known ones
        if(!std::strchr(kAllowed,(char)c)) return false;
    }
    return true;
}

bool CDIsStrictlyValidForEngine(const ChessBoard& b) {
    int whiteKings = 0, blackKings = 0;
    int wPawns = 0, bPawns = 0, wTotal = 0, bTotal = 0;
    int wQ = 0, wR = 0, wB = 0, wN = 0;
    int bQ = 0, bR = 0, bB = 0, bN = 0;
    for (int sq = 0; sq < 64; ++sq) {
        Piece p = b.squares[sq];
        if (p == Piece::Empty) continue;
        if (pieceColor(p) == Color::White) ++wTotal; else ++bTotal;
        switch (p) {
            case Piece::WK: ++whiteKings; break;
            case Piece::BK: ++blackKings; break;
            case Piece::WP: { int r = squareRank(sq); if (r == 0 || r == 7) return false; ++wPawns; break; }
            case Piece::BP: { int r = squareRank(sq); if (r == 0 || r == 7) return false; ++bPawns; break; }
            case Piece::WQ: ++wQ; break;
            case Piece::WR: ++wR; break;
            case Piece::WB: ++wB; break;
            case Piece::WN: ++wN; break;
            case Piece::BQ: ++bQ; break;
            case Piece::BR: ++bR; break;
            case Piece::BB: ++bB; break;
            case Piece::BN: ++bN; break;
            default: return false;
        }
    }
    if (whiteKings != 1 || blackKings != 1) return false;
    if (wPawns > 8 || bPawns > 8 || wTotal > 16 || bTotal > 16) return false;
    int wExtra = std::max(0, wQ - 1) + std::max(0, wR - 2) + std::max(0, wB - 2) + std::max(0, wN - 2);
    int bExtra = std::max(0, bQ - 1) + std::max(0, bR - 2) + std::max(0, bB - 2) + std::max(0, bN - 2);
    if (wExtra > (8 - wPawns) || bExtra > (8 - bPawns)) return false;
    // Opponent king cannot already be attacked by side to move (illegal position -> Stockfish assert/abort).
    if (b.inCheck(opposite(b.sideToMove))) return false;
    // Validate castling rights match king and rook home squares.
    if ((b.castling & CR_WK) && (b.squares[makeSquare(4, 0)] != Piece::WK || b.squares[makeSquare(7, 0)] != Piece::WR)) return false;
    if ((b.castling & CR_WQ) && (b.squares[makeSquare(4, 0)] != Piece::WK || b.squares[makeSquare(0, 0)] != Piece::WR)) return false;
    if ((b.castling & CR_BK) && (b.squares[makeSquare(4, 7)] != Piece::BK || b.squares[makeSquare(7, 7)] != Piece::BR)) return false;
    if ((b.castling & CR_BQ) && (b.squares[makeSquare(4, 7)] != Piece::BK || b.squares[makeSquare(0, 7)] != Piece::BR)) return false;
    if (b.epSquare >= 0) {
        if (b.epSquare >= 64) return false;
        int epRank = squareRank(b.epSquare);
        if ((b.sideToMove == Color::White && epRank != 5) || (b.sideToMove == Color::Black && epRank != 2)) return false;
        if (b.squares[b.epSquare] != Piece::Empty) return false;
    }
    return true;
}

struct CDText {
    std::string text;
    double x,y,width,height;
};

std::vector<MoveList> CDParseTexts(std::vector<CDText> texts) {
    std::vector<MoveList> out;
    auto add=[&](const std::string& t) {
        auto m=ChessMoveList::parse(t);
        if(!m.valid)return;
        for(const auto& old:out) {
            if(old.entries.size()!=m.entries.size())continue;
            bool same=true;
            for(size_t i=0;i<m.entries.size();++i)
                if(old.entries[i].san!=m.entries[i].san||old.entries[i].number!=m.entries[i].number||
                   old.entries[i].black!=m.entries[i].black){same=false;break;}
            if(same)return;
        }
        out.push_back(m);
    };
    for(const auto& t:texts)add(t.text);
    std::sort(texts.begin(),texts.end(),[](const CDText& a,const CDText& b){return a.y<b.y;});
    std::vector<bool> used(texts.size(),false);
    for(size_t i=0;i<texts.size();++i) {
        if(used[i])continue;
        std::vector<CDText> row;
        for(size_t j=i;j<texts.size();++j) {
            if(!used[j]&&std::fabs((texts[j].y+texts[j].height/2)-(texts[i].y+texts[i].height/2))
               <std::max(8.0,std::max(texts[i].height,texts[j].height)*.65)) {
                used[j]=true;row.push_back(texts[j]);
            }
        }
        std::sort(row.begin(),row.end(),[](const CDText& a,const CDText& b){return a.x<b.x;});
        std::string all,filtered;
        for(const auto& t:row) {
            if(!all.empty())all+=' ';
            all+=t.text;
            NSString *ns=[NSString stringWithUTF8String:t.text.c_str()];
            if(CDMoveFragment(ns)) {
                if(!filtered.empty())filtered+=' ';
                filtered+=t.text;
            }
        }
        add(all);
        if(filtered!=all)add(filtered);
    }
    return out;
}

// A failed GPU/WebKit snapshot is often a flat black or white image. That is not
// "the board disappeared" and must not clear arrows.
bool CDImageIsBlank(const RGBImage& im) {
    if(!im.valid()||im.channels<3)return true;
    if(im.data.size() < (size_t)im.width*(size_t)im.height*(size_t)im.channels)return true;
    double sum=0, sum2=0;
    int n=0;
    float minL=1.f, maxL=0.f;
    int stepX=std::max(1, im.width/24);
    int stepY=std::max(1, im.height/24);
    for(int y=stepY/2; y<im.height; y+=stepY) {
        for(int x=stepX/2; x<im.width; x+=stepX) {
            size_t i=((size_t)y*im.width+x)*im.channels;
            float l=(im.data[i]+im.data[i+1]+im.data[i+2])/(3.f*255.f);
            sum+=l; sum2+=l*l; ++n;
            minL=std::min(minL,l); maxL=std::max(maxL,l);
        }
    }
    if(n<8)return true;
    double mean=sum/n;
    double var=sum2/n-mean*mean;
    if(var<0)var=0;
    return var<0.0008 && (maxL-minL)<0.06f;
}

void CDAddRoot(NSMutableArray *roots,id obj) {
    if(obj&&roots.count<500&&![roots containsObject:obj])[roots addObject:obj];
}
void CDCollectView(UIView *view,UIWindow *window,NSMutableArray *roots,NSMutableArray *texts,int depth) {
    if(!view||depth>18||roots.count>=450)return;
    if([NSStringFromClass(view.class) hasPrefix:@"CDOverlay"])return;
    if(view.hidden||view.alpha<.05)return;
    CDAddRoot(roots,view);
    CGRect frame=[view convertRect:view.bounds toView:window];
    NSString *text=nil;
    if([view isKindOfClass:[UILabel class]])text=((UILabel *)view).text;
    else if([view isKindOfClass:[UITextView class]])text=((UITextView *)view).text;
    else if([view isKindOfClass:[UITextField class]])text=((UITextField *)view).text;
    if(!text.length)text=view.accessibilityLabel;
    if(text.length&&text.length<=10000) {
        [texts addObject:@{@"text":text,@"frame":[NSValue valueWithCGRect:frame]}];
    }
    // Custom views can expose accessibility elements without subviews; skip WebKit/Chromium/Discord/ReactNative views.
    NSString *clsName = NSStringFromClass(view.class);
    BOOL isUnsafeView = [clsName hasPrefix:@"WK"] || [clsName hasPrefix:@"CRW"] ||
                        [clsName hasPrefix:@"DCD"] || [clsName hasPrefix:@"RCT"] ||
                        [clsName hasPrefix:@"RNS"] || [clsName containsString:@"Discord"] ||
                        [clsName containsString:@"WebView"] || [clsName containsString:@"Browser"];
    if (!isUnsafeView) {
        @try {
            for(id element in view.accessibilityElements) {
                if(![element respondsToSelector:@selector(accessibilityLabel)])continue;
                NSString *label=[element accessibilityLabel];
                if(!label.length||label.length>10000)continue;
                CGRect screen=[element accessibilityFrame];
                CGRect f=[window convertRect:screen fromWindow:nil];
                [texts addObject:@{@"text":label,@"frame":[NSValue valueWithCGRect:f]}];
            }
        } @catch (NSException *e) { (void)e; }
    }
    for(UIView *sub in view.subviews)CDCollectView(sub,window,roots,texts,depth+1);
    if(![view isKindOfClass:[UIView class]])return;
}
void CDCollectController(UIViewController *vc,NSMutableArray *roots,int depth) {
    if(!vc||depth>12||roots.count>=500)return;
    if([roots containsObject:vc])return;
    CDAddRoot(roots,vc);
    for(UIViewController *child in vc.childViewControllers)CDCollectController(child,roots,depth+1);
    if(vc.presentedViewController)CDCollectController(vc.presentedViewController,roots,depth+1);
}
}

struct SafetyNet {
    // Starts willing to capture. Repeated covered or no-board frames pull it down,
    // and then the window snapshot — the call that SIGSEGVs — is not made.
    float w0 = 0.f, w1 = -1.2f, w2 = -1.2f, b = 1.4f;
    int negatives = 0;
    std::mutex lock;
    float eval(float covered, float missed, float lowMem) const {
        float z = b + w0 * covered + w1 * missed + w2 * lowMem;
        if (z > 8.f) return 1.f;
        if (z < -8.f) return 0.f;
        return 1.f / (1.f + std::exp(-z));
    }
    void learn(float covered, float missed, float lowMem, float target) {
        std::lock_guard<std::mutex> guard(lock);
        float p = eval(covered, missed, lowMem);
        float grad = (p - target) * std::max(0.02f, p * (1.f - p));
        const float lr = 0.15f;
        w0 = std::clamp(w0 - lr * grad * covered, -4.f, 4.f);
        w1 = std::clamp(w1 - lr * grad * missed, -4.f, 4.f);
        w2 = std::clamp(w2 - lr * grad * lowMem, -4.f, 4.f);
        b = std::clamp(b - lr * grad, -4.f, 4.f);
        if (target < 0.5f) ++negatives;
        else if (negatives > 0) --negatives;
    }
    void reset() {
        std::lock_guard<std::mutex> guard(lock);
        w0 = 0.f; w1 = -1.2f; w2 = -1.2f; b = 1.4f;
        negatives = 0;
        skippedCount = 0;
    }
    int skippedCount = 0;
    bool shouldSkip(float covered, float missed, float lowMem) {
        std::lock_guard<std::mutex> guard(lock);
        if (negatives < 3) { skippedCount = 0; return false; }
        if (eval(covered, missed, lowMem) < 0.38f) {
            // Periodically allow a probe frame so returning to a board always recovers rapidly.
            if (++skippedCount >= 2) {
                skippedCount = 0;
                return false;
            }
            return true;
        }
        skippedCount = 0;
        return false;
    }
};
static SafetyNet gSafety;

@implementation CDController

+ (instancetype)sharedController {
    static CDController *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[CDController alloc] init];
    });
    return instance;
}

- (instancetype)init {
    if ((self = [super init])) {
        _visionQueue = [[CDWorkThread alloc] initWithName:@"com.doo2h.chessdad.vision" stackSize:8 * 1024 * 1024 qos:CDWorkQoSBalanced];
        _engineQueue = [[CDWorkThread alloc] initWithName:@"com.doo2h.chessdad.engine" stackSize:8 * 1024 * 1024 qos:CDWorkQoSPerformance];
        // Lazy wrapper: spawns no Stockfish threads and reads no NNUE until initialize() is called.
        // Creating it once here prevents unique_ptr data races between visionQueue and engineQueue.
        _engine = std::make_unique<StockfishWrapper>();
        _currentBoard = ChessBoard::startPosition();
        _lastAnalysisBoard = ChessBoard::startPosition();
        _analysisSeq.store(0);
        _selectedFromSq = -1;
        _lastHoveredToSq = -1;
        _hasValidBoard.store(false);
        _engineReady.store(false);
        _engineInitAttempted.store(false);
        _engineInitInFlight.store(false);
        _visionBusy.store(false);
        _forceCalibration.store(false);
        _resync.store(false);
        _scopeEpoch.store(0);
        _suspended.store(false);
        _inBackground.store(false);
        _refreshDisplay.store(false);
        _userActivatedCapture.store(false);
        _urgentCapture.store(false);
        _insistTap.store(false);
        _lastCaptureTime = 0;
        _busySince = 0;
        _safeMode.store(false);
        _pendingStages.store(0);
        _missedBoardFrames.store(0);
        _validRectMisses.store(0);
        _coveredFrames.store(0);
        _gameOverShown.store(false);
        _diagMarkerKnownClean.store(false);
        _lastDiagEnabled.store(false);
        _loggedDiscoverySkip.store(false);
        _isReviewMode.store(false);
        _standbyMode.store(false);
        _waitingForOpponent.store(false);
        _manualOrientUntil.store(0.0);
        _lastVisionDiagTime = 0;
        _modelReader = [[CDModelReader alloc] init];
    }
    return self;
}

- (NSString *)engineConfigKeyForConfig:(CDConfig *)cfg {
    if (!cfg) return @"";
    return [NSString stringWithFormat:@"p%ld|e%ld|s%ld|t%ld|h%ld|m%ld|mt%ld|d%ld|hs%ld|bs%ld|w%d",
            (long)cfg.preset, (long)cfg.trainingElo, (long)cfg.skillLevel,
            (long)cfg.threads, (long)cfg.hashMB, (long)cfg.multiPV,
            (long)cfg.moveTimeMs, (long)cfg.maxDepth,
            (long)cfg.hintSide, (long)cfg.blunderSensitivity, cfg.whiteAtBottom ? 1 : 0];
}

- (void)registerLifecycleObserversForBundle:(NSString *)guardBid {
    if (_lifecycleRegistered) return;
    _lifecycleRegistered = YES;
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserverForName:UIApplicationWillTerminateNotification object:nil queue:nil
                usingBlock:^(NSNotification *n) {
        (void)n;
        [CDLogger clearStageMarkerForBundleID:guardBid];
    }];
    [nc addObserverForName:UIApplicationDidEnterBackgroundNotification object:nil queue:nil
                usingBlock:^(NSNotification *n) {
        (void)n;
        self->_inBackground.store(true);
        {
            std::lock_guard<std::mutex> lock(self->_stateLock);
            self->_lastAnalyzedFEN.clear();
            self->_lastAnalyzedEngineKey.clear();
        }
        if (self->_engine && self->_engineReady.load()) self->_engine->stop();
        dispatch_async(dispatch_get_main_queue(), ^{
            [self.pollTimer invalidate];
            self.pollTimer = nil;
        });
    }];
    [nc addObserverForName:UIApplicationWillEnterForegroundNotification object:nil queue:nil
                usingBlock:^(NSNotification *n) {
        (void)n;
        self->_inBackground.store(false);
        dispatch_async(dispatch_get_main_queue(), ^{
            if ([CDConfig sharedConfig].enabled && self->_userActivatedCapture.load() &&
                !self->_standbyMode.load() && !self->_detached.load()) {
                gSafety.reset();
                self->_missedBoardFrames.store(0);
                [self startHeartbeatTimer];
                [self scheduleDebouncedCapture:0.25];
            }
        });
    }];
    [nc addObserverForName:UIApplicationDidReceiveMemoryWarningNotification object:nil queue:nil
                usingBlock:^(NSNotification *n) {
        (void)n;
        if (self->_engine && self->_engineReady.load()) self->_engine->stop();
        [self.visionQueue async:^{
            self->_lastOCRImage = RGBImage();
            self->_cachedOCR = {};
        }];
        CDLog(@"MEM", @"Received iOS memory warning — released OCR cache & stopped active search");
    }];
}

- (void)startIfAllowed {
    if (self.started) return;
    if ([CDScopeGuard isCurrentProcessBlocked] || ![CDModelReader isTargetApplication]) return;
    self.started = YES;
    NSString *guardBid = NSBundle.mainBundle.bundleIdentifier ?: @"unknown";
    BOOL visionOnlyAtStart = [CDScopeGuard isVisionOnlyHost];
    self.strategyBundleID = guardBid;
    NSString *crashedStage = [CDLogger consumeCrashMarkerForBundleID:guardBid];
    if (!crashedStage.length && [CDLogger isSafeModeForBundleID:guardBid]) {
        // Upgrade from v1.0.8: a safe-mode file means the previous build disabled this app after a crash.
        crashedStage = [CDLogger safeModeStageForBundleID:guardBid] ?: @"unknown";
    }
    if (crashedStage.length) {
        chessdad::Strategy healed = [CDAppProfile healCrashForBundleID:guardBid stage:crashedStage visionOnly:visionOnlyAtStart];
        [CDLogger resetSafeModeForBundleID:guardBid];
        CDLog(@"HEAL", @"AUTO-HEAL: %@ recovered from crash at %@ -> %s", guardBid, crashedStage, chessdad::strategyName(healed));
    }
    chessdad::Strategy chosen = [CDAppProfile strategyForBundleID:guardBid visionOnly:visionOnlyAtStart];
    if (chosen == chessdad::Strategy::Disabled) {
        chosen = chessdad::Strategy::ManualTap;
    }
    _safeMode.store(false);
    _strategy.store((int)chosen);
    CDLog(@"HEAL", @"Strategy for %@: %s", guardBid, chessdad::strategyName(chosen));
    [self registerLifecycleObserversForBundle:guardBid];

    // Load saved calibration for this bundle
    [self loadCalibration];

    CDConfig *cfg = [CDConfig sharedConfig];
    _lastDiagEnabled.store(cfg.diagnosticsEnabled);
    [CDLogger setVerboseBreadcrumbsEnabled:cfg.diagnosticsEnabled];
    _lastEngineConfigKey = [self engineConfigKeyForConfig:cfg];
    BOOL visionOnly = [CDScopeGuard isVisionOnlyHost];
    CDLog(@"CTRL", @"startIfAllowed bundle=%@ enabled=%d visionOnly=%d",
          NSBundle.mainBundle.bundleIdentifier ?: @"nil", cfg.enabled ? 1 : 0, visionOnly ? 1 : 0);
    // Attach the overlay safely, then auto-arm live board watching after a brief launch settle delay
    // so hints & Stockfish activate automatically when a game starts (never stuck in Standby).
    dispatch_async(dispatch_get_main_queue(), ^{
        [self registerDarwinNotifications];
        if (cfg.enabled) {
            [self attachOverlayWindow];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.90 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                if (self->_safeMode.load() || self->_detached.load() || self->_standbyMode.load()) return;
                if (![CDConfig sharedConfig].enabled) return;
                if (!self->_userActivatedCapture.exchange(true)) {
                    gSafety.reset();
                    self->_suspended.store(false);
                    if (self.overlay) self.overlay.standbyMode = NO;
                    CDLog(@"CTRL", @"Auto-armed live board watching on launch (visionOnly=%d)",
                          [CDScopeGuard isVisionOnlyHost] ? 1 : 0);
                    [self startHeartbeatTimer];
                    [self scheduleDebouncedCapture:0.20];
                }
            });
        }
    });
}

- (void)initializeEngineAsync {
    [self initializeEngineAsyncForcing:NO];
}

- (void)initializeEngineAsyncForcing:(BOOL)forceWarmup {
    CDConfig *cfg = [CDConfig sharedConfig];
    if (!cfg.enabled || _suspended.load() || _inBackground.load() || _standbyMode.load() ||
        (!_hasValidBoard.load() && !forceWarmup)) {
        CDLog(@"ENGINE", @"Gated Stockfish init (enabled=%d validBoard=%d force=%d suspended=%d standby=%d)",
              cfg.enabled ? 1 : 0, _hasValidBoard.load() ? 1 : 0, forceWarmup ? 1 : 0,
              _suspended.load() ? 1 : 0, _standbyMode.load() ? 1 : 0);
        return;
    }
    if (_engineReady.load() || _engineInitInFlight.exchange(true)) return;
    [CDLogger markStageInProgress:@"engine.init" bundleID:NSBundle.mainBundle.bundleIdentifier ?: @"unknown"];
    CDLogBreadcrumb(@"engine.init.begin");
    CDLog(@"ENGINE", @"Starting Stockfish 19 + NNUE init (validBoard=%d force=%d)",
          _hasValidBoard.load() ? 1 : 0, forceWarmup ? 1 : 0);
    [self.engineQueue async:^{
        if (self->_engineReady.load() && self->_engine && self->_engine->isInitialized()) {
            self->_engineInitInFlight.store(false);
            return;
        }
        NSString *nnue = [CDPaths resolvedNNUEPath];
        bool ready = self->_engine && self->_engine->initialize(nnue ? nnue.UTF8String : "");
        self->_engineReady.store(ready);
        self->_engineInitAttempted.store(true);
        self->_engineInitInFlight.store(false);
        CDLogBreadcrumb(ready ? @"engine.init.ok" : @"engine.init.fail");
        // Leave the marker: the capture cycle that started the engine clears it when the cycle ends.
        if (ready) {
            CDLog(@"ENGINE", @"Stockfish 19 + NNUE initialized OK (%@)", nnue ?: @"nil");
            self.engineErrorMessage = nil;
            [self.visionQueue async:^{
                if (self->_hasValidBoard.load() && !self->_suspended.load() && !self->_standbyMode.load()) {
                    [self triggerAnalysisForCurrentBoard];
                }
            }];
        } else {
            std::string err = self->_engine ? self->_engine->lastError() : "Engine init failed";
            NSString *msg = [NSString stringWithUTF8String:err.c_str()] ?: @"NNUE load failed";
            self.engineErrorMessage = msg;
            CDLog(@"ENGINE", @"Stockfish init failed gracefully: %@ (nnue=%@)", msg, nnue ?: @"nil");
            NSLog(@"[ChessDaD] Stockfish init failed gracefully (no crash): %@", msg);
            if ([CDConfig sharedConfig].enabled && !self->_engineErrorShown.exchange(true)) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    BOOL ar = ([CDConfig sharedConfig].language == 0);
                    NSString *toast = [msg containsString:@"memory"]
                        ? (ar ? @"ذاكرة التطبيق غير كافية لمحرك الشطرنج" : @"Insufficient app memory for Stockfish NNUE")
                        : (ar ? @"تعذر تحميل ملف NNUE — راجع تثبيت ChessDaD" : @"NNUE file unreadable — check ChessDaD install");
                    [self.overlay showStatusToast:toast];
                });
            }
        }
    }];
}

- (void)attachOverlayWindow {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self attachOverlayWindow]; });
        return;
    }
    if (self.overlay) return;
    @try {
        UIWindow *host = [CDBoardCapture findHostGameWindow];
        UIWindowScene *scene = host ? host.windowScene : nil;
        if (!scene) {
            for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
                if (s.activationState == UISceneActivationStateForegroundActive &&
                    [s isKindOfClass:[UIWindowScene class]]) {
                    scene = (UIWindowScene *)s;
                    break;
                }
            }
        }
        if (!scene) {
            CDLog(@"OVERLAY", @"No active UIWindowScene yet — deferring overlay attach");
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                if (!self.overlay && [CDConfig sharedConfig].enabled) [self attachOverlayWindow];
            });
            return;
        }
        CDConfig *cfg = [CDConfig sharedConfig];
        self.overlay = [[CDOverlayWindow alloc] initWithWindowScene:scene];
        self.overlay.actionDelegate = self;
        self.overlay.standbyMode = _standbyMode.load();
        [self.overlay applyConfig:cfg];
        CDLogBreadcrumb(@"overlay.attached");
        CDLog(@"OVERLAY", @"Overlay attached (enabled=%d scene=%p)", cfg.enabled ? 1 : 0, (__bridge void *)scene);
    } @catch (NSException *e) {
        CDLog(@"ERROR", @"attachOverlayWindow exception: %@", e);
        NSLog(@"[ChessDaD] attachOverlayWindow exception guarded: %@", e);
    }
}

- (void)registerDarwinNotifications {
    if (_darwinRegistered) return;
    _darwinRegistered = YES;
    int token1 = 0;
    notify_register_dispatch("com.doo2h.chessdad/prefsChanged", &token1, dispatch_get_main_queue(), ^(int t) {
        (void)t;
        @try {
            CDConfig *cfg = [CDConfig sharedConfig];
            if (CFAbsoluteTimeGetCurrent() - cfg.lastLocalSaveTime < 0.4) return;
            NSString *oldEngineKey = self->_lastEngineConfigKey ?: @"";
            [cfg reload];
            NSString *newEngineKey = [self engineConfigKeyForConfig:cfg];
            BOOL engineChanged = ![oldEngineKey isEqualToString:newEngineKey];
            self->_lastEngineConfigKey = newEngineKey;
            self->_diagMarkerKnownClean.store(false);
            self->_lastDiagEnabled.store(cfg.diagnosticsEnabled);
            [CDLogger setVerboseBreadcrumbsEnabled:cfg.diagnosticsEnabled];
            gSafety.reset();

            if (!self.overlay && cfg.enabled) [self attachOverlayWindow];
            [self.overlay applyConfig:cfg];
            if (cfg.enabled) {
                self->_suspended.store(false);
                self->_engineErrorShown.store(false);
                self->_engineInitAttempted.store(false);
                if (cfg.blunderSensitivity == CDBlunderSensitivityOff) {
                    [self.overlay hideBlunderWarning];
                }
                if (self->_userActivatedCapture.load() && !self->_standbyMode.load()) {
                    [self startHeartbeatTimer];
                    if (engineChanged && self->_hasValidBoard.load()) {
                        self->_refreshDisplay.store(true);
                        [self.visionQueue async:^{
                            if (self->_hasValidBoard.load() && !self->_suspended.load()) {
                                [self triggerAnalysisForCurrentBoard];
                            }
                        }];
                    } else {
                        [self restoreVisibleHints];
                    }
                }
            } else {
                [self suspendAnalysis];
            }
        } @catch (NSException *e) {
            NSLog(@"[ChessDaD] prefsChanged exception guarded: %@", e);
        }
    });
    int token2 = 0;
    notify_register_dispatch("com.doo2h.chessdad/recalibrate", &token2, dispatch_get_main_queue(), ^(int t) {
        (void)t;
        if (![CDConfig sharedConfig].enabled || self->_detached.load() || self->_safeMode.load()) return;
        gSafety.reset();
        self->_standbyMode.store(false);
        self->_userActivatedCapture.store(true);
        self->_suspended.store(false);
        if (self.overlay) self.overlay.standbyMode = NO;
        [self startHeartbeatTimer];
        [self overlayDidRequestCalibrate];
    });
}

- (void)startHeartbeatTimer {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self startHeartbeatTimer]; });
        return;
    }
    [self.pollTimer invalidate];
    if (!_userActivatedCapture.load() || _standbyMode.load()) return;
    // Responsive 0.18s cadence so opponent moves are detected immediately after landing.
    NSTimeInterval interval = 0.18;
    self.pollTimer = [NSTimer scheduledTimerWithTimeInterval:interval
                                                      target:self
                                                    selector:@selector(performCaptureCycle)
                                                    userInfo:nil
                                                     repeats:YES];
}

#pragma mark - Calibration Persistence & Multi-Theme Cache

static float CDCalibrationThemeDist(const CalibrationData &a, const CalibrationData &b) {
    if (!a.calibrated || !b.calibrated) return 1.f;
    float sum = 0.f;
    for (int sc = 0; sc < 2; ++sc) {
        const auto &pa = a.templates[0][sc];
        const auto &pb = b.templates[0][sc];
        for (int k = 0; k < 12; ++k) {
            sum += std::fabs(pa.rgb[k] - pb.rgb[k]);
        }
    }
    return sum / 24.f;
}

- (void)loadCalibration {
    NSString *bid = NSBundle.mainBundle.bundleIdentifier ?: @"default";
    NSString *path = [CDPaths calibrationPathForBundle:bid];
    NSString *blob = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
    if(!blob.length) {
        NSString *legacy=[[CDPaths appSupportDir] stringByAppendingPathComponent:path.lastPathComponent];
        blob=[NSString stringWithContentsOfFile:legacy encoding:NSUTF8StringEncoding error:nil];
    }
    if (blob.length > 0) {
        _tracker.calibration.deserialize(blob.UTF8String);
    }
    // Load multi-theme cache (up to 6 themes) so switching board colors never requires recalibration.
    NSString *cachePath = [path stringByAppendingString:@".themes"];
    NSString *cacheText = [NSString stringWithContentsOfFile:cachePath encoding:NSUTF8StringEncoding error:nil];
    _themeCache.clear();
    if (cacheText.length > 0) {
        NSArray<NSString *> *parts = [cacheText componentsSeparatedByString:@"\n===THEME===\n"];
        for (NSString *part in parts) {
            if (part.length < 32) continue;
            CalibrationData c;
            if (c.deserialize(part.UTF8String) && c.calibrated) {
                _themeCache.push_back(std::move(c));
                if (_themeCache.size() >= 6) break;
            }
        }
    }
}

- (void)saveCalibration {
    NSString *bid = NSBundle.mainBundle.bundleIdentifier ?: @"default";
    NSString *path = [CDPaths calibrationPathForBundle:bid];
    NSString *dir = [path stringByDeletingLastPathComponent];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    std::string blob = _tracker.calibration.serialize();
    NSString *str = [NSString stringWithUTF8String:blob.c_str()];
    [str writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];

    // Update multi-theme cache (replace matching theme or prepend up to 6 distinct themes).
    if (_tracker.calibration.calibrated) {
        bool replaced = false;
        for (auto &existing : _themeCache) {
            if (CDCalibrationThemeDist(existing, _tracker.calibration) < 0.045f) {
                existing = _tracker.calibration;
                replaced = true;
                break;
            }
        }
        if (!replaced) {
            _themeCache.insert(_themeCache.begin(), _tracker.calibration);
            if (_themeCache.size() > 6) _themeCache.resize(6);
        }
        NSMutableArray<NSString *> *serialized = [NSMutableArray arrayWithCapacity:_themeCache.size()];
        for (const auto &c : _themeCache) {
            NSString *s = [NSString stringWithUTF8String:c.serialize().c_str()];
            if (s.length) [serialized addObject:s];
        }
        NSString *cachePath = [path stringByAppendingString:@".themes"];
        [[serialized componentsJoinedByString:@"\n===THEME===\n"]
            writeToFile:cachePath atomically:YES encoding:NSUTF8StringEncoding error:nil];
    }
}

#pragma mark - Low-Latency Triggers & Capture

- (void)notifyLayerChanged {
    if (!self.started || ![CDConfig sharedConfig].enabled) return;
    NSTimeInterval now = CACurrentMediaTime();
    if (now - self.lastLayerTriggerTime < 0.08) return;
    self.lastLayerTriggerTime = now;
    [self scheduleDebouncedCapture:0.11];
}

- (void)scheduleDebouncedCapture:(NSTimeInterval)delay {
    _urgentCapture.store(true);
    if (self.capturePending) return;
    self.capturePending = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        self.capturePending = NO;
        [self performCaptureCycle];
    });
}

- (void)suspendAnalysis {
    if(!_suspended.exchange(true)) {
        ++_scopeEpoch;
    }
    ++_analysisSeq;
    _hasValidBoard.store(false);
    _refreshDisplay.store(true);
    {
        std::lock_guard<std::mutex> lock(_stateLock);
        _lastAnalyzedFEN.clear();
        _lastAnalyzedEngineKey.clear();
    }
    if(_engineReady.load() && _engine)_engine->stop();
    dispatch_async(dispatch_get_main_queue(), ^{
        [self.overlay clearBoardOverlay];
        CDConfig *cfg = [CDConfig sharedConfig];
        if (!cfg.enabled) {
            [self.pollTimer invalidate];
            self.pollTimer = nil;
            [self.overlay applyConfig:cfg];
        }
    });
}

- (MoveList)recognizeMoveStrip:(const RGBImage&)snap rect:(BoardRect)rect {
    if(!rect.valid()||rect.y<12)return {};
    // ChessAIRumble places its SAN strip at the top of the screen, above the speech bubbles.
    int height=std::min(rect.y,std::max(80,(int)std::lround(rect.size*.22)));
    BoardRect area{0,0,std::min(snap.width,height)};
    float diff=1.f;
    if(_lastOCRImage.valid()&&_lastOCRImage.width==snap.width&&_lastOCRImage.height==snap.height)
        diff=BoardRecognizer::boardDiffScore(_lastOCRImage,snap,area);
    NSTimeInterval now=CACurrentMediaTime();
    if(_lastOCRImage.valid()&&diff<.008f)return _cachedOCR;
    if(_lastOCRTime>0&&now-_lastOCRTime<.8)return {};
    _lastOCRTime=now;
    _lastOCRImage=snap;
    _cachedOCR={};

    CGImageRef cg=CDCreateImage(snap,CGRectMake(0,0,snap.width,height));
    if(!cg)return {};
    VNRecognizeTextRequest *request=[[VNRecognizeTextRequest alloc] initWithCompletionHandler:nil];
    request.recognitionLevel=VNRequestTextRecognitionLevelAccurate;
    request.usesLanguageCorrection=NO;
    request.recognitionLanguages=@[@"en-US"];
    VNImageRequestHandler *handler=[[VNImageRequestHandler alloc] initWithCGImage:cg options:@{}];
    NSError *error=nil;
    BOOL ok=[handler performRequests:@[request] error:&error];
    CGImageRelease(cg);
    if(!ok)return {};

    std::vector<CDText> texts;
    std::vector<CDText> words;
    for(VNRecognizedTextObservation *obs in request.results) {
        VNRecognizedText *candidate=[[obs topCandidates:1] firstObject];
        if(!candidate||candidate.confidence<.5f)continue;
        CGRect bb=obs.boundingBox;
        texts.push_back({CDString(candidate.string),bb.origin.x*snap.width,
                         (1.0-bb.origin.y-bb.size.height)*height,
                         bb.size.width*snap.width,bb.size.height*height});
        // OCR may return the logical string in a different order from the visual RTL strip.
        // Word boxes recover the order actually displayed.
        NSString *string=candidate.string;
        static NSRegularExpression *wordRegex = nil;
        static dispatch_once_t regexOnce;
        dispatch_once(&regexOnce, ^{
            wordRegex = [NSRegularExpression regularExpressionWithPattern:@"\\S+" options:0 error:nil];
        });
        for(NSTextCheckingResult *match in [wordRegex matchesInString:string options:0 range:NSMakeRange(0,string.length)]) {
            VNRectangleObservation *box=[candidate boundingBoxForRange:match.range error:nil];
            if(!box)continue;
            CGRect wb=box.boundingBox;
            words.push_back({CDString([string substringWithRange:match.range]),wb.origin.x*snap.width,
                             (1.0-wb.origin.y-wb.size.height)*height,
                             wb.size.width*snap.width,wb.size.height*height});
        }
    }
    auto parsed=CDParseTexts(texts);
    if(parsed.empty())parsed=CDParseTexts(words);
    if(!parsed.empty())_cachedOCR=parsed.front();
    return _cachedOCR;
}

- (void)writeDiagnostics:(NSString *)report image:(const RGBImage&)snap rect:(BoardRect)rect
                 result:(const TrackerResult&)result board:(const ChessBoard&)board {
    NSString *dir=[CDPaths diagnosticsDir];
    NSFileManager *fm=NSFileManager.defaultManager;
    NSString *marker=[dir stringByAppendingPathComponent:@".captured"];
    if([fm fileExistsAtPath:marker])return;
    if(![fm createDirectoryAtPath:dir withIntermediateDirectories:YES
                       attributes:@{NSFilePosixPermissions:@0755} error:nil]) {
        NSLog(@"[ChessDaD] Cannot create diagnostics directory %@",dir);
        return;
    }
    NSMutableString *text=[NSMutableString stringWithString:report?:@""];
    [text appendFormat:@"\nCapture size: %d x %d\nBoard: x=%d y=%d size=%d\nSource: %s\nOrientation: %@\n",
        snap.width,snap.height,rect.x,rect.y,rect.size,result.source.c_str(),
        result.whiteAtBottom?@"white at bottom":@"black at bottom"];
    if(result.accepted)[text appendFormat:@"FEN: %s\n",board.toFEN().c_str()];
    else [text appendFormat:@"Reading refused: %s\n",result.reason.c_str()];

    CGRect crop=rect.valid()?CGRectMake(rect.x,rect.y,rect.size,rect.size):CGRectMake(0,0,snap.width,snap.height);
    CGImageRef cg=CDCreateImage(snap,crop);
    if(!cg)return;
    NSData *png=UIImagePNGRepresentation([UIImage imageWithCGImage:cg]);
    CGImageRelease(cg);
    NSString *imagePath=[dir stringByAppendingPathComponent:@"board.png"];
    NSString *listPath=[dir stringByAppendingPathComponent:@"classes.txt"];
    BOOL wroteText=[text writeToFile:listPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
    BOOL wroteImage=png&&[png writeToFile:imagePath atomically:YES];
    if(wroteText&&wroteImage) {
        chmod(listPath.fileSystemRepresentation,0644);
        chmod(imagePath.fileSystemRepresentation,0644);
        [@"1" writeToFile:marker atomically:YES encoding:NSUTF8StringEncoding error:nil];
        NSLog(@"[ChessDaD] Diagnostics saved to %@",dir);
    } else NSLog(@"[ChessDaD] Failed to write diagnostics to %@",dir);
}

- (void)restoreVisibleHints {
    if (_suspended.load() || _detached.load()) return;
    AnalysisResult saved;
    ChessBoard savedBoard;
    std::optional<ChessBoard> oppBefore;
    std::optional<Move> oppMove;
    BoardRect savedRect;
    {
        std::lock_guard<std::mutex> lock(_stateLock);
        saved = _lastAnalysis;
        savedBoard = _lastAnalysisBoard;
        oppBefore = _boardBeforeOpp;
        oppMove = _lastOppMove;
        savedRect = _lastBoardRect;
    }
    if (saved.lines.empty()) return;
    _hasValidBoard.store(true);
    void (^apply)(void) = ^{
        if (!self.overlay) [self attachOverlayWindow];
        if (!self.overlay) return;
        CDConfig *cfg = [CDConfig sharedConfig];
        if (!cfg.enabled) return;
        if (savedRect.valid()) {
            self.overlay.boardFrame = CGRectMake(savedRect.x, savedRect.y, savedRect.size, savedRect.size);
        }
        if (![self shouldShowHintsForBoard:savedBoard config:cfg]) {
            self.overlay.hintsActive = NO;
            [self.overlay showWaitingForTurn:(savedBoard.sideToMove == Color::White) config:cfg];
            return;
        }
        self.overlay.hintsActive = YES;
        MoveExplanation exp = MoveExplainer::explainMove(savedBoard, saved, oppBefore, oppMove);
        [self.overlay updateAnalysis:saved board:savedBoard explanation:exp config:cfg];
    };
    if ([NSThread isMainThread]) apply();
    else dispatch_async(dispatch_get_main_queue(), apply);
}

- (AnalysisResult)copyLastAnalysis {
    std::lock_guard<std::mutex> lock(_stateLock);
    return _lastAnalysis;
}

- (void)storeLastAnalysis:(const AnalysisResult &)res forBoard:(const ChessBoard &)board {
    std::lock_guard<std::mutex> lock(_stateLock);
    _lastAnalysis = res;
    _lastAnalysisBoard = board;
}

- (void)decrementPendingStageForBundle:(NSString *)guardBid {
    int prev = _pendingStages.fetch_sub(1);
    if (prev <= 1) {
        if (prev < 1) _pendingStages.store(0);
        [CDLogger clearStageMarkerForBundleID:guardBid];
    }
}

- (void)clearHintsWithToast:(nullable NSString *)toast {
    ++_analysisSeq;
    _hasValidBoard.store(false);
    if (_engine) _engine->stop();
    {
        std::lock_guard<std::mutex> lock(_stateLock);
        _lastAnalysis = AnalysisResult{};
        _lastAnalyzedFEN.clear();
        _lastAnalyzedEngineKey.clear();
        _boardBeforeOpp.reset();
        _lastOppMove.reset();
    }
    uint64_t seq = _analysisSeq.load();
    void (^apply)(void) = ^{
        try {
            @try {
                if (self->_analysisSeq.load() != seq) return;
                self.overlay.hintsActive = NO;
                [self.overlay clearBoardOverlay];
                if (toast.length) [self.overlay showStatusToast:toast];
            } @catch (NSException *e) { (void)e; }
        } catch (...) {}
    };
    if ([NSThread isMainThread]) apply();
    else dispatch_async(dispatch_get_main_queue(), apply);
}

- (BOOL)hostIsCovered:(UIWindow *)host {
    if (!host) return NO;
    @try {
        // Walk the active presented VC chain (never treat a normal game presentedViewController
        // such as Chess.com Game 2 / Rematch / Review as a modal blocker!).
        UIViewController *vc = host.rootViewController;
        int depth = 0;
        while (vc && depth++ < 16) {
            if (vc.transitionCoordinator) return YES;
            UIViewController *next = vc.presentedViewController;
            if (!next || next.isBeingDismissed) break;
            vc = next;
        }
        if (vc && vc != host.rootViewController && !vc.isBeingDismissed) {
            if ([vc isKindOfClass:[UIAlertController class]]) return YES;
            NSString *cls = NSStringFromClass(vc.class).lowercaseString ?: @"";
            if ([cls containsString:@"sfsafariviewcontroller"] ||
                [cls containsString:@"skstoreproduct"] ||
                [cls containsString:@"uiactivityviewcontroller"] ||
                [cls containsString:@"mfmailcompose"] ||
                [cls containsString:@"gadfullscreen"] ||
                [cls containsString:@"gadad"] ||
                [cls containsString:@"admob"] ||
                [cls containsString:@"paywall"]) {
                return YES;
            }
        }
        // Only skip when another opaque window strictly ABOVE host covers the board area.
        for (UIWindow *w in host.windowScene.windows) {
            if (!w || w == host || w.hidden || w.alpha < 0.85) continue;
            if (w.windowLevel <= host.windowLevel || w.windowLevel >= UIWindowLevelAlert - 2.0) continue;
            if ([NSStringFromClass(w.class) isEqualToString:@"CDOverlayWindow"]) continue;
            if (w.bounds.size.height < host.bounds.size.height * 0.70) continue;
            if (w.bounds.size.width < host.bounds.size.width * 0.75) continue;
            return YES;
        }
    } @catch (NSException *e) {
        (void)e;
    }
    return NO;
}

- (BOOL)hostLooksLikeReviewScreen:(UIWindow *)host {
    if (!host || ![NSThread isMainThread]) return NO;
    @try {
        UIViewController *vc = host.rootViewController;
        int depth = 0;
        while (vc && depth++ < 16) {
            NSString *cls = NSStringFromClass(vc.class).lowercaseString ?: @"";
            NSString *ttl = vc.title.lowercaseString ?: @"";
            if ([cls containsString:@"gamereview"] ||
                [cls containsString:@"selfanalysis"] ||
                [cls containsString:@"analysisboard"] ||
                [cls containsString:@"reviewboard"] ||
                [cls containsString:@"gameanalysis"] ||
                [cls containsString:@"archivegame"] ||
                [cls containsString:@"postgame"] ||
                [cls containsString:@"replay"] ||
                [ttl containsString:@"game review"] ||
                [ttl containsString:@"analysis"] ||
                [ttl containsString:@"مراجعة"] ||
                [ttl containsString:@"تحليل"]) {
                return YES;
            }
            if (vc.presentedViewController && !vc.presentedViewController.isBeingDismissed) {
                vc = vc.presentedViewController;
            } else if ([vc isKindOfClass:[UINavigationController class]]) {
                UIViewController *top = [(UINavigationController *)vc topViewController];
                if (!top || top == vc) break;
                vc = top;
            } else if ([vc isKindOfClass:[UITabBarController class]]) {
                UIViewController *sel = [(UITabBarController *)vc selectedViewController];
                if (!sel || sel == vc) break;
                vc = sel;
            } else {
                break;
            }
        }
    } @catch (NSException *e) {
        (void)e;
    }
    return NO;
}

- (void)keepHintsAfterBadCapture:(NSString *)guardBid {
    [CDLogger clearStageMarkerForBundleID:guardBid];
    _visionBusy.store(false);
    if (![self copyLastAnalysis].lines.empty()) {
        CDLog(@"SKIP", @"Unusable snapshot — keeping the last hints");
        [self restoreVisibleHints];
        return;
    }
    [self noteCaptureFailure:@"empty snapshot"];
}

- (void)performCaptureCycle {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self performCaptureCycle]; });
        return;
    }
    if (!self.started || !_userActivatedCapture.load() || _standbyMode.load() || _safeMode.load() || _inBackground.load() || _detached.load()) return;
    BOOL urgent = _urgentCapture.exchange(false);
    NSTimeInterval now = CACurrentMediaTime();
    if (_visionBusy.load()) {
        if (_busySince == 0) _busySince = now;
        // Recover stuck WebKit snapshots (or urgent user force-refresh) after timeout without piling up frames.
        if ((_webCapturePending.load() && now - _busySince > 3.5) || (urgent && now - _busySince > 2.5)) {
            _webCapturePending.store(false);
            _visionBusy.store(false);
            _busySince = 0;
        } else {
            if (urgent) [self restoreVisibleHints];
            return;
        }
    } else {
        _busySince = 0;
    }
    int stable = _stableReads.load();
    int missedNow = _missedBoardFrames.load();
    BOOL waitingOpp = _waitingForOpponent.load();
    // Ultra-responsive polling when waiting for opponent's move or during motion; light backoff when off-board.
    NSTimeInterval minGap = (missedNow >= 3) ? 0.75 : ((waitingOpp || stable < 2) ? 0.17 : 0.28);
    if (!urgent && _lastCaptureTime > 0 && (now - _lastCaptureTime) < minGap) return;
    _lastCaptureTime = now;

    CDLogBreadcrumb(@"capture.timer.fire");
    CDConfig *cfg = [CDConfig sharedConfig];
    BOOL diagOn = cfg.diagnosticsEnabled;
    if (!diagOn && (_lastDiagEnabled.exchange(false) || !_diagMarkerKnownClean.load())) {
        NSString *marker = [[CDPaths diagnosticsDir] stringByAppendingPathComponent:@".captured"];
        if ([NSFileManager.defaultManager fileExistsAtPath:marker]) {
            [NSFileManager.defaultManager removeItemAtPath:marker error:nil];
        }
        _diagMarkerKnownClean.store(true);
    } else if (diagOn) {
        _lastDiagEnabled.store(true);
        _diagMarkerKnownClean.store(false);
    }
    if (!cfg.enabled) {
        [self suspendAnalysis];
        return;
    }
    float lowMem = 0.f;
#ifdef __APPLE__
    size_t avail = os_proc_available_memory();
    if (avail > 0 && avail < (36ull * 1024ull * 1024ull)) {
        if (urgent) [self restoreVisibleHints];
        return;
    }
    if (avail > 0 && avail < (52ull * 1024ull * 1024ull)) lowMem = 1.f;
#endif
    CDLogBreadcrumb(@"capture.host.window");
    UIWindow *host = [CDBoardCapture findHostGameWindow];
    if (!host) {
        if (urgent) [self restoreVisibleHints];
        return;
    }
    if ([self hostIsCovered:host]) {
        gSafety.learn(1.f, std::min(1.f, _missedBoardFrames.load() / 6.f), 0.f, 0.f);
        CDLogBreadcrumb(@"capture.modal.skip");
        int covered = _coveredFrames.fetch_add(1) + 1;
        if (covered >= 3 && ![self copyLastAnalysis].lines.empty()) {
            [self clearHintsWithToast:nil];
        } else if (urgent && covered < 3) {
            [self restoreVisibleHints];
        }
        return;
    }
    _coveredFrames.store(0);
    {
        float missedN = std::min(1.f, _missedBoardFrames.load() / 6.f);
        if (!urgent && gSafety.shouldSkip(0.f, missedN, lowMem)) {
            CDLogBreadcrumb(@"capture.safety.skip");
            return;
        }
    }
    if (!self.overlay) [self attachOverlayWindow];

    BOOL visionOnly = [CDScopeGuard isVisionOnlyHost];
    CDLogBreadcrumb(@"capture.scope.check");
    if ([CDScopeGuard isCurrentProcessBlocked]) {
        [self detachBecauseBindingChanged:@"excluded process"];
        return;
    }
    _suspended.store(false);
    if(_visionBusy.exchange(true))return;
    _busySince = now;
    NSString *guardBid = NSBundle.mainBundle.bundleIdentifier ?: @"unknown";

    chessdad::Strategy strategy = (chessdad::Strategy)_strategy.load();
    if (strategy == chessdad::Strategy::Disabled) {
        strategy = chessdad::Strategy::ManualTap;
        _strategy.store((int)strategy);
    }
    BOOL useReflection = (strategy == chessdad::Strategy::NativeReflection) && !visionOnly;
    BOOL useWeb = (strategy == chessdad::Strategy::WebViewSnapshot);
    BOOL browser = [CDScopeGuard isBrowserHost];
    if (browser) useWeb = YES;
    // Never let embedded ad/news/store WKWebViews inside native chess apps (e.g. Chess.com)
    // hijack captureWindowRGB:host. Only fall back to WKWebView on non-browsers if window-snapshot crashed.
    if (strategy == chessdad::Strategy::ManualTap &&
        [CDAppProfile windowSnapshotCrashedForBundleID:guardBid]) useWeb = YES;

    CGRect viewBoardFrame = CGRectZero;
    if (useReflection) {
        [CDLogger markStageInProgress:@"capture.view.frame" bundleID:guardBid];
        CDLogBreadcrumb(@"capture.view.frame.begin");
        viewBoardFrame = [CDBoardCapture findBoardFrameInViewHierarchy:host];
        CDLogBreadcrumb(@"capture.view.frame.end");
    }

    if (useWeb) {
        if (_webCapturePending.exchange(true)) { _visionBusy.store(false); _busySince = 0; return; }
        [CDLogger markStageInProgress:@"capture.snapshot.web" bundleID:guardBid];
        CDLogBreadcrumb(@"capture.snapshot.web.begin");
        NSString *why = nil;
        uint64_t epochAtStart = _scopeEpoch.load();
        BOOL started = [CDWebCapture snapshotVisibleWebView:^(UIImage *image, CGRect frame, CGRect screen, NSString *reason) {
            [self finishWebSnapshot:image frame:frame screen:screen reason:reason guardBid:guardBid epoch:epochAtStart];
        } reason:&why];
        if (!started) {
            _webCapturePending.store(false);
            CDLogBreadcrumb(@"capture.snapshot.web.skip");
            CDLog(@"SKIP", @"WKWebView snapshot not started (%@) — trying silent window fallback", why ?: @"unknown");
            if (![CDAppProfile windowSnapshotCrashedForBundleID:guardBid] && !browser) {
                [CDLogger markStageInProgress:@"capture.snapshot" bundleID:guardBid];
                auto fallbackSnap = std::make_shared<RGBImage>([CDBoardCapture captureWindowRGB:host]);
                if (fallbackSnap->valid() && !CDImageIsBlank(*fallbackSnap)) {
                    [self continueAfterSnapshotPtr:fallbackSnap viewBoardFrame:viewBoardFrame uiTexts:[NSMutableArray array] model:chessdad::ModelReadResult() visionOnly:visionOnly guardBid:guardBid];
                    return;
                }
                CDLog(@"SKIP", @"Window fallback blank or empty");
            }
            [self keepHintsAfterBadCapture:guardBid];
        }
        return;
    }

    [CDLogger markStageInProgress:@"capture.snapshot" bundleID:guardBid];
    CDLogBreadcrumb(@"capture.snapshot.begin");
    auto snap = std::make_shared<RGBImage>([CDBoardCapture captureWindowRGB:host]);
    BOOL blank = !snap->valid() || CDImageIsBlank(*snap);
    CDLogBreadcrumb(!blank ? @"capture.snapshot.ok" : @"capture.snapshot.empty");
    if (blank) {
        CDLog(@"SKIP", @"Window snapshot empty (strategy=%s)", chessdad::strategyName(strategy));
        [self keepHintsAfterBadCapture:guardBid];
        return;
    }

    [self continueAfterSnapshotPtr:snap viewBoardFrame:viewBoardFrame uiTexts:[NSMutableArray array] model:chessdad::ModelReadResult() visionOnly:visionOnly guardBid:guardBid];
}


- (void)continueAfterSnapshotPtr:(std::shared_ptr<chessdad::RGBImage>)snapPtr viewBoardFrame:(CGRect)viewBoardFrame uiTexts:(NSMutableArray *)uiTexts model:(chessdad::ModelReadResult)model visionOnly:(BOOL)visionOnly guardBid:(NSString *)guardBid {
    if (!snapPtr || !snapPtr->valid()) {
        [self keepHintsAfterBadCapture:guardBid];
        return;
    }
    CDConfig *cfg = [CDConfig sharedConfig];
    chessdad::Strategy strategy = (chessdad::Strategy)_strategy.load();
    BOOL useReflection = (strategy == chessdad::Strategy::NativeReflection) && !visionOnly;
    CDLogBreadcrumb(@"capture.post.snapshot.begin");
    if (useReflection) {
        // Native chess apps: guarded view collection + safe NSObject-checked model reading
        [CDLogger markStageInProgress:@"capture.view.collect" bundleID:guardBid];
        CDLogBreadcrumb(@"capture.view.collect.begin");
        NSMutableArray *controllers=[NSMutableArray array];
        NSMutableArray *views=[NSMutableArray array];
        NSMutableArray *roots=[NSMutableArray array];
        @try {
            UIWindow *host = [CDBoardCapture findHostGameWindow];
            if (host) CDCollectController(host.rootViewController,controllers,0);
            CDAddRoot(controllers,UIApplication.sharedApplication.delegate);
            if (host) CDAddRoot(controllers,host.windowScene.delegate);
            if (host) CDCollectView(host,host,views,uiTexts,0);
            [roots addObjectsFromArray:controllers];
            [roots addObjectsFromArray:views];
        } @catch (NSException *e) {
            CDLog(@"ERROR", @"View/controller scan exception guarded: %@", e);
        }
        CDLogBreadcrumb(@"capture.view.collect.end");
        [CDLogger markStageInProgress:@"capture.reflect" bundleID:guardBid];
        CDLogBreadcrumb(@"capture.reflect.begin");
        @try {
            if (_modelReader && [_modelReader isKindOfClass:[CDModelReader class]] &&
                [_modelReader respondsToSelector:@selector(readFromRoots:)]) {
                model=[_modelReader readFromRoots:roots];
            }
        } @catch(NSException *e) {
            CDLog(@"ERROR", @"ModelReader exception guarded: %@", e);
        }
        CDLogBreadcrumb(@"capture.reflect.end");
    }

    TrackerInput input;
    for(const auto& c:model.candidates) {
        TrackerInput::Item item;
        item.board=c.board;item.alternate=c.alternateSquares;
        item.hasAlternate=c.hasAlternate;item.fullFEN=c.fullFEN;item.priority=c.priority;
        input.items.push_back(item);
    }
    input.moves=model.moveLists;
    input.hasOrientation=model.hasOrientation;
    input.whiteAtBottom=model.whiteAtBottom;
    UIWindow *hostForReview = [CDBoardCapture findHostGameWindow];
    input.uiHintsReview = [self hostLooksLikeReviewScreen:hostForReview];

    NSString *diagnosticReport=nil;
    // discoveryReport enumerates every ObjC class. Never run it in vision-only hosts or outside
    // the native-reflection strategy: in Chrome v1.0.8 it ran right after capture.snapshot.ok and crashed.
    CDLogBreadcrumb(@"capture.post.snapshot");
    if(cfg.diagnosticsEnabled && useReflection) {
        NSString *marker=[[CDPaths diagnosticsDir] stringByAppendingPathComponent:@".captured"];
        if(![NSFileManager.defaultManager fileExistsAtPath:marker] &&
           _modelReader && [_modelReader respondsToSelector:@selector(discoveryReport)]) {
            CDLogBreadcrumb(@"capture.discovery.report.begin");
            [CDLogger markStageInProgress:@"capture.discovery.report" bundleID:guardBid];
            diagnosticReport=[_modelReader discoveryReport];
            CDLogBreadcrumb(@"capture.discovery.report.end");
        }
    } else if (cfg.diagnosticsEnabled) {
        CDLogBreadcrumb(@"capture.discovery.report.skipped");
        if (!_loggedDiscoverySkip.exchange(true)) {
            CDLog(@"SKIP", @"discoveryReport skipped (strategy=%s visionOnly=%d)", chessdad::strategyName(strategy), visionOnly ? 1 : 0);
        }
    }
    uint64_t epoch=_scopeEpoch.load();
    _pendingStages.fetch_add(1);
    [CDLogger markStageInProgress:@"capture.vision.detect" bundleID:guardBid];

    [self.visionQueue async:^{
        const RGBImage& snap = *snapPtr;
        if(self->_scopeEpoch.load()!=epoch||self->_suspended.load()) {
            self->_visionBusy.store(false);
            [self decrementPendingStageForBundle:guardBid];
            return;
        }
        BoardRect hint;
        if (!CGRectIsEmpty(viewBoardFrame) && viewBoardFrame.size.width >= 120.0) {
            hint.x=(int)round(viewBoardFrame.origin.x);
            hint.y=(int)round(viewBoardFrame.origin.y);
            hint.size=(int)round(MIN(viewBoardFrame.size.width,viewBoardFrame.size.height));
        }

        TrackerInput combined=input;
        // Secondary source: SAN text above the board, from UIKit or offline Vision OCR.
        std::vector<CDText> texts;
        CGFloat upper=viewBoardFrame.size.width>0&&viewBoardFrame.origin.y>0
            ? viewBoardFrame.origin.y : snap.height*.30;
        if(self->_tracker.lastRect.valid())upper=self->_tracker.lastRect.y;
        for(NSDictionary *entry in uiTexts) {
            CGRect f=[entry[@"frame"] CGRectValue];
            if(CGRectGetMidY(f)<upper)
                texts.push_back({CDString(entry[@"text"]),f.origin.x,f.origin.y,f.size.width,f.size.height});
        }
        auto parsed=CDParseTexts(texts);
        // Prefer the longest visible history.
        std::sort(parsed.begin(),parsed.end(),[](const MoveList& a,const MoveList& b){
            return a.entries.size()>b.entries.size();
        });
        if(!parsed.empty())combined.moves.push_back(parsed.front());
        else if(useReflection) {
            // Vision OCR runs only for native boards. On WKWebView/GPU hosts it crashes
            // inside Vision.framework and is the stage recorded as capture.vision.detect.
            BoardRect area=self->_tracker.lastRect.valid()?self->_tracker.lastRect:hint;
            if(area.valid()) {
                MoveList ocr=[self recognizeMoveStrip:snap rect:area];
                if(ocr.valid)combined.moves.push_back(ocr);
            }
        }
        if(useReflection && combined.moves.empty()&&!self->_tracker.lastRect.valid()&&!hint.valid()) {
            BoardRect detected=AdaptiveVision::detect(snap);
            MoveList ocr=[self recognizeMoveStrip:snap rect:detected];
            if(ocr.valid)combined.moves.push_back(ocr);
        }

        if(self->_resync.exchange(false))self->_tracker.requestResync();
        bool force=self->_forceCalibration.exchange(false);
        bool midgameBoundsCalibrated=false;
        CDLogBreadcrumb(@"capture.vision.detect.begin");
        TrackerResult result;
        bool visionThrew=false;
        try {
            result=self->_tracker.process(snap,hint,combined,force);
            // Multi-theme calibration cache: if the user switched board themes or joined mid-game,
            // try cached themes in both orientations before giving up on recognition.
            if (!force && !result.accepted && result.rect.valid() && !self->_themeCache.empty() &&
                result.reason != "piece moving") {
                for (const auto &cachedCal : self->_themeCache) {
                    if (!cachedCal.calibrated) continue;
                    for (int flip = 0; flip < 2; ++flip) {
                        auto trial = std::make_unique<CalibrationData>(cachedCal);
                        if (flip == 1) trial->whiteAtBottom = !trial->whiteAtBottom;
                        auto probe = BoardRecognizer::recognizeBoard(snap, result.rect, *trial);
                        if (AdaptiveVision::reliable(probe)) {
                            self->_tracker.calibration = *trial;
                            result = self->_tracker.process(snap, result.rect, combined, false);
                            if (result.accepted) break;
                        }
                    }
                    if (result.accepted) break;
                }
            }
            // If user tapped Calibrate mid-game (not at starting position), re-lock board geometry
            // and refresh hints immediately instead of dropping hints with a dead-end error.
            if (force && !result.accepted && result.reason == "calibration requires the starting position") {
                self->_tracker.lastRect = BoardRect();
                self->_tracker.requestResync();
                result = self->_tracker.process(snap, hint, combined, false);
                if (result.accepted) {
                    midgameBoundsCalibrated = true;
                    result.changed = true;
                }
            }
        } catch (const std::exception& ex) {
            visionThrew=true;
            CDLog(@"ERROR", @"vision process exception: %s", ex.what());
        } catch (...) {
            visionThrew=true;
            CDLog(@"ERROR", @"vision process unknown exception");
        }
        if (visionThrew) {
            gSafety.learn(0.f, 1.f, 0.f, 0.f);
            CDLogBreadcrumb(@"capture.vision.detect.none");
            self->_visionBusy.store(false);
            [self decrementPendingStageForBundle:guardBid];
            dispatch_async(dispatch_get_main_queue(), ^{ [self restoreVisibleHints]; });
            return;
        }
        CDLogBreadcrumb(result.accepted ? @"capture.vision.detect.board" : @"capture.vision.detect.none");
        if (result.accepted) {
            gSafety.learn(0.f, 0.f, 0.f, 1.f);
            self->_missedBoardFrames.store(0);
            self->_validRectMisses.store(0);
            self->_stableReads.store(result.changed ? 0 : std::min(8, self->_stableReads.load() + 1));
            [CDAppProfile noteSuccessForBundleID:guardBid];
        } else {
            if (result.rect.valid()) {
                // A real chess board is visible on screen: keep safety open and pre-warm Stockfish early.
                gSafety.reset();
                if (!self->_engineReady.load() && !self->_engineInitAttempted.load() && !self->_engineInitInFlight.load()) {
                    [self initializeEngineAsyncForcing:YES];
                }
            } else if (result.reason != "piece moving") {
                gSafety.learn(0.f, std::min(1.f, self->_missedBoardFrames.load() / 6.f), 0.f, 0.f);
            }
            if (result.reason != "piece moving") {
                self->_stableReads.store(0);
                NSTimeInterval nowDiag = CACurrentMediaTime();
                if (nowDiag - self->_lastVisionDiagTime >= 4.0 || result.reason != self->_lastVisionDiagReason) {
                    self->_lastVisionDiagTime = nowDiag;
                    self->_lastVisionDiagReason = result.reason;
                    CDLog(@"VISION", @"Board not ready: reason=%s rect=(%d,%d,%d) cal=%d snap=%dx%d",
                          result.reason.c_str(), result.rect.x, result.rect.y, result.rect.size,
                          self->_tracker.calibration.calibrated ? 1 : 0, snap.width, snap.height);
                }
            }
        }

        if(result.recalibrated)[self saveCalibration];
        if(diagnosticReport)[self writeDiagnostics:diagnosticReport image:snap rect:result.rect
                                            result:result board:self->_tracker.board];

        if(self->_scopeEpoch.load()!=epoch||self->_suspended.load()) {
            self->_visionBusy.store(false);
            [self decrementPendingStageForBundle:guardBid];
            return;
        }
        if(!result.accepted) {
            BOOL haveHints = ![self copyLastAnalysis].lines.empty();
            // Absorb brief animations/glitches (up to 4 frames) without flickering arrows,
            // then count misses normally so end-of-game/resignation/draw overlays NEVER freeze hints forever.
            if ((result.reason == "piece moving" || result.rect.valid()) && haveHints) {
                int vMiss = self->_validRectMisses.fetch_add(1) + 1;
                if (vMiss <= 4) {
                    self->_visionBusy.store(false);
                    [self decrementPendingStageForBundle:guardBid];
                    return;
                }
            }
            int missed = self->_missedBoardFrames.fetch_add(1) + 1;
            int limit = haveHints ? 10 : 6;
            if (haveHints && missed < limit) {
                dispatch_async(dispatch_get_main_queue(), ^{ [self restoreVisibleHints]; });
            } else if (force || missed >= limit) {
                self->_validRectMisses.store(0);
                self->_gameOverShown.store(false);
                [self clearHintsWithToast:(force && !haveHints)
                    ? (([CDConfig sharedConfig].language==0)?@"ابدأ مباراة جديدة لمعايرة الرقعة":@"Show the starting position to calibrate")
                    : nil];
            }
            self->_visionBusy.store(false);
            [self decrementPendingStageForBundle:guardBid];
            return;
        }

        {
            std::lock_guard<std::mutex> lock(self->_stateLock);
            self->_currentBoard = self->_tracker.board;
            self->_lastBoardRect = result.rect;
        }
        self->_hasValidBoard.store(true);
        BOOL isReview = result.isReviewMode ? YES : NO;
        self->_isReviewMode.store(result.isReviewMode);
        BoardRect rect=result.rect;
        BOOL white=result.whiteAtBottom;
        if (result.newGame) {
            self->_manualOrientUntil.store(0.0);
        }
        // Sync whiteAtBottom synchronously BEFORE triggerAnalysisForCurrentBoard so CDHintSideMySide
        // immediately sees the right bottom side (White or Black) on Frame 1 of Game 2!
        CDConfig *syncCfg = [CDConfig sharedConfig];
        if (CACurrentMediaTime() >= self->_manualOrientUntil.load() && syncCfg.whiteAtBottom != white) {
            syncCfg.whiteAtBottom = white;
        } else {
            white = syncCfg.whiteAtBottom;
        }
        BOOL showNow = [self shouldShowHintsForBoard:self->_tracker.board config:syncCfg];
        self->_waitingForOpponent.store(!showNow);
        if (!self->_engineReady.load() && !self->_engineInitAttempted.load() && !self->_engineInitInFlight.load()) {
            [self initializeEngineAsyncForcing:NO];
        }
        self->_pendingStages.fetch_add(1);
        [CDLogger markStageInProgress:@"capture.result.dispatch" bundleID:guardBid];
        CDLogBreadcrumb(@"capture.result.dispatch");
        int rectX = rect.x, rectY = rect.y, rectSize = rect.size;
        dispatch_async(dispatch_get_main_queue(), ^{
            try {
                @try {
                    [CDLogger markStageInProgress:@"capture.overlay.draw" bundleID:guardBid];
                    CDLogBreadcrumb(@"capture.overlay.draw.begin");
                    if (self.overlay && rectSize >= 64) {
                        self.overlay.boardFrame=CGRectMake(rectX,rectY,rectSize,rectSize);
                        self.overlay.reviewMode = isReview;
                        CDConfig *live=[CDConfig sharedConfig];
                        if(live.whiteAtBottom!=white) {
                            live.whiteAtBottom=white;
                            [self.overlay applyConfig:live];
                        }
                        if(force) {
                            BOOL ar=live.language==0;
                            if (midgameBoundsCalibrated) {
                                [self.overlay showStatusToast:ar
                                    ? @"تم تحديث موقع الرقعة ✓ (المعايرة الكاملة عند بداية المباراة)"
                                    : @"Board bounds updated ✓ (full calibration at move 0)"];
                            } else {
                                [self.overlay showStatusToast:ar?@"تمت المعايرة بنجاح ✓":@"Calibration saved ✓"];
                            }
                        }
                    }
                    CDLogBreadcrumb(@"capture.overlay.draw.end");
                } @catch (NSException *e) {
                    CDLog(@"ERROR", @"overlay draw exception guarded: %@", e);
                }
            } catch (...) {
                CDLog(@"ERROR", @"overlay draw C++ exception guarded");
            }
            [self decrementPendingStageForBundle:guardBid];
        });

        if(result.newGame) {
            self->_gameOverShown.store(false);
            self->_validRectMisses.store(0);
            if (self->_engine) self->_engine->stop();
            {
                std::lock_guard<std::mutex> lock(self->_stateLock);
                self->_lastAnalysis = AnalysisResult{};
                self->_lastAnalyzedFEN.clear();
                self->_lastAnalyzedEngineKey.clear();
                self->_gameMovesSAN.clear();
                self->_boardBeforeOpp.reset();
                self->_lastOppMove.reset();
            }
            [self.engineQueue async:^{ if(self->_engine && self->_engineReady.load()) self->_engine->newGame(); }];
            dispatch_async(dispatch_get_main_queue(), ^{
                @try {
                    self.overlay.hintsActive = NO;
                    [self.overlay clearBoardOverlay];
                } @catch (NSException *e) { (void)e; }
            });
        } else if(!result.moves.empty()) {
            self->_gameOverShown.store(false);
            bool movesOk = true;
            for (const auto& mv : result.moves) if (!mv.isValid()) movesOk = false;
            if (movesOk) {
                ChessBoard prev=result.previous;
                std::vector<std::string> newSANs;
                for(size_t i=0;i+1<result.moves.size();++i) {
                    const Move& step = result.moves[i];
                    if (pieceColor(prev.at(step.from)) != prev.sideToMove) { movesOk = false; break; }
                    newSANs.push_back(prev.moveToSAN(step));
                    prev=prev.applyMove(step);
                }
                if (movesOk) {
                    Move last=result.moves.back();
                    if (pieceColor(prev.at(last.from)) == prev.sideToMove) {
                        newSANs.push_back(prev.moveToSAN(last));
                        if (!result.isReviewMode) {
                            std::lock_guard<std::mutex> lock(self->_stateLock);
                            for (const auto &s : newSANs) {
                                self->_gameMovesSAN.push_back(s);
                                if (self->_gameMovesSAN.size() > 400) self->_gameMovesSAN.erase(self->_gameMovesSAN.begin());
                            }
                        }
                        Color userColor=white?Color::White:Color::Black;
                        BOOL wantBlunder = (syncCfg.blunderSensitivity != CDBlunderSensitivityOff);
                        BOOL wantQuality = syncCfg.showMoveQuality;
                        if(!result.isReviewMode && prev.sideToMove==userColor && (wantBlunder || wantQuality) && ![self copyLastAnalysis].lines.empty()) {
                            [self checkPostMoveBlunder:prev playedMove:last];
                        } else {
                            {
                                std::lock_guard<std::mutex> lock(self->_stateLock);
                                self->_boardBeforeOpp=prev;
                                self->_lastOppMove=last;
                            }
                            dispatch_async(dispatch_get_main_queue(), ^{
                                [self.overlay hideBlunderWarning];
                                [self.overlay clearMoveQualityBadge];
                            });
                        }
                    }
                }
            }
        }
        bool refresh=self->_refreshDisplay.exchange(false);
        BOOL needMissingHints = [self copyLastAnalysis].lines.empty() && !self->_gameOverShown.load() &&
                                self->_engineReady.load() && showNow;
        if(result.changed||force||refresh||needMissingHints)[self triggerAnalysisForCurrentBoard];
        CDLogBreadcrumb(@"capture.result.dispatch.done");
        self->_visionBusy.store(false);
        [self decrementPendingStageForBundle:guardBid];
    }];
}

#pragma mark - Stockfish 19 Analysis

- (BOOL)shouldShowHintsForBoard:(const ChessBoard &)board config:(CDConfig *)cfg {
    if (!cfg) return YES;
    switch (cfg.hintSide) {
        case CDHintSideMySide: {
            Color myColor = cfg.whiteAtBottom ? Color::White : Color::Black;
            return board.sideToMove == myColor;
        }
        case CDHintSideWhiteOnly:
            return board.sideToMove == Color::White;
        case CDHintSideBlackOnly:
            return board.sideToMove == Color::Black;
        case CDHintSideBoth:
        default:
            return YES;
    }
}

- (void)triggerAnalysisForCurrentBoard {
    CDConfig *cfg = [CDConfig sharedConfig];
    if (!cfg.enabled || !_hasValidBoard.load() || _suspended.load() || _standbyMode.load() || _inBackground.load()) return;

    ChessBoard boardSnap;
    std::optional<ChessBoard> oppBefore;
    std::optional<Move> oppMove;
    {
        std::lock_guard<std::mutex> lock(_stateLock);
        boardSnap = _currentBoard;
        oppBefore = _boardBeforeOpp;
        oppMove   = _lastOppMove;
    }

    // Strict validation: never pass an illegal/corrupt vision board to Stockfish 19 (prevents SIGABRT/asserts).
    if (!CDIsStrictlyValidForEngine(boardSnap)) {
        CDLog(@"WARN", @"Skipping analysis: board failed strict engine validation");
        return;
    }
    auto legalMoves = boardSnap.generateLegalMoves();
    if (legalMoves.size() > 218) {
        // Real chess positions cannot exceed 218 legal moves; prevents Stockfish MoveList[MAX_MOVES=256] overflow.
        CDLog(@"WARN", @"Skipping analysis: implausible legal move count (%zu)", legalMoves.size());
        return;
    }
    if (legalMoves.empty()) {
        // Checkmate or stalemate: stop engine and clear stale arrows immediately so hints never hang after a game ends.
        BOOL isMate = boardSnap.inCheck(boardSnap.sideToMove);
        BOOL ar = (cfg.language == 0);
        NSString *toast = nil;
        if (!_gameOverShown.exchange(true)) {
            toast = isMate
                ? (ar ? @"كش مات — انتهت المباراة" : @"Checkmate — game over")
                : (ar ? @"تعادل — انتهت المباراة" : @"Stalemate — game over");
        }
        [self clearHintsWithToast:toast];
        return;
    }
    _gameOverShown.store(false);

    // Ensure Stockfish + NNUE is warming up even during the opponent's turn so response is instant when they move!
    if (!_engineReady.load() && !_engineInitAttempted.load() && !_engineInitInFlight.load()) {
        [self initializeEngineAsyncForcing:NO];
    }

    BOOL showHintsNow = [self shouldShowHintsForBoard:boardSnap config:cfg];
    _waitingForOpponent.store(!showHintsNow);
    if (!showHintsNow) {
        uint64_t seq = ++_analysisSeq;
        BOOL whiteTurn = (boardSnap.sideToMove == Color::White);
        dispatch_async(dispatch_get_main_queue(), ^{
            @try {
                if (self->_analysisSeq.load() != seq || !self->_hasValidBoard.load()) return;
                self.overlay.hintsActive = NO;
                [self.overlay clearThreatMove];
                [self.overlay showWaitingForTurn:whiteTurn config:[CDConfig sharedConfig]];
            } @catch (NSException *e) { (void)e; }
        });
        // Quiet opponent-turn Hash warmup (Ponder) so transposition table is already hot when opponent moves!
        if (cfg.ponderOnOpponentTurn && _engineReady.load() && self->_engine &&
            NSProcessInfo.processInfo.thermalState <= NSProcessInfoThermalStateFair) {
            std::string ponderFen = boardSnap.toFEN();
            if (!ponderFen.empty()) {
                if (self->_engine) self->_engine->stop();
                [self.engineQueue async:^{
                    if (self->_analysisSeq.load() != seq || self->_inBackground.load()) return;
                    self->_engine->ponderWarmup(ponderFen, 420);
                }];
            }
        }
        return;
    }

    if (!_engineReady.load() || !self->_engine || !self->_engine->isInitialized()) {
        if (!_engineInitAttempted.load()) {
            [self initializeEngineAsyncForcing:NO];
        }
        return;
    }

    std::string fen = boardSnap.toFEN();
    if (fen.empty()) return;
    std::string engKey = CDString([self engineConfigKeyForConfig:cfg]);
    {
        std::lock_guard<std::mutex> lock(_stateLock);
        if (fen == _lastAnalyzedFEN && engKey == _lastAnalyzedEngineKey) {
            return;
        }
        _lastAnalyzedFEN = fen;
        _lastAnalyzedEngineKey = engKey;
    }

    uint64_t seq = ++_analysisSeq;
    EngineConfig eCfg = [cfg toEngineConfigApplyingThermalCap:YES];
    dispatch_async(dispatch_get_main_queue(), ^{
        @try { [self.overlay clearThreatMove]; } @catch (NSException *e) { (void)e; }
    });

    // Signal cancellation cleanly (StockfishWrapper guards stop() against go()/newGame()).
    if (self->_engine) self->_engine->stop();
    [self.engineQueue async:^{
        if (self->_analysisSeq.load() != seq || self->_inBackground.load()) return;
        AnalysisResult res = self->_engine->analyzePosition(fen, eCfg, ^(const AnalysisResult& prog) {
            // Executes on Stockfish's internal C++ std::thread: MUST have @autoreleasepool + try/@try
            // so NO exception can ever call std::terminate() (SIGABRT).
            // CRITICAL: NEVER capture `const AnalysisResult& prog` directly into dispatch_async —
            // Objective-C++ blocks capture C++ references by raw pointer to Stockfish's stack variable,
            // causing use-after-free SIGSEGV once onProgressiveUpdate returns! Always copy to owned shared_ptr.
            try {
                @autoreleasepool {
                    @try {
                        if (self->_analysisSeq.load() != seq) return;
                        auto progCopy = std::make_shared<AnalysisResult>(prog);
                        auto expCopy = std::make_shared<MoveExplanation>(
                            MoveExplainer::explainMove(boardSnap, *progCopy, oppBefore, oppMove));
                        ChessBoard boardCopy = boardSnap;
                        dispatch_async(dispatch_get_main_queue(), ^{
                            try {
                                @try {
                                    if (self->_analysisSeq.load() != seq || !self->_hasValidBoard.load()) return;
                                    CDConfig *liveCfg = [CDConfig sharedConfig];
                                    if (!liveCfg.enabled || ![self shouldShowHintsForBoard:boardCopy config:liveCfg]) return;
                                    self.overlay.hintsActive = !progCopy->lines.empty();
                                    [self.overlay updateAnalysis:*progCopy board:boardCopy explanation:*expCopy config:liveCfg];
                                } @catch (NSException *e) {
                                    CDLog(@"ERROR", @"progressive overlay update exception: %@", e);
                                }
                            } catch (...) {}
                        });
                    } @catch (NSException *e) {
                        CDLog(@"ERROR", @"progressive callback exception: %@", e);
                    }
                }
            } catch (...) {
            }
        });

        if (self->_analysisSeq.load() != seq) return;
        if (res.lines.empty()) {
            {
                std::lock_guard<std::mutex> lock(self->_stateLock);
                if (self->_lastAnalyzedFEN == fen) {
                    self->_lastAnalyzedFEN.clear();
                    self->_lastAnalyzedEngineKey.clear();
                }
            }
            // If Stockfish returned no legal moves for a valid position, clear stale hints instead of freezing them.
            if (res.bestMoveUCI == "(none)") {
                [self clearHintsWithToast:nil];
            }
            return;
        }
        [self storeLastAnalysis:res forBoard:boardSnap];
        auto resCopy = std::make_shared<AnalysisResult>(res);
        auto finalExpCopy = std::make_shared<MoveExplanation>(
            MoveExplainer::explainMove(boardSnap, *resCopy, oppBefore, oppMove));
        ChessBoard finalBoardCopy = boardSnap;
        dispatch_async(dispatch_get_main_queue(), ^{
            try {
                @try {
                    if (self->_analysisSeq.load() != seq || !self->_hasValidBoard.load()) return;
                    CDConfig *liveCfg = [CDConfig sharedConfig];
                    if (!liveCfg.enabled || ![self shouldShowHintsForBoard:finalBoardCopy config:liveCfg]) return;
                    self.overlay.hintsActive = YES;
                    [self.overlay updateAnalysis:*resCopy board:finalBoardCopy explanation:*finalExpCopy config:liveCfg];
                } @catch (NSException *e) {
                    CDLog(@"ERROR", @"final overlay update exception: %@", e);
                }
            } catch (...) {}
        });

        // Fast non-blocking Opponent Threat Arrow probe (runs strictly AFTER primary hints are displayed)
        CDConfig *threatCfg = [CDConfig sharedConfig];
        if (threatCfg.showThreatArrow && !self->_inBackground.load() &&
            self->_analysisSeq.load() == seq && !boardSnap.inCheck(boardSnap.sideToMove)) {
            ChessBoard nullBoard = boardSnap;
            nullBoard.sideToMove = opposite(boardSnap.sideToMove);
            nullBoard.epSquare = -1;
            if (CDIsStrictlyValidForEngine(nullBoard) && !nullBoard.generateLegalMoves().empty()) {
                auto threatLine = self->_engine->findBestThreatMove(nullBoard.toFEN(), 140);
                if (self->_analysisSeq.load() == seq && threatLine && !threatLine->uciMoves.empty()) {
                    auto tmv = nullBoard.parseUCI(threatLine->uciMoves[0]);
                    if (tmv) {
                        int curOppCp = -res.lines[0].normalizedCp();
                        int threatOppCp = threatLine->normalizedCp();
                        BOOL isRealThreat = (threatLine->isMate && threatLine->mateIn > 0) ||
                                            (nullBoard.at(tmv->to) != Piece::Empty) ||
                                            (threatOppCp - curOppCp >= 130);
                        if (isRealThreat) {
                            Move threatMoveCopy = *tmv;
                            dispatch_async(dispatch_get_main_queue(), ^{
                                @try {
                                    if (self->_analysisSeq.load() != seq || !self->_hasValidBoard.load()) return;
                                    [self.overlay updateThreatMove:threatMoveCopy forBoard:boardSnap];
                                } @catch (NSException *e) { (void)e; }
                            });
                        }
                    }
                }
            }
        }
    }];
}

#pragma mark - Pre-Move & Post-Move Blunder Warning

- (void)handleTouchBeganAtPoint:(CGPoint)pt {
    CDConfig *cfg = [CDConfig sharedConfig];
    if (!self.started || !cfg.enabled || _suspended.load()) { _selectedFromSq=-1; return; }
    if (!_hasValidBoard.load() || !self.overlay || CGRectIsEmpty(self.overlay.boardFrame)) { _selectedFromSq=-1; return; }

    int sq = [CDBoardCapture squareForPoint:pt inBoardFrame:self.overlay.boardFrame whiteAtBottom:cfg.whiteAtBottom];
    if (sq < 0) return;

    if (cfg.smartFadeOnTouch) {
        [self.overlay setBoardOverlayFaded:YES];
    }

    ChessBoard b;
    {
        std::lock_guard<std::mutex> lock(_stateLock);
        b = _currentBoard;
    }
    Color userColor = cfg.whiteAtBottom ? Color::White : Color::Black;
    Piece p = b.at(sq);
    if (pieceColor(p) == userColor && b.sideToMove == userColor) {
        _selectedFromSq = sq;
        _lastHoveredToSq = -1;
    } else if (_selectedFromSq >= 0 && b.sideToMove == userColor) {
        // Tap-to-move: user tapped a target square after previously selecting a piece
        [self evaluatePreMoveCandidateFrom:_selectedFromSq to:sq];
    }
}

- (void)handleTouchMovedAtPoint:(CGPoint)pt {
    CDConfig *cfg = [CDConfig sharedConfig];
    if (!self.started || !cfg.enabled || _selectedFromSq < 0 || cfg.blunderSensitivity == CDBlunderSensitivityOff) return;
    int toSq = [CDBoardCapture squareForPoint:pt inBoardFrame:self.overlay.boardFrame whiteAtBottom:cfg.whiteAtBottom];
    if (toSq >= 0 && toSq != _selectedFromSq && toSq != _lastHoveredToSq) {
        _lastHoveredToSq = toSq;
        [self evaluatePreMoveCandidateFrom:_selectedFromSq to:toSq];
    }
}

- (void)handleTouchEndedAtPoint:(CGPoint)pt {
    CDConfig *cfg = [CDConfig sharedConfig];
    if (self.overlay) {
        [self.overlay setBoardOverlayFaded:NO];
    }
    if (!self.started || !cfg.enabled || _suspended.load()) return;
    _lastHoveredToSq = -1;
    // screen-only-manual captures only from the floating button. A finger-up during
    // a piece drag was scheduling a capture of the moving board and clearing hints.
    if ((chessdad::Strategy)_strategy.load() == chessdad::Strategy::ManualTap) return;
    [self scheduleDebouncedCapture:0.14];
}

- (void)evaluatePreMoveCandidateFrom:(int)fromSq to:(int)toSq {
    CDConfig *cfg = [CDConfig sharedConfig];
    AnalysisResult saved;
    ChessBoard b;
    {
        std::lock_guard<std::mutex> lock(_stateLock);
        saved = _lastAnalysis;
        b = _currentBoard;
    }
    if (cfg.blunderSensitivity == CDBlunderSensitivityOff || saved.lines.empty()) return;

    std::string uci = squareToStr(fromSq) + squareToStr(toSq);
    auto maybeMv = b.parseUCI(uci);
    if (!maybeMv) {
        maybeMv = b.parseUCI(uci + "q");
        if (!maybeMv) return;
    }

    Move cand = *maybeMv;
    PVLine bestLine = saved.lines[0];

    // Fast path: if candidate is already in cached MultiPV top-3, evaluate immediately!
    for (const auto& l : saved.lines) {
        if (l.bestMove() == cand.toUCI()) {
            BlunderWarning w = MoveExplainer::classifyBlunder(b, cand, bestLine, l, [cfg toBlunderThresholds]);
            dispatch_async(dispatch_get_main_queue(), ^{
                [self.overlay showBlunderWarning:w config:[CDConfig sharedConfig]];
            });
            return;
        }
    }

    // Slow path: run fast Stockfish searchmoves (150ms) off main thread; cancel superseded hovers
    if (!CDIsStrictlyValidForEngine(b)) return;
    std::string fen = b.toFEN();
    std::string candUCI = cand.toUCI();
    BlunderThresholds thresh = [cfg toBlunderThresholds];
    static std::atomic<uint64_t> gHoverSeq{0};
    uint64_t hoverSeq = ++gHoverSeq;
    uint64_t aSeq = _analysisSeq.load();
    [self.engineQueue async:^{
        if (gHoverSeq.load() != hoverSeq || self->_analysisSeq.load() != aSeq) return;
        if (!self->_engine || !self->_engine->isInitialized()) return;
        auto candLine = self->_engine->evaluateCandidateMove(fen, candUCI, 150);
        if (!candLine || gHoverSeq.load() != hoverSeq || self->_analysisSeq.load() != aSeq) return;
        BlunderWarning w = MoveExplainer::classifyBlunder(b, cand, bestLine, *candLine, thresh);
        dispatch_async(dispatch_get_main_queue(), ^{
            @try { [self.overlay showBlunderWarning:w config:[CDConfig sharedConfig]]; } @catch (NSException *e) { (void)e; }
        });
    }];
}

- (void)checkPostMoveBlunder:(const ChessBoard &)boardBefore playedMove:(const Move &)played {
    if (!CDIsStrictlyValidForEngine(boardBefore) || !played.isValid()) return;
    std::string uci = played.toUCI();
    if (!boardBefore.parseUCI(uci)) return;
    CDConfig *cfg = [CDConfig sharedConfig];
    AnalysisResult saved = [self copyLastAnalysis];
    if (saved.lines.empty()) return;
    PVLine bestLine = saved.lines[0];
    BlunderThresholds thresh = [cfg toBlunderThresholds];

    // Fast path: exact #1 engine move or already inside MultiPV cache (0ms Stockfish cost!)
    for (const auto &l : saved.lines) {
        if (l.bestMove() == uci) {
            MoveQualityBadge badge = MoveExplainer::classifyMoveQuality(played, bestLine, l, thresh);
            BlunderWarning w = MoveExplainer::classifyBlunder(boardBefore, played, bestLine, l, thresh);
            dispatch_async(dispatch_get_main_queue(), ^{
                @try {
                    if ([CDConfig sharedConfig].showMoveQuality) [self.overlay showMoveQualityBadge:badge];
                    if (w.severity != BlunderSeverity::None && [CDConfig sharedConfig].blunderSensitivity != CDBlunderSensitivityOff) {
                        [self.overlay showBlunderWarning:w config:[CDConfig sharedConfig]];
                    }
                } @catch (NSException *e) { (void)e; }
            });
            return;
        }
    }

    std::string fen = boardBefore.toFEN();
    ChessBoard bCopy = boardBefore;
    Move mCopy = played;
    [self.engineQueue async:^{
        if (!self->_engine || !self->_engine->isInitialized()) return;
        auto candLine = self->_engine->evaluateCandidateMove(fen, uci, 160);
        if (!candLine) return;
        MoveQualityBadge badge = MoveExplainer::classifyMoveQuality(mCopy, bestLine, *candLine, thresh);
        BlunderWarning w = MoveExplainer::classifyBlunder(bCopy, mCopy, bestLine, *candLine, thresh);
        dispatch_async(dispatch_get_main_queue(), ^{
            @try {
                CDConfig *live = [CDConfig sharedConfig];
                if (live.showMoveQuality) [self.overlay showMoveQualityBadge:badge];
                if (w.severity != BlunderSeverity::None && live.blunderSensitivity != CDBlunderSensitivityOff) {
                    [self.overlay showBlunderWarning:w config:live];
                }
            } @catch (NSException *e) { (void)e; }
        });
    }];
}


- (chessdad::Strategy)currentStrategy {
    return (chessdad::Strategy)_strategy.load();
}

- (void)detachBecauseBindingChanged:(NSString *)reason {
    if (_detached.exchange(true)) return;
    CDLog(@"SKIP", @"Detaching from %@: %@", NSBundle.mainBundle.bundleIdentifier ?: @"?", reason ?: @"binding changed");
    _userActivatedCapture.store(false);
    [self.pollTimer invalidate];
    self.pollTimer = nil;
    [self suspendAnalysis];
    dispatch_async(dispatch_get_main_queue(), ^{
        BOOL ar = ([CDConfig sharedConfig].language == 0);
        [self.overlay showStatusToast:ar ? @"تم تغيير التطبيق المحدد — توقف ChessDaD في هذا التطبيق" : @"Selected app changed — ChessDaD stopped in this app"];
        self.overlay.hidden = YES;
        [self.overlay clearBoardOverlay];
    });
}

- (void)noteCaptureFailure:(NSString *)kind {
    NSString *bid = self.strategyBundleID ?: (NSBundle.mainBundle.bundleIdentifier ?: @"unknown");
    BOOL insisted = _insistTap.exchange(false);
    BOOL visionOnly = [CDScopeGuard isVisionOnlyHost];
    if ([CDAppProfile noteFailureForBundleID:bid kind:kind insisted:insisted visionOnly:visionOnly]) {
        chessdad::Strategy s = [CDAppProfile strategyForBundleID:bid visionOnly:visionOnly];
        _strategy.store((int)s);
        if (s == chessdad::Strategy::Disabled) {
            s = chessdad::Strategy::ManualTap;
            _strategy.store((int)s);
        }
        if (s == chessdad::Strategy::ManualTap) {
            [self.pollTimer invalidate];
            self.pollTimer = nil;
        }
        BOOL ar = ([CDConfig sharedConfig].language == 0);
        NSString *name = [NSString stringWithUTF8String:chessdad::strategyName(s)];
        dispatch_async(dispatch_get_main_queue(), ^{
            [self.overlay showStatusToast:ar
                ? [NSString stringWithFormat:@"إصلاح تلقائي: تم التحويل إلى %@", name]
                : [NSString stringWithFormat:@"Auto-heal: switched to %@", name]];
        });
    }
}

- (void)finishWebSnapshot:(UIImage *)image frame:(CGRect)frame screen:(CGRect)screen reason:(NSString *)reason guardBid:(NSString *)guardBid epoch:(uint64_t)epoch {
    _webCapturePending.store(false);
    if (_detached.load() || _scopeEpoch.load() != epoch) {
        _visionBusy.store(false);
        [CDLogger clearStageMarkerForBundleID:guardBid];
        return;
    }
    if (!image) {
        CDLogBreadcrumb(@"capture.snapshot.web.empty");
        CDLog(@"SKIP", @"WKWebView snapshot failed (%@) — checking silent window fallback", reason ?: @"unknown");
        if (![CDAppProfile windowSnapshotCrashedForBundleID:guardBid] && ![CDScopeGuard forbidsWindowDrawing]) {
            UIWindow *host = [CDBoardCapture findHostGameWindow];
            if (host) {
                auto fallbackSnap = std::make_shared<RGBImage>([CDBoardCapture captureWindowRGB:host]);
                if (fallbackSnap->valid() && !CDImageIsBlank(*fallbackSnap)) {
                    [self continueAfterSnapshotPtr:fallbackSnap viewBoardFrame:CGRectZero uiTexts:[NSMutableArray array] model:chessdad::ModelReadResult() visionOnly:YES guardBid:guardBid];
                    return;
                }
            }
        }
        [self keepHintsAfterBadCapture:guardBid];
        return;
    }
    CDLogBreadcrumb(@"capture.snapshot.web.ok");
    auto snap = std::make_shared<RGBImage>([CDWebCapture screenImageFromWebSnapshot:image frame:frame screen:screen]);
    if (!snap->valid() || CDImageIsBlank(*snap)) {
        CDLogBreadcrumb(@"capture.snapshot.web.empty");
        [self keepHintsAfterBadCapture:guardBid];
        return;
    }
    CDLogBreadcrumb(@"capture.snapshot.ok");
    NSMutableArray *uiTexts = [NSMutableArray array];
    chessdad::ModelReadResult model;
    [self continueAfterSnapshotPtr:snap viewBoardFrame:CGRectZero uiTexts:uiTexts model:model visionOnly:YES guardBid:guardBid];
}

#pragma mark - CDOverlayActionDelegate

- (void)overlayDidTapFloatingButton {
    [self overlayDidTapFloatingButton:YES];
}

- (void)overlayDidTapFloatingButton:(BOOL)openingMenu {
    if (_safeMode.load()) {
        BOOL ar = ([CDConfig sharedConfig].language == 0);
        NSString *stage = [CDLogger safeModeStageForBundleID:NSBundle.mainBundle.bundleIdentifier ?: @"unknown"] ?: @"?";
        [self.overlay showStatusToast:ar
            ? [NSString stringWithFormat:@"وضع الأمان: كراش سابق عند %@. أعد الضبط من الإعدادات", stage]
            : [NSString stringWithFormat:@"Safe mode: previous crash at %@. Reset from Settings", stage]];
        return;
    }
    if (_detached.load()) {
        BOOL ar = ([CDConfig sharedConfig].language == 0);
        [self.overlay showStatusToast:ar ? @"ChessDaD غير مرتبط بهذا التطبيق الآن" : @"ChessDaD is not bound to this app now"];
        return;
    }
    if (_standbyMode.load()) {
        // User intentionally paused in Standby: allow opening the live menu without auto-resuming until they tap Activate / Show Hints.
        return;
    }
    if (_userActivatedCapture.load()) {
        _insistTap.store(false);
        gSafety.reset();
        [self restoreVisibleHints];
        // Do not interrupt running Stockfish analysis just to open the live controls menu.
        // In ManualTap mode or when closing/re-tapping, refresh the board capture.
        if ((chessdad::Strategy)_strategy.load() == chessdad::Strategy::ManualTap || !openingMenu) {
            CDLogBreadcrumb(@"user.manual.capture");
            _urgentCapture.store(true);
            _missedBoardFrames.store(0);
            dispatch_async(dispatch_get_main_queue(), ^{ [self performCaptureCycle]; });
        }
        return;
    }
    if (!_userActivatedCapture.exchange(true)) {
        gSafety.reset();
        _standbyMode.store(false);
        CDLogBreadcrumb(@"user.armed.capture");
        CDLog(@"CTRL", @"User tapped floating button — capture armed (visionOnly=%d)",
              [CDScopeGuard isVisionOnlyHost] ? 1 : 0);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self.overlay) self.overlay.standbyMode = NO;
            if ([CDConfig sharedConfig].enabled) {
                [self startHeartbeatTimer];
                [self scheduleDebouncedCapture:0.15];
            }
        });
    }
}

- (void)overlayDidToggleStandbyMode:(BOOL)active {
    if (_safeMode.load() || _detached.load()) return;
    CDConfig *cfg = [CDConfig sharedConfig];
    BOOL ar = (cfg.language == 0);
    if (!active) {
        // Enter explicit Standby (paused) mode
        _standbyMode.store(true);
        _userActivatedCapture.store(false);
        _waitingForOpponent.store(false);
        CDLog(@"CTRL", @"User switched mode to Standby");
        [self suspendAnalysis];
        dispatch_async(dispatch_get_main_queue(), ^{
            [self.pollTimer invalidate];
            self.pollTimer = nil;
            if (self.overlay) {
                self.overlay.standbyMode = YES;
                self.overlay.hintsActive = NO;
                [self.overlay clearBoardOverlay];
                [self.overlay showStatusToast:ar ? @"⏸ وضع الانتظار (Standby) — متوقف مؤقتاً" : @"⏸ Standby Mode — paused"];
            }
        });
        return;
    }

    // Activate Live Mode immediately & force engine warmup!
    if (!cfg.enabled) {
        cfg.enabled = YES;
        [cfg save];
        [self.overlay applyConfig:cfg];
    }
    gSafety.reset();
    _standbyMode.store(false);
    _suspended.store(false);
    _userActivatedCapture.store(true);
    _missedBoardFrames.store(0);
    _validRectMisses.store(0);
    _coveredFrames.store(0);
    _gameOverShown.store(false);
    _stableReads.store(0);
    _refreshDisplay.store(true);
    _urgentCapture.store(true);
    if (_visionBusy.load() && _busySince > 0 && (CACurrentMediaTime() - _busySince) > 1.5) {
        _webCapturePending.store(false);
        _visionBusy.store(false);
        _busySince = 0;
    }
    {
        std::lock_guard<std::mutex> lock(_stateLock);
        _lastAnalyzedFEN.clear();
        _lastAnalyzedEngineKey.clear();
    }
    CDLog(@"CTRL", @"User activated Live mode from Standby");
    if (!_engineReady.load() && !_engineInitInFlight.load()) {
        _engineInitAttempted.store(false);
        [self initializeEngineAsyncForcing:YES];
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self.overlay) [self attachOverlayWindow];
        self.overlay.hidden = NO;
        self.overlay.standbyMode = NO;
        [self startHeartbeatTimer];
        [self.overlay showStatusToast:ar ? @"🟢 تم التفعيل المباشر — جاري قراءة الرقعة..." : @"🟢 Live Mode active — scanning board..."];
        [self performCaptureCycle];
    });
}

- (void)overlayDidChangeConfig:(CDConfig *)config {
    if (!config.enabled) {
        [self suspendAnalysis];
        return;
    }
    if (_safeMode.load()) return;
    NSString *oldEngineKey = _lastEngineConfigKey ?: @"";
    NSString *newEngineKey = [self engineConfigKeyForConfig:config];
    BOOL engineChanged = ![oldEngineKey isEqualToString:newEngineKey];
    _lastEngineConfigKey = newEngineKey;
    [CDLogger setVerboseBreadcrumbsEnabled:config.diagnosticsEnabled];
    gSafety.reset();

    _standbyMode.store(false);
    _userActivatedCapture.store(true);
    _suspended.store(false);
    _engineErrorShown.store(false);
    _engineInitAttempted.store(false);
    if (config.blunderSensitivity == CDBlunderSensitivityOff) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self.overlay hideBlunderWarning]; });
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self.overlay) [self attachOverlayWindow];
        self.overlay.standbyMode = NO;
        [self startHeartbeatTimer];
        if (!self->_hasValidBoard.load()) {
            [self performCaptureCycle];
        } else if (!engineChanged) {
            [self restoreVisibleHints];
        }
    });
    if (engineChanged) {
        [self.visionQueue async:^{
            if (self->_hasValidBoard.load()) {
                [self triggerAnalysisForCurrentBoard];
            }
        }];
    }
}

- (void)overlayDidRequestShowHints {
    if (_safeMode.load()) {
        BOOL ar = ([CDConfig sharedConfig].language == 0);
        NSString *stage = [CDLogger safeModeStageForBundleID:NSBundle.mainBundle.bundleIdentifier ?: @"unknown"] ?: @"?";
        [self.overlay showStatusToast:ar
            ? [NSString stringWithFormat:@"وضع الأمان: كراش سابق عند %@. أعد الضبط من الإعدادات", stage]
            : [NSString stringWithFormat:@"Safe mode: previous crash at %@. Reset from Settings", stage]];
        return;
    }
    if (_detached.load()) {
        BOOL ar = ([CDConfig sharedConfig].language == 0);
        [self.overlay showStatusToast:ar ? @"ChessDaD غير مرتبط بهذا التطبيق الآن" : @"ChessDaD is not bound to this app now"];
        return;
    }
    CDConfig *cfg = [CDConfig sharedConfig];
    if (!cfg.enabled) {
        cfg.enabled = YES;
        [cfg save];
        [self.overlay applyConfig:cfg];
    }
    gSafety.reset();
    _standbyMode.store(false);
    _suspended.store(false);
    _userActivatedCapture.store(true);
    _missedBoardFrames.store(0);
    _validRectMisses.store(0);
    _coveredFrames.store(0);
    _gameOverShown.store(false);
    _stableReads.store(0);
    _refreshDisplay.store(true);
    _urgentCapture.store(true);
    if (_visionBusy.load() && _busySince > 0 && (CACurrentMediaTime() - _busySince) > 1.5) {
        _webCapturePending.store(false);
        _visionBusy.store(false);
        _busySince = 0;
    }
    {
        std::lock_guard<std::mutex> lock(_stateLock);
        _lastAnalyzedFEN.clear();
        _lastAnalyzedEngineKey.clear();
    }
    if (!_engineReady.load() && !_engineInitInFlight.load()) {
        _engineInitAttempted.store(false);
        [self initializeEngineAsyncForcing:YES];
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self.overlay) [self attachOverlayWindow];
        self.overlay.hidden = NO;
        self.overlay.standbyMode = NO;
        [self startHeartbeatTimer];
        [self restoreVisibleHints];
        BOOL ar = (cfg.language == 0);
        [self.overlay showStatusToast:ar ? @"⚡ جاري إظهار وتحديث التلميحات..." : @"⚡ Showing & refreshing hints..."];
        [self performCaptureCycle];
    });
}

- (void)overlayDidToggleOrientation:(BOOL)whiteAtBottom {
    _manualOrientUntil.store(CACurrentMediaTime() + 5.0);
    gSafety.reset();
    _standbyMode.store(false);
    _suspended.store(false);
    _userActivatedCapture.store(true);
    _missedBoardFrames.store(0);
    _validRectMisses.store(0);
    _coveredFrames.store(0);
    _gameOverShown.store(false);
    _stableReads.store(0);
    _refreshDisplay.store(true);
    _urgentCapture.store(true);
    ++_analysisSeq;
    if (_engine) _engine->stop();
    {
        std::lock_guard<std::mutex> lock(_stateLock);
        _lastAnalysis = AnalysisResult{};
        _lastAnalyzedFEN.clear();
        _lastAnalyzedEngineKey.clear();
        _boardBeforeOpp.reset();
        _lastOppMove.reset();
    }
    [self.visionQueue async:^{
        self->_tracker.calibration.whiteAtBottom = whiteAtBottom;
        self->_tracker.requestResync();
    }];
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self.overlay) [self attachOverlayWindow];
        self.overlay.standbyMode = NO;
        self.overlay.hintsActive = NO;
        [self.overlay clearBoardOverlay];
        [self startHeartbeatTimer];
        [self performCaptureCycle];
    });
}

- (void)overlayDidRequestCalibrate {
    gSafety.reset();
    _standbyMode.store(false);
    _suspended.store(false);
    _userActivatedCapture.store(true);
    _missedBoardFrames.store(0);
    _validRectMisses.store(0);
    _coveredFrames.store(0);
    _gameOverShown.store(false);
    _stableReads.store(0);
    _manualOrientUntil.store(0.0);
    _forceCalibration.store(true);
    _refreshDisplay.store(true);
    _urgentCapture.store(true);
    {
        std::lock_guard<std::mutex> lock(_stateLock);
        _lastAnalyzedFEN.clear();
        _lastAnalyzedEngineKey.clear();
    }
    if (!_engineReady.load() && !_engineInitInFlight.load()) {
        _engineInitAttempted.store(false);
        [self initializeEngineAsyncForcing:YES];
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self.overlay) [self attachOverlayWindow];
        self.overlay.standbyMode = NO;
        [self startHeartbeatTimer];
        [self performCaptureCycle];
    });
}

- (void)overlayDidRequestResync {
    gSafety.reset();
    _standbyMode.store(false);
    _suspended.store(false);
    _userActivatedCapture.store(true);
    _resync.store(true);
    _missedBoardFrames.store(0);
    _validRectMisses.store(0);
    _coveredFrames.store(0);
    _gameOverShown.store(false);
    _stableReads.store(0);
    _manualOrientUntil.store(0.0);
    _refreshDisplay.store(true);
    _urgentCapture.store(true);
    if (_visionBusy.load() && _busySince > 0 && (CACurrentMediaTime() - _busySince) > 1.5) {
        _webCapturePending.store(false);
        _visionBusy.store(false);
        _busySince = 0;
    }
    ++_analysisSeq;
    _hasValidBoard.store(false);
    if (_engine) _engine->stop();
    {
        std::lock_guard<std::mutex> lock(_stateLock);
        _lastAnalysis = AnalysisResult{};
        _lastAnalyzedFEN.clear();
        _lastAnalyzedEngineKey.clear();
        _gameMovesSAN.clear();
        _boardBeforeOpp.reset();
        _lastOppMove.reset();
    }
    if (!_engineReady.load() && !_engineInitInFlight.load()) {
        _engineInitAttempted.store(false);
        [self initializeEngineAsyncForcing:YES];
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self.overlay) [self attachOverlayWindow];
        self.overlay.standbyMode = NO;
        self.overlay.hintsActive = NO;
        [self.overlay clearBoardOverlay];
        [self startHeartbeatTimer];
        BOOL ar = ([CDConfig sharedConfig].language == 0);
        [self.overlay showStatusToast:ar ? @"جاري إعادة مزامنة الرقعة..." : @"Re-syncing board..."];
        [self performCaptureCycle];
    });
}

- (void)overlayDidRequestCopyFEN {
    std::string fen;
    {
        std::lock_guard<std::mutex> lock(_stateLock);
        fen = _currentBoard.toFEN();
    }
    BOOL ar = ([CDConfig sharedConfig].language == 0);
    if (fen.empty()) {
        [self.overlay showStatusToast:ar ? @"لا توجد رقعة مرصودة للنسخ" : @"No board detected to copy"];
        return;
    }
    NSString *fenStr = [NSString stringWithUTF8String:fen.c_str()];
    UIPasteboard.generalPasteboard.string = fenStr;
    [self.overlay showStatusToast:ar ? @"📋 تم نسخ وضعية FEN للحافظة ✓" : @"📋 FEN copied to clipboard ✓"];
}

- (void)overlayDidRequestCopyPGN {
    std::vector<std::string> moves;
    std::string fen;
    {
        std::lock_guard<std::mutex> lock(_stateLock);
        moves = _gameMovesSAN;
        fen = _currentBoard.toFEN();
    }
    BOOL ar = ([CDConfig sharedConfig].language == 0);
    NSMutableString *pgn = [NSMutableString string];
    if (moves.empty()) {
        if (fen.empty()) {
            [self.overlay showStatusToast:ar ? @"لا توجد نقلات مسجّلة بعد" : @"No moves recorded yet"];
            return;
        }
        [pgn appendFormat:@"[SetUp \"1\"]\n[FEN \"%s\"]\n*", fen.c_str()];
    } else {
        for (size_t i = 0; i < moves.size(); ++i) {
            if ((i % 2) == 0) {
                [pgn appendFormat:@"%zu. %s ", (i / 2) + 1, moves[i].c_str()];
            } else {
                [pgn appendFormat:@"%s ", moves[i].c_str()];
            }
        }
        [pgn appendString:@"*"];
    }
    UIPasteboard.generalPasteboard.string = [pgn stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    [self.overlay showStatusToast:ar
        ? [NSString stringWithFormat:@"📜 تم نسخ PGN (%zu نقلة) ✓", moves.size()]
        : [NSString stringWithFormat:@"📜 PGN copied (%zu moves) ✓", moves.size()]];
}

@end

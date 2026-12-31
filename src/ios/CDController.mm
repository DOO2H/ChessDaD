#import "CDController.h"
#import "CDPaths.h"
#import "CDScopeGuard.h"
#import "CDConfig.h"
#import "CDBoardCapture.h"
#import "CDOverlayWindow.h"

#include "../core/CDChessEngineCore.hpp"
#include "../core/CDBoardRecognizer.hpp"
#include "../core/CDExplainer.hpp"
#include "../core/CDStockfishWrapper.hpp"

#include <notify.h>
#include <atomic>
#include <memory>

using namespace chessdad;

@interface CDController () <CDOverlayActionDelegate> {
    std::unique_ptr<StockfishWrapper> _engine;
    CalibrationData                   _calibration;
    ChessBoard                        _currentBoard;
    std::optional<ChessBoard>         _boardBeforeOpp;
    std::optional<Move>               _lastOppMove;
    AnalysisResult                    _lastAnalysis;
    RGBImage                          _lastSnapshot;
    BoardRect                         _lastBoardRect;
    std::atomic<uint64_t>             _analysisSeq;
    int                               _selectedFromSq;
    int                               _lastHoveredToSq;
    BOOL                              _hasValidBoard;
}
@property (nonatomic, strong) CDOverlayWindow *overlay;
@property (nonatomic, strong) dispatch_queue_t visionQueue;
@property (nonatomic, strong) dispatch_queue_t engineQueue;
@property (nonatomic, strong) NSTimer *pollTimer;
@property (nonatomic, assign) BOOL started;
@property (nonatomic, assign) BOOL capturePending;
@property (nonatomic, assign) NSTimeInterval lastLayerTriggerTime;
@end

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
        _visionQueue = dispatch_queue_create("com.doo2h.chessdad.vision", DISPATCH_QUEUE_SERIAL);
        _engineQueue = dispatch_queue_create("com.doo2h.chessdad.engine", DISPATCH_QUEUE_SERIAL);
        _currentBoard = ChessBoard::startPosition();
        _analysisSeq.store(0);
        _selectedFromSq = -1;
        _lastHoveredToSq = -1;
        _hasValidBoard = NO;
    }
    return self;
}

- (void)startIfAllowed {
    if (self.started) return;
    if ([CDScopeGuard isCurrentProcessBlocked]) return;
    self.started = YES;

    // Load saved calibration for this bundle
    [self loadCalibration];

    // Initialize Stockfish 19 + full NNUE off the main thread
    dispatch_async(self.engineQueue, ^{
        self->_engine = std::make_unique<StockfishWrapper>();
        NSString *nnue = [CDPaths nnueNetworkPath];
        self->_engine->initialize(nnue.UTF8String);
    });

    // Attach passthrough overlay window on main thread
    dispatch_async(dispatch_get_main_queue(), ^{
        [self attachOverlayWindow];
        [self registerDarwinNotifications];
        [self startHeartbeatTimer];
    });
}

- (void)attachOverlayWindow {
    if (self.overlay) return;
    UIWindow *host = [CDBoardCapture findHostGameWindow];
    UIWindowScene *scene = host ? host.windowScene : nil;
    self.overlay = [[CDOverlayWindow alloc] initWithWindowScene:scene];
    self.overlay.actionDelegate = self;
    self.overlay.hidden = NO;
    [self.overlay applyConfig:[CDConfig sharedConfig]];
}

- (void)registerDarwinNotifications {
    int token1 = 0;
    notify_register_dispatch("com.doo2h.chessdad/prefsChanged", &token1, dispatch_get_main_queue(), ^(int t) {
        [[CDConfig sharedConfig] reload];
        [self.overlay applyConfig:[CDConfig sharedConfig]];
        [self triggerAnalysisForCurrentBoard];
    });
    int token2 = 0;
    notify_register_dispatch("com.doo2h.chessdad/recalibrate", &token2, dispatch_get_main_queue(), ^(int t) {
        [self overlayDidRequestCalibrate];
    });
}

- (void)startHeartbeatTimer {
    [self.pollTimer invalidate];
    // Light 450ms fallback poll; primary updates are triggered immediately by touch-end & CALayer hooks
    self.pollTimer = [NSTimer scheduledTimerWithTimeInterval:0.45
                                                      target:self
                                                    selector:@selector(performCaptureCycle)
                                                    userInfo:nil
                                                     repeats:YES];
}

#pragma mark - Calibration Persistence

- (void)loadCalibration {
    NSString *bid = NSBundle.mainBundle.bundleIdentifier ?: @"default";
    NSString *path = [CDPaths calibrationPathForBundle:bid];
    NSString *blob = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
    if (blob.length > 0) {
        _calibration.deserialize(blob.UTF8String);
    }
}

- (void)saveCalibration {
    NSString *bid = NSBundle.mainBundle.bundleIdentifier ?: @"default";
    NSString *path = [CDPaths calibrationPathForBundle:bid];
    NSString *dir = [path stringByDeletingLastPathComponent];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    std::string blob = _calibration.serialize();
    NSString *str = [NSString stringWithUTF8String:blob.c_str()];
    [str writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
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
    if (self.capturePending) return;
    self.capturePending = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        self.capturePending = NO;
        [self performCaptureCycle];
    });
}

- (void)performCaptureCycle {
    CDConfig *cfg = [CDConfig sharedConfig];
    if (!cfg.enabled) {
        [self.overlay clearBoardOverlay];
        return;
    }
    UIWindow *host = [CDBoardCapture findHostGameWindow];
    if (!host) return;
    if (!self.overlay) [self attachOverlayWindow];

    // Hard scope check: pause automatically if an in-app online/PvP screen is visible
    if ([CDScopeGuard isOnlinePvPModeVisibleInWindow:host]) {
        [self.overlay clearBoardOverlay];
        return;
    }

    CGRect viewBoardFrame = [CDBoardCapture findBoardFrameInViewHierarchy:host];
    RGBImage snap = [CDBoardCapture captureWindowRGB:host];
    if (!snap.valid()) return;

    dispatch_async(self.visionQueue, ^{
        BoardRect rect;
        if (!CGRectIsEmpty(viewBoardFrame) && viewBoardFrame.size.width >= 120.0) {
            rect.x = (int)round(viewBoardFrame.origin.x);
            rect.y = (int)round(viewBoardFrame.origin.y);
            rect.size = (int)round(MIN(viewBoardFrame.size.width, viewBoardFrame.size.height));
        } else {
            rect = BoardRecognizer::detectBoardRect(snap);
        }
        if (!rect.valid()) return;

        self->_lastBoardRect = rect;
        dispatch_async(dispatch_get_main_queue(), ^{
            self.overlay.boardFrame = CGRectMake(rect.x, rect.y, rect.size, rect.size);
        });

        // Skip recognition if frame hasn't meaningfully changed
        if (self->_lastSnapshot.valid() && self->_hasValidBoard) {
            float diff = BoardRecognizer::boardDiffScore(self->_lastSnapshot, snap, rect);
            if (diff < 0.010f) return;
        }
        self->_lastSnapshot = snap;

        if (!self->_calibration.calibrated) {
            // Auto-calibrate silently if board looks like start position on first run
            self->_calibration = BoardRecognizer::calibrateFromStartPosition(snap, rect, cfg.whiteAtBottom);
            if (self->_calibration.calibrated) {
                [self saveCalibration];
                self->_currentBoard = ChessBoard::startPosition();
                self->_hasValidBoard = YES;
                [self triggerAnalysisForCurrentBoard];
            }
            return;
        }

        self->_calibration.whiteAtBottom = cfg.whiteAtBottom;
        RecognitionOutput rec = BoardRecognizer::recognizeBoard(snap, rect, self->_calibration);
        if (!rec.ok) return;

        // Check if board was reset to starting position
        ChessBoard startPos = ChessBoard::startPosition();
        int startMatch = 0;
        for (int sq = 0; sq < 64; ++sq) {
            if (rec.squares[sq] == startPos.squares[sq]) startMatch++;
        }
        if (startMatch >= 63) {
            if (!self->_hasValidBoard || self->_currentBoard.fullmove > 1 || self->_currentBoard.sideToMove != Color::White) {
                self->_currentBoard = startPos;
                self->_boardBeforeOpp.reset();
                self->_lastOppMove.reset();
                self->_hasValidBoard = YES;
                if (self->_engine) self->_engine->newGame();
                [self triggerAnalysisForCurrentBoard];
            }
            return;
        }

        // Automatic turn detection via 1-ply / 2-ply legal move diff!
        auto diffMatch = self->_currentBoard.inferMovesFromObservedGrid(rec.squares, 62);
        if (!diffMatch.moves.empty()) {
            ChessBoard prev = self->_currentBoard;
            Move lastMv{};
            for (const auto& m : diffMatch.moves) {
                prev = self->_currentBoard;
                self->_currentBoard = self->_currentBoard.applyMove(m);
                lastMv = m;
            }

            // Post-move blunder check if the user just moved and missed a warning
            Color userColor = cfg.whiteAtBottom ? Color::White : Color::Black;
            if (prev.sideToMove == userColor && cfg.blunderSensitivity != CDBlunderSensitivityOff && !self->_lastAnalysis.lines.empty()) {
                [self checkPostMoveBlunder:prev playedMove:lastMv];
            } else {
                // Opponent just moved -> store for threat explanation & clear old blunder banner
                self->_boardBeforeOpp = prev;
                self->_lastOppMove = lastMv;
                dispatch_async(dispatch_get_main_queue(), ^{
                    [self.overlay hideBlunderWarning];
                });
            }

            self->_hasValidBoard = YES;
            [self triggerAnalysisForCurrentBoard];
        }
    });
}

#pragma mark - Stockfish 19 Analysis

- (void)triggerAnalysisForCurrentBoard {
    CDConfig *cfg = [CDConfig sharedConfig];
    if (!cfg.enabled || !self->_engine || !self->_engine->isInitialized()) return;

    uint64_t seq = ++_analysisSeq;
    ChessBoard boardSnap = _currentBoard;
    std::string fen = boardSnap.toFEN();
    auto oppBefore = _boardBeforeOpp;
    auto oppMove   = _lastOppMove;
    EngineConfig eCfg = [cfg toEngineConfigApplyingThermalCap:YES];

    _engine->stop();
    dispatch_async(self.engineQueue, ^{
        if (self->_analysisSeq.load() != seq) return;
        AnalysisResult res = self->_engine->analyzePosition(fen, eCfg, ^(const AnalysisResult& prog) {
            if (self->_analysisSeq.load() != seq) return;
            MoveExplanation exp = MoveExplainer::explainMove(boardSnap, prog, oppBefore, oppMove);
            dispatch_async(dispatch_get_main_queue(), ^{
                [self.overlay updateAnalysis:prog board:boardSnap explanation:exp config:cfg];
            });
        });

        if (self->_analysisSeq.load() != seq) return;
        self->_lastAnalysis = res;
        MoveExplanation finalExp = MoveExplainer::explainMove(boardSnap, res, oppBefore, oppMove);
        dispatch_async(dispatch_get_main_queue(), ^{
            [self.overlay updateAnalysis:res board:boardSnap explanation:finalExp config:cfg];
        });
    });
}

#pragma mark - Pre-Move & Post-Move Blunder Warning

- (void)handleTouchBeganAtPoint:(CGPoint)pt {
    CDConfig *cfg = [CDConfig sharedConfig];
    if (!self.started || !cfg.enabled || CGRectIsEmpty(self.overlay.boardFrame)) return;

    int sq = [CDBoardCapture squareForPoint:pt inBoardFrame:self.overlay.boardFrame whiteAtBottom:cfg.whiteAtBottom];
    if (sq < 0) return;

    Color userColor = cfg.whiteAtBottom ? Color::White : Color::Black;
    Piece p = _currentBoard.at(sq);
    if (pieceColor(p) == userColor && _currentBoard.sideToMove == userColor) {
        _selectedFromSq = sq;
        _lastHoveredToSq = -1;
    } else if (_selectedFromSq >= 0 && _currentBoard.sideToMove == userColor) {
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
    if (!self.started) return;
    [self scheduleDebouncedCapture:0.14];
    _lastHoveredToSq = -1;
}

- (void)evaluatePreMoveCandidateFrom:(int)fromSq to:(int)toSq {
    CDConfig *cfg = [CDConfig sharedConfig];
    if (cfg.blunderSensitivity == CDBlunderSensitivityOff || _lastAnalysis.lines.empty()) return;

    ChessBoard b = _currentBoard;
    std::string uci = squareToStr(fromSq) + squareToStr(toSq);
    auto maybeMv = b.parseUCI(uci);
    if (!maybeMv) {
        maybeMv = b.parseUCI(uci + "q");
        if (!maybeMv) return;
    }

    Move cand = *maybeMv;
    PVLine bestLine = _lastAnalysis.lines[0];

    // Fast path: if candidate is already in cached MultiPV top-3, evaluate immediately!
    for (const auto& l : _lastAnalysis.lines) {
        if (l.bestMove() == cand.toUCI()) {
            BlunderWarning w = MoveExplainer::classifyBlunder(b, cand, bestLine, l, [cfg toBlunderThresholds]);
            dispatch_async(dispatch_get_main_queue(), ^{
                [self.overlay showBlunderWarning:w config:cfg];
            });
            return;
        }
    }

    // Slow path: run fast Stockfish searchmoves (150ms) off main thread
    std::string fen = b.toFEN();
    std::string candUCI = cand.toUCI();
    BlunderThresholds thresh = [cfg toBlunderThresholds];
    dispatch_async(self.engineQueue, ^{
        if (!self->_engine || !self->_engine->isInitialized()) return;
        auto candLine = self->_engine->evaluateCandidateMove(fen, candUCI, 150);
        if (!candLine) return;
        BlunderWarning w = MoveExplainer::classifyBlunder(b, cand, bestLine, *candLine, thresh);
        dispatch_async(dispatch_get_main_queue(), ^{
            [self.overlay showBlunderWarning:w config:cfg];
        });
    });
}

- (void)checkPostMoveBlunder:(const ChessBoard &)boardBefore playedMove:(const Move &)played {
    CDConfig *cfg = [CDConfig sharedConfig];
    if (_lastAnalysis.lines.empty()) return;
    PVLine bestLine = _lastAnalysis.lines[0];
    if (played.toUCI() == bestLine.bestMove()) return;

    std::string fen = boardBefore.toFEN();
    std::string uci = played.toUCI();
    BlunderThresholds thresh = [cfg toBlunderThresholds];
    ChessBoard bCopy = boardBefore;
    Move mCopy = played;
    dispatch_async(self.engineQueue, ^{
        if (!self->_engine || !self->_engine->isInitialized()) return;
        auto candLine = self->_engine->evaluateCandidateMove(fen, uci, 160);
        if (!candLine) return;
        BlunderWarning w = MoveExplainer::classifyBlunder(bCopy, mCopy, bestLine, *candLine, thresh);
        if (w.severity != BlunderSeverity::None) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [self.overlay showBlunderWarning:w config:cfg];
            });
        }
    });
}

#pragma mark - CDOverlayActionDelegate

- (void)overlayDidChangeConfig:(CDConfig *)config {
    [self triggerAnalysisForCurrentBoard];
}

- (void)overlayDidToggleOrientation:(BOOL)whiteAtBottom {
    _calibration.whiteAtBottom = whiteAtBottom;
    [self saveCalibration];
    [self triggerAnalysisForCurrentBoard];
}

- (void)overlayDidRequestCalibrate {
    UIWindow *host = [CDBoardCapture findHostGameWindow];
    if (!host) return;
    CDConfig *cfg = [CDConfig sharedConfig];
    CGRect vFrame = [CDBoardCapture findBoardFrameInViewHierarchy:host];
    RGBImage snap = [CDBoardCapture captureWindowRGB:host];
    dispatch_async(self.visionQueue, ^{
        BoardRect rect = (!CGRectIsEmpty(vFrame) && vFrame.size.width >= 120.0)
            ? BoardRect{(int)round(vFrame.origin.x), (int)round(vFrame.origin.y), (int)round(MIN(vFrame.size.width, vFrame.size.height))}
            : BoardRecognizer::detectBoardRect(snap);
        if (!rect.valid()) return;
        self->_calibration = BoardRecognizer::calibrateFromStartPosition(snap, rect, cfg.whiteAtBottom);
        if (self->_calibration.calibrated) {
            [self saveCalibration];
            self->_currentBoard = ChessBoard::startPosition();
            self->_hasValidBoard = YES;
            if (self->_engine) self->_engine->newGame();
            dispatch_async(dispatch_get_main_queue(), ^{
                BOOL ar = (cfg.language == 0);
                [self.overlay showStatusToast:ar ? @"تمت المعايرة بنجاح ✓" : @"Calibration saved ✓"];
            });
            [self triggerAnalysisForCurrentBoard];
        }
    });
}

- (void)overlayDidRequestResync {
    _lastSnapshot = RGBImage{};
    _hasValidBoard = NO;
    [self performCaptureCycle];
    BOOL ar = ([CDConfig sharedConfig].language == 0);
    [self.overlay showStatusToast:ar ? @"جاري إعادة مزامنة الرقعة..." : @"Re-syncing board..."];
}

@end

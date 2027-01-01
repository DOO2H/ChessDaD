#import "CDOverlayWindow.h"
#import <QuartzCore/QuartzCore.h>
#include <cmath>

using namespace chessdad;

#pragma mark - Board Graphics Overlay View (Passthrough)

@interface CDBoardGraphicsView : UIView {
@public
    AnalysisResult  _analysis;
    ChessBoard      _board;
    BOOL            _hasAnalysis;
}
@property (nonatomic, assign) CGRect boardFrame;
@property (nonatomic, strong) CDConfig *config;
@end

@implementation CDBoardGraphicsView

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = [UIColor clearColor];
        self.userInteractionEnabled = NO;
        _hasAnalysis = NO;
    }
    return self;
}

- (CGRect)rectForSquare:(int)sq {
    BOOL wab = self.config ? self.config.whiteAtBottom : YES;
    int f = squareFile(sq), r = squareRank(sq);
    int col = wab ? f : (7 - f);
    int row = wab ? (7 - r) : r;
    CGFloat sqW = self.boardFrame.size.width / 8.0;
    CGFloat sqH = self.boardFrame.size.height / 8.0;
    return CGRectMake(self.boardFrame.origin.x + col * sqW,
                      self.boardFrame.origin.y + row * sqH,
                      sqW, sqH);
}

- (CGPoint)centerForSquare:(int)sq {
    CGRect r = [self rectForSquare:sq];
    return CGPointMake(CGRectGetMidX(r), CGRectGetMidY(r));
}

- (UIColor *)colorForRank:(int)rank alpha:(CGFloat)alpha {
    CDThemeStyle th = self.config ? self.config.theme : CDThemeStyleMidnight;
    if (rank == 1) {
        if (th == CDThemeStyleRoyal)   return [UIColor colorWithRed:0.96 green:0.78 blue:0.22 alpha:alpha]; // Gold
        if (th == CDThemeStyleEmerald) return [UIColor colorWithRed:0.16 green:0.92 blue:0.56 alpha:alpha]; // Emerald
        return [UIColor colorWithRed:0.18 green:0.84 blue:0.65 alpha:alpha]; // Midnight Cyan-Emerald
    } else if (rank == 2) {
        return [UIColor colorWithRed:0.30 green:0.70 blue:0.98 alpha:alpha]; // Sky Blue
    }
    return [UIColor colorWithRed:0.72 green:0.56 blue:0.98 alpha:alpha]; // Soft Violet
}

- (void)drawArrowheadAt:(CGPoint)tip angle:(CGFloat)angle headLen:(CGFloat)headLen color:(UIColor *)color ctx:(CGContextRef)ctx {
    CGPoint p1 = CGPointMake(tip.x - headLen * cos(angle - 0.48), tip.y - headLen * sin(angle - 0.48));
    CGPoint p2 = CGPointMake(tip.x - headLen * cos(angle + 0.48), tip.y - headLen * sin(angle + 0.48));
    CGContextSaveGState(ctx);
    CGContextSetFillColorWithColor(ctx, color.CGColor);
    CGContextBeginPath(ctx);
    CGContextMoveToPoint(ctx, tip.x, tip.y);
    CGContextAddLineToPoint(ctx, p1.x, p1.y);
    CGContextAddLineToPoint(ctx, p2.x, p2.y);
    CGContextClosePath(ctx);
    CGContextFillPath(ctx);
    CGContextRestoreGState(ctx);
}

- (void)drawMove:(const Move &)mv onBoard:(const ChessBoard &)board rank:(int)rank isPVPreview:(BOOL)isPV ctx:(CGContextRef)ctx {
    CGFloat baseAlpha = isPV ? 0.34 : (rank == 1 ? 0.92 : (rank == 2 ? 0.60 : 0.40));
    UIColor *strokeCol = [self colorForRank:rank alpha:baseAlpha];
    CGFloat sqSize = self.boardFrame.size.width / 8.0;
    CDArrowStyle style = self.config ? self.config.arrowStyle : CDArrowStyleClassic;

    CGRect fromRect = [self rectForSquare:mv.from];
    CGRect toRect   = [self rectForSquare:mv.to];

    // 1. Highlight FROM and TO squares with distinct fills & borders (for main MultiPV suggestions)
    if (!isPV) {
        CGFloat fromFillAlpha = (rank == 1 ? 0.22 : (rank == 2 ? 0.13 : 0.08));
        CGFloat toFillAlpha   = (rank == 1 ? 0.30 : (rank == 2 ? 0.18 : 0.11));

        // FROM square: soft fill + dashed/thin outline
        CGContextSaveGState(ctx);
        CGContextSetFillColorWithColor(ctx, [self colorForRank:rank alpha:fromFillAlpha].CGColor);
        CGContextFillRect(ctx, CGRectInset(fromRect, 1.0, 1.0));
        CGContextSetStrokeColorWithColor(ctx, [self colorForRank:rank alpha:baseAlpha * 0.78].CGColor);
        CGContextSetLineWidth(ctx, rank == 1 ? 2.2 : 1.4);
        CGContextStrokeRect(ctx, CGRectInset(fromRect, 2.0, 2.0));
        CGContextRestoreGState(ctx);

        // TO (destination) square: stronger fill + bold rounded border ring
        CGContextSaveGState(ctx);
        CGContextSetFillColorWithColor(ctx, [self colorForRank:rank alpha:toFillAlpha].CGColor);
        CGContextFillRect(ctx, CGRectInset(toRect, 1.0, 1.0));
        CGContextSetStrokeColorWithColor(ctx, strokeCol.CGColor);
        CGContextSetLineWidth(ctx, rank == 1 ? 3.2 : 2.0);
        CGContextStrokeRect(ctx, CGRectInset(toRect, 2.0, 2.0));
        CGContextRestoreGState(ctx);
    }

    // 2. Trace piece path (Knights = L-shaped elbow; Sliders = straight + path dots; Castling = King + Rook)
    Piece moving = board.at(mv.from);
    PieceType pt = pieceType(moving);
    CGPoint pFrom = [self centerForSquare:mv.from];
    CGPoint pTo   = [self centerForSquare:mv.to];

    CGFloat lineWidth = isPV ? (sqSize * 0.09) : (rank == 1 ? sqSize * (style == CDArrowStyleMinimal ? 0.12 : 0.18) : sqSize * 0.12);
    CGFloat headLen   = isPV ? (sqSize * 0.28) : (rank == 1 ? sqSize * 0.40 : sqSize * 0.30);

    CGContextSaveGState(ctx);
    if (style == CDArrowStyleNeon && rank == 1 && !isPV) {
        CGContextSetShadowWithColor(ctx, CGSizeZero, 8.0, strokeCol.CGColor);
    }
    CGContextSetStrokeColorWithColor(ctx, strokeCol.CGColor);
    CGContextSetLineWidth(ctx, lineWidth);
    CGContextSetLineCap(ctx, kCGLineCapRound);
    CGContextSetLineJoin(ctx, kCGLineJoinRound);
    if (isPV) {
        CGFloat dash[] = {6.0, 5.0};
        CGContextSetLineDash(ctx, 0, dash, 2);
    }

    if (pt == PieceType::Knight) {
        // L-shaped path: travel the 2-square leg first, then the 1-square leg
        int df = squareFile(mv.to) - squareFile(mv.from);
        int elbowSq = (abs(df) == 2) ? makeSquare(squareFile(mv.to), squareRank(mv.from))
                                     : makeSquare(squareFile(mv.from), squareRank(mv.to));
        CGPoint pElbow = [self centerForSquare:elbowSq];

        CGFloat angle = atan2(pTo.y - pElbow.y, pTo.x - pElbow.x);
        CGPoint pEnd  = CGPointMake(pTo.x - headLen * 0.65 * cos(angle), pTo.y - headLen * 0.65 * sin(angle));

        CGContextBeginPath(ctx);
        CGContextMoveToPoint(ctx, pFrom.x, pFrom.y);
        CGContextAddLineToPoint(ctx, pElbow.x, pElbow.y);
        CGContextAddLineToPoint(ctx, pEnd.x, pEnd.y);
        CGContextStrokePath(ctx);
        CGContextRestoreGState(ctx);

        [self drawArrowheadAt:pTo angle:angle headLen:headLen color:strokeCol ctx:ctx];
    } else {
        // Straight line (Sliders, Pawns, Kings)
        CGFloat angle = atan2(pTo.y - pFrom.y, pTo.x - pFrom.x);
        CGPoint pEnd  = CGPointMake(pTo.x - headLen * 0.65 * cos(angle), pTo.y - headLen * 0.65 * sin(angle));

        // Subtle path dots for sliding pieces (B/R/Q)
        if (!isPV && (pt == PieceType::Bishop || pt == PieceType::Rook || pt == PieceType::Queen)) {
            auto path = ChessBoard::sliderPath(mv.from, mv.to, pt);
            for (int psq : path) {
                CGPoint pc = [self centerForSquare:psq];
                CGFloat dotR = sqSize * (rank == 1 ? 0.14 : 0.09);
                CGContextSetFillColorWithColor(ctx, [self colorForRank:rank alpha:baseAlpha * 0.35].CGColor);
                CGContextFillEllipseInRect(ctx, CGRectMake(pc.x - dotR, pc.y - dotR, dotR * 2, dotR * 2));
            }
        }

        CGContextBeginPath(ctx);
        CGContextMoveToPoint(ctx, pFrom.x, pFrom.y);
        CGContextAddLineToPoint(ctx, pEnd.x, pEnd.y);
        CGContextStrokePath(ctx);
        CGContextRestoreGState(ctx);

        [self drawArrowheadAt:pTo angle:angle headLen:headLen color:strokeCol ctx:ctx];

        // Castling: also highlight & draw the Rook's path!
        if (!isPV && pt == PieceType::King && abs(squareFile(mv.to) - squareFile(mv.from)) == 2) {
            int r = squareRank(mv.from);
            int rookFrom = (squareFile(mv.to) == 6) ? makeSquare(7, r) : makeSquare(0, r);
            int rookTo   = (squareFile(mv.to) == 6) ? makeSquare(5, r) : makeSquare(3, r);
            CGPoint rf = [self centerForSquare:rookFrom];
            CGPoint rt = [self centerForSquare:rookTo];
            CGFloat rAng = atan2(rt.y - rf.y, rt.x - rf.x);
            UIColor *rookCol = [self colorForRank:rank alpha:baseAlpha * 0.72];
            CGContextSaveGState(ctx);
            CGContextSetStrokeColorWithColor(ctx, rookCol.CGColor);
            CGContextSetLineWidth(ctx, lineWidth * 0.72);
            CGContextSetLineCap(ctx, kCGLineCapRound);
            CGContextMoveToPoint(ctx, rf.x, rf.y);
            CGContextAddLineToPoint(ctx, rt.x - headLen * 0.5 * cos(rAng), rt.y - headLen * 0.5 * sin(rAng));
            CGContextStrokePath(ctx);
            CGContextRestoreGState(ctx);
            [self drawArrowheadAt:rt angle:rAng headLen:headLen * 0.75 color:rookCol ctx:ctx];
        }
    }
}

- (void)drawEvalBar:(CGContextRef)ctx {
    if (!self.config || !self.config.showEvalBar || _analysis.lines.empty()) return;
    const PVLine &top = _analysis.lines[0];
    // Convert score to White perspective
    int cpWhite = (_board.sideToMove == Color::White) ? top.normalizedCp() : -top.normalizedCp();
    CGFloat winProbWhite = 1.0 / (1.0 + exp(-cpWhite / 350.0));
    winProbWhite = MAX(0.04, MIN(0.96, winProbWhite));

    CGFloat barW = 8.0;
    CGFloat barX = MAX(2.0, self.boardFrame.origin.x - barW - 4.0);
    CGRect barRect = CGRectMake(barX, self.boardFrame.origin.y, barW, self.boardFrame.size.height);

    // Black background
    UIBezierPath *bg = [UIBezierPath bezierPathWithRoundedRect:barRect cornerRadius:4.0];
    [[UIColor colorWithWhite:0.12 alpha:0.90] setFill];
    [bg fill];

    // White advantage fill (from bottom if whiteAtBottom, else from top)
    CGFloat wH = barRect.size.height * winProbWhite;
    CGRect wRect = self.config.whiteAtBottom
        ? CGRectMake(barRect.origin.x, CGRectGetMaxY(barRect) - wH, barW, wH)
        : CGRectMake(barRect.origin.x, barRect.origin.y, barW, wH);
    UIBezierPath *wf = [UIBezierPath bezierPathWithRoundedRect:wRect cornerRadius:3.0];
    [[UIColor colorWithWhite:0.95 alpha:0.95] setFill];
    [wf fill];
}

- (void)drawRect:(CGRect)rect {
    if (!_hasAnalysis || CGRectIsEmpty(self.boardFrame) || !self.config.enabled) return;
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (!ctx) return;

    [self drawEvalBar:ctx];

    // Draw MultiPV lines in reverse order (3 -> 2 -> 1) so best move #1 sits crispest on top
    int maxLines = (int)MIN((NSInteger)_analysis.lines.size(), MAX(1, self.config.multiPV));
    for (int i = maxLines - 1; i >= 0; --i) {
        const PVLine &line = _analysis.lines[i];
        if (line.uciMoves.empty()) continue;
        auto mv = _board.parseUCI(line.uciMoves[0]);
        if (!mv) continue;
        [self drawMove:*mv onBoard:_board rank:(i + 1) isPVPreview:NO ctx:ctx];
    }

    // Optional PV preview: next 2 plies of best line as faded dashed arrows
    if (self.config.showPVPreview && !_analysis.lines.empty() && _analysis.lines[0].uciMoves.size() >= 2) {
        ChessBoard sim = _board;
        auto m0 = sim.parseUCI(_analysis.lines[0].uciMoves[0]);
        if (m0) {
            sim = sim.applyMove(*m0);
            for (size_t k = 1; k < _analysis.lines[0].uciMoves.size() && k <= 2; ++k) {
                auto mk = sim.parseUCI(_analysis.lines[0].uciMoves[k]);
                if (!mk) break;
                [self drawMove:*mk onBoard:sim rank:2 isPVPreview:YES ctx:ctx];
                sim = sim.applyMove(*mk);
            }
        }
    }
}

@end

#pragma mark - CDOverlayWindow

@interface CDOverlayWindow ()
@property (nonatomic, strong) CDBoardGraphicsView *boardView;
@property (nonatomic, strong) UIButton *floatingButton;
@property (nonatomic, strong) UIVisualEffectView *menuCard;
@property (nonatomic, strong) UIVisualEffectView *explainPanel;
@property (nonatomic, strong) UILabel *explainHeaderLabel;
@property (nonatomic, strong) UILabel *explainBodyLabel;
@property (nonatomic, assign) BOOL explainCollapsed;
@property (nonatomic, assign) BOOL menuDismissing;
@property (nonatomic, strong) UIView *blunderBanner;
@property (nonatomic, strong) UILabel *blunderLabel;
@property (nonatomic, strong) UILabel *toastLabel;
@property (nonatomic, strong) CDConfig *currentConfig;
// Live menu controls
@property (nonatomic, strong) UISwitch *enableSwitch;
@property (nonatomic, strong) UISegmentedControl *presetSeg;
@property (nonatomic, strong) UISlider *eloSlider;
@property (nonatomic, strong) UILabel *eloValueLabel;
@property (nonatomic, strong) UISegmentedControl *multiPVSeg;
@property (nonatomic, strong) UISegmentedControl *blunderSeg;
@property (nonatomic, strong) UISwitch *explainSwitch;
@property (nonatomic, strong) UISwitch *pvPreviewSwitch;
@property (nonatomic, strong) UISegmentedControl *arrowStyleSeg;
@end

@implementation CDOverlayWindow

- (BOOL)canBecomeKeyWindow {
    // Never steal key window or first responder from the host application.
    return NO;
}

- (instancetype)initWithWindowScene:(nullable UIWindowScene *)scene {
    CGRect bounds = scene ? scene.coordinateSpace.bounds : UIScreen.mainScreen.bounds;
    if (scene) {
        self = [super initWithWindowScene:scene];
    } else {
        self = [super initWithFrame:bounds];
    }
    if (self) {
        self.frame = bounds;
        self.windowLevel = UIWindowLevelAlert - 1.0;
        self.backgroundColor = [UIColor clearColor];
        self.opaque = NO;
        self.rootViewController = [[UIViewController alloc] init];
        self.rootViewController.view.backgroundColor = [UIColor clearColor];
        self.currentConfig = [CDConfig sharedConfig];
        self.explainCollapsed = NO;

        [self setupBoardView];
        [self setupExplanationPanel];
        [self setupBlunderBanner];
        [self setupToastLabel];
        [self setupFloatingButton];
        [self setupLiveMenuCard];
        [self applyConfig:self.currentConfig];
    }
    return self;
}

// Strict touch passthrough: only intercept touches on interactive overlay controls!
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    @try {
        if (self.hidden || !self.currentConfig || !self.currentConfig.enabled) {
            return nil;
        }
        if (self.menuCard && !self.menuCard.hidden) {
            CGPoint p = [self convertPoint:point toView:self.menuCard];
            if ([self.menuCard pointInside:p withEvent:event]) {
                return [self.menuCard hitTest:p withEvent:event];
            }
            if (!self.menuDismissing) {
                self.menuDismissing = YES;
                [self toggleMenu:nil];
            }
            return nil;
        }
        if (self.floatingButton && !self.floatingButton.hidden) {
            CGPoint p = [self convertPoint:point toView:self.floatingButton];
            if ([self.floatingButton pointInside:p withEvent:event]) {
                return self.floatingButton;
            }
        }
        if (self.explainPanel && !self.explainPanel.hidden && self.explainPanel.alpha > 0.1) {
            CGPoint p = [self convertPoint:point toView:self.explainPanel];
            if ([self.explainPanel pointInside:p withEvent:event]) {
                return [self.explainPanel hitTest:p withEvent:event];
            }
        }
    } @catch (NSException *e) {
        NSLog(@"[ChessDaD] hitTest exception guarded: %@", e);
    }
    return nil; // Pass straight through to the chess app!
}

- (void)setupBoardView {
    self.boardView = [[CDBoardGraphicsView alloc] initWithFrame:self.bounds];
    self.boardView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.rootViewController.view addSubview:self.boardView];
}

- (void)setupFloatingButton {
    CGFloat sz = 46.0;
    CGFloat x = (self.currentConfig.floatingButtonX >= 0) ? self.currentConfig.floatingButtonX : (self.bounds.size.width - sz - 10.0);
    CGFloat y = (self.currentConfig.floatingButtonY >= 0) ? self.currentConfig.floatingButtonY : 92.0;

    self.floatingButton = [UIButton buttonWithType:UIButtonTypeCustom];
    self.floatingButton.frame = CGRectMake(x, y, sz, sz);
    self.floatingButton.layer.cornerRadius = sz / 2.0;
    self.floatingButton.backgroundColor = [UIColor colorWithRed:0.09 green:0.11 blue:0.16 alpha:0.90];
    self.floatingButton.layer.borderWidth = 1.6;
    self.floatingButton.layer.borderColor = [UIColor colorWithRed:0.18 green:0.84 blue:0.65 alpha:0.95].CGColor;
    self.floatingButton.layer.shadowColor = [UIColor blackColor].CGColor;
    self.floatingButton.layer.shadowOpacity = 0.45;
    self.floatingButton.layer.shadowRadius = 6.0;
    self.floatingButton.layer.shadowOffset = CGSizeMake(0, 2);
    self.floatingButton.alpha = 0.48; // Semi-transparent when idle
    [self.floatingButton setTitle:@"♞" forState:UIControlStateNormal];
    self.floatingButton.titleLabel.font = [UIFont systemFontOfSize:24.0 weight:UIFontWeightBold];
    [self.floatingButton setTitleColor:[UIColor colorWithRed:0.18 green:0.84 blue:0.65 alpha:1.0] forState:UIControlStateNormal];

    [self.floatingButton addTarget:self action:@selector(toggleMenu:) forControlEvents:UIControlEventTouchUpInside];
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleButtonPan:)];
    [self.floatingButton addGestureRecognizer:pan];
    [self.rootViewController.view addSubview:self.floatingButton];
}

- (void)handleButtonPan:(UIPanGestureRecognizer *)pan {
    @try {
    if (!self.currentConfig || !self.currentConfig.enabled) return;
    CGPoint tr = [pan translationInView:self.rootViewController.view];
    [pan setTranslation:CGPointZero inView:self.rootViewController.view];

    if (pan.state == UIGestureRecognizerStateBegan) {
        [UIView animateWithDuration:0.15 animations:^{ self.floatingButton.alpha = 0.96; }];
    }
    CGPoint c = self.floatingButton.center;
    c.x += tr.x;
    c.y += tr.y;
    CGFloat half = self.floatingButton.bounds.size.width / 2.0;
    c.x = MAX(half + 6.0, MIN(self.bounds.size.width - half - 6.0, c.x));
    c.y = MAX(half + 50.0, MIN(self.bounds.size.height - half - 38.0, c.y));
    self.floatingButton.center = c;

    if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled) {
        // Snap to nearest horizontal edge & auto-avoid the board rect
        CGFloat snapX = (c.x < self.bounds.size.width / 2.0) ? (half + 8.0) : (self.bounds.size.width - half - 8.0);
        CGFloat snapY = c.y;
        if (!CGRectIsEmpty(self.boardFrame)) {
            CGRect expandedBoard = CGRectInset(self.boardFrame, -6.0, -6.0);
            if (CGRectContainsPoint(expandedBoard, CGPointMake(snapX, snapY))) {
                CGFloat aboveY = CGRectGetMinY(self.boardFrame) - half - 10.0;
                CGFloat belowY = CGRectGetMaxY(self.boardFrame) + half + 10.0;
                snapY = (fabs(snapY - aboveY) < fabs(snapY - belowY) && aboveY > 56.0) ? aboveY : MIN(belowY, self.bounds.size.height - half - 38.0);
            }
        }
        [UIView animateWithDuration:0.25 delay:0 usingSpringWithDamping:0.78 initialSpringVelocity:0.4 options:0 animations:^{
            self.floatingButton.center = CGPointMake(snapX, snapY);
            self.floatingButton.alpha = 0.48;
        } completion:^(BOOL finished) {
            @try {
                if (self.currentConfig) {
                    self.currentConfig.floatingButtonX = self.floatingButton.frame.origin.x;
                    self.currentConfig.floatingButtonY = self.floatingButton.frame.origin.y;
                    [self.currentConfig save];
                }
            } @catch (NSException *e) {
                NSLog(@"[ChessDaD] pan save exception guarded: %@", e);
            }
        }];
    }
    } @catch (NSException *e) {
        NSLog(@"[ChessDaD] handleButtonPan exception guarded: %@", e);
    }
}

- (void)setupExplanationPanel {
    UIBlurEffect *blur = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark];
    self.explainPanel = [[UIVisualEffectView alloc] initWithEffect:blur];
    self.explainPanel.frame = CGRectMake(12.0, 52.0, self.bounds.size.width - 24.0, 108.0);
    self.explainPanel.layer.cornerRadius = 14.0;
    self.explainPanel.clipsToBounds = YES;
    self.explainPanel.layer.borderWidth = 1.0;
    self.explainPanel.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.14].CGColor;
    self.explainPanel.hidden = YES;

    self.explainHeaderLabel = [[UILabel alloc] initWithFrame:CGRectMake(12, 6, self.explainPanel.bounds.size.width - 24, 22)];
    self.explainHeaderLabel.font = [UIFont monospacedSystemFontOfSize:12.0 weight:UIFontWeightBold];
    self.explainHeaderLabel.textColor = [UIColor colorWithRed:0.22 green:0.90 blue:0.68 alpha:1.0];
    [self.explainPanel.contentView addSubview:self.explainHeaderLabel];

    self.explainBodyLabel = [[UILabel alloc] initWithFrame:CGRectMake(12, 30, self.explainPanel.bounds.size.width - 24, 72)];
    self.explainBodyLabel.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightMedium];
    self.explainBodyLabel.textColor = [UIColor colorWithWhite:0.94 alpha:1.0];
    self.explainBodyLabel.numberOfLines = 4;
    [self.explainPanel.contentView addSubview:self.explainBodyLabel];

    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(toggleExplainCollapse)];
    [self.explainPanel addGestureRecognizer:tap];
    [self.rootViewController.view addSubview:self.explainPanel];
}

- (void)toggleExplainCollapse {
    self.explainCollapsed = !self.explainCollapsed;
    [UIView animateWithDuration:0.2 animations:^{
        CGRect f = self.explainPanel.frame;
        f.size.height = self.explainCollapsed ? 34.0 : 108.0;
        self.explainPanel.frame = f;
        self.explainBodyLabel.alpha = self.explainCollapsed ? 0.0 : 1.0;
    }];
}

- (void)setupBlunderBanner {
    self.blunderBanner = [[UIView alloc] initWithFrame:CGRectMake(16, 168, self.bounds.size.width - 32, 42)];
    self.blunderBanner.layer.cornerRadius = 12.0;
    self.blunderBanner.backgroundColor = [UIColor colorWithRed:0.86 green:0.16 blue:0.18 alpha:0.95];
    self.blunderBanner.layer.borderWidth = 1.2;
    self.blunderBanner.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.35].CGColor;
    self.blunderBanner.hidden = YES;

    self.blunderLabel = [[UILabel alloc] initWithFrame:CGRectInset(self.blunderBanner.bounds, 10, 4)];
    self.blunderLabel.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightBold];
    self.blunderLabel.textColor = [UIColor whiteColor];
    self.blunderLabel.numberOfLines = 2;
    self.blunderLabel.textAlignment = NSTextAlignmentCenter;
    [self.blunderBanner addSubview:self.blunderLabel];
    [self.rootViewController.view addSubview:self.blunderBanner];
}

- (void)setupToastLabel {
    self.toastLabel = [[UILabel alloc] initWithFrame:CGRectMake(24, self.bounds.size.height - 96, self.bounds.size.width - 48, 34)];
    self.toastLabel.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.88];
    self.toastLabel.textColor = [UIColor whiteColor];
    self.toastLabel.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightSemibold];
    self.toastLabel.textAlignment = NSTextAlignmentCenter;
    self.toastLabel.layer.cornerRadius = 10.0;
    self.toastLabel.clipsToBounds = YES;
    self.toastLabel.alpha = 0.0;
    [self.rootViewController.view addSubview:self.toastLabel];
}

- (void)setupLiveMenuCard {
    CGFloat cardW = MIN(344.0, self.bounds.size.width - 28.0);
    CGFloat cardH = 428.0;
    UIBlurEffect *blur = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemChromeMaterialDark];
    self.menuCard = [[UIVisualEffectView alloc] initWithEffect:blur];
    self.menuCard.frame = CGRectMake((self.bounds.size.width - cardW) / 2.0,
                                     (self.bounds.size.height - cardH) / 2.0,
                                     cardW, cardH);
    self.menuCard.layer.cornerRadius = 20.0;
    self.menuCard.clipsToBounds = YES;
    self.menuCard.layer.borderWidth = 1.0;
    self.menuCard.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.16].CGColor;
    self.menuCard.hidden = YES;

    UIView *cv = self.menuCard.contentView;
    BOOL ar = (self.currentConfig.language == 0);
    CGFloat y = 14.0;

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(16, y, cardW - 80, 26)];
    title.text = ar ? @"♞ ChessDaD — تحكم مباشر" : @"♞ ChessDaD — Live Controls";
    title.font = [UIFont systemFontOfSize:16.0 weight:UIFontWeightBold];
    title.textColor = [UIColor whiteColor];
    [cv addSubview:title];

    self.enableSwitch = [[UISwitch alloc] initWithFrame:CGRectMake(cardW - 64, y - 2, 50, 30)];
    self.enableSwitch.onTintColor = [UIColor colorWithRed:0.18 green:0.84 blue:0.65 alpha:1.0];
    [self.enableSwitch addTarget:self action:@selector(menuControlChanged:) forControlEvents:UIControlEventValueChanged];
    [cv addSubview:self.enableSwitch];
    y += 38.0;

    // Preset (Fast / Balanced / Max / Training)
    UILabel *pLbl = [[UILabel alloc] initWithFrame:CGRectMake(16, y, cardW - 32, 18)];
    pLbl.text = ar ? @"وضع القوة والدقة:" : @"Strength & Accuracy Preset:";
    pLbl.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightSemibold];
    pLbl.textColor = [UIColor colorWithWhite:0.78 alpha:1.0];
    [cv addSubview:pLbl];
    y += 20.0;

    self.presetSeg = [[UISegmentedControl alloc] initWithItems:ar
        ? @[@"متوازن", @"سريع", @"أقصى دقة", @"تدريب Elo"]
        : @[@"Balanced", @"Fast", @"Max Acc", @"Train Elo"]];
    self.presetSeg.frame = CGRectMake(16, y, cardW - 32, 30);
    [self.presetSeg addTarget:self action:@selector(menuControlChanged:) forControlEvents:UIControlEventValueChanged];
    [cv addSubview:self.presetSeg];
    y += 38.0;

    // Training Elo slider
    self.eloValueLabel = [[UILabel alloc] initWithFrame:CGRectMake(16, y, cardW - 32, 18)];
    self.eloValueLabel.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightMedium];
    self.eloValueLabel.textColor = [UIColor colorWithWhite:0.82 alpha:1.0];
    [cv addSubview:self.eloValueLabel];
    y += 18.0;

    self.eloSlider = [[UISlider alloc] initWithFrame:CGRectMake(16, y, cardW - 32, 26)];
    self.eloSlider.minimumValue = 1320;
    self.eloSlider.maximumValue = 3190;
    self.eloSlider.minimumTrackTintColor = [UIColor colorWithRed:0.18 green:0.84 blue:0.65 alpha:1.0];
    [self.eloSlider addTarget:self action:@selector(menuControlChanged:) forControlEvents:UIControlEventValueChanged];
    [cv addSubview:self.eloSlider];
    y += 34.0;

    // MultiPV lines (1..3)
    UILabel *mLbl = [[UILabel alloc] initWithFrame:CGRectMake(16, y, cardW - 32, 18)];
    mLbl.text = ar ? @"عدد النقلات المقترحة (MultiPV):" : @"Suggested Lines (MultiPV):";
    mLbl.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightSemibold];
    mLbl.textColor = [UIColor colorWithWhite:0.78 alpha:1.0];
    [cv addSubview:mLbl];
    y += 20.0;

    self.multiPVSeg = [[UISegmentedControl alloc] initWithItems:@[@"1", @"2", @"3"]];
    self.multiPVSeg.frame = CGRectMake(16, y, cardW - 32, 28);
    [self.multiPVSeg addTarget:self action:@selector(menuControlChanged:) forControlEvents:UIControlEventValueChanged];
    [cv addSubview:self.multiPVSeg];
    y += 36.0;

    // Blunder sensitivity
    UILabel *bLbl = [[UILabel alloc] initWithFrame:CGRectMake(16, y, cardW - 32, 18)];
    bLbl.text = ar ? @"حساسية تحذير الأخطاء قبل اللعب:" : @"Pre-Move Blunder Sensitivity:";
    bLbl.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightSemibold];
    bLbl.textColor = [UIColor colorWithWhite:0.78 alpha:1.0];
    [cv addSubview:bLbl];
    y += 20.0;

    self.blunderSeg = [[UISegmentedControl alloc] initWithItems:ar
        ? @[@"إيقاف", @"صارم", @"عادي", @"فادح فقط"]
        : @[@"Off", @"Strict", @"Normal", @"Blunder"]];
    self.blunderSeg.frame = CGRectMake(16, y, cardW - 32, 28);
    [self.blunderSeg addTarget:self action:@selector(menuControlChanged:) forControlEvents:UIControlEventValueChanged];
    [cv addSubview:self.blunderSeg];
    y += 36.0;

    // Arrow style
    self.arrowStyleSeg = [[UISegmentedControl alloc] initWithItems:ar
        ? @[@"كلاسيكي", @"نيون", @"بسيط"]
        : @[@"Classic", @"Neon", @"Minimal"]];
    self.arrowStyleSeg.frame = CGRectMake(16, y, cardW - 32, 28);
    [self.arrowStyleSeg addTarget:self action:@selector(menuControlChanged:) forControlEvents:UIControlEventValueChanged];
    [cv addSubview:self.arrowStyleSeg];
    y += 36.0;

    // Explanation panel + PV preview switches side-by-side
    UILabel *exLbl = [[UILabel alloc] initWithFrame:CGRectMake(16, y + 4, 110, 22)];
    exLbl.text = ar ? @"لوحة الشرح" : @"Explain Panel";
    exLbl.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightMedium];
    exLbl.textColor = [UIColor whiteColor];
    [cv addSubview:exLbl];

    self.explainSwitch = [[UISwitch alloc] initWithFrame:CGRectMake(118, y, 50, 30)];
    self.explainSwitch.transform = CGAffineTransformMakeScale(0.82, 0.82);
    [self.explainSwitch addTarget:self action:@selector(menuControlChanged:) forControlEvents:UIControlEventValueChanged];
    [cv addSubview:self.explainSwitch];

    UILabel *pvLbl = [[UILabel alloc] initWithFrame:CGRectMake(176, y + 4, 100, 22)];
    pvLbl.text = ar ? @"مسار PV" : @"PV Preview";
    pvLbl.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightMedium];
    pvLbl.textColor = [UIColor whiteColor];
    [cv addSubview:pvLbl];

    self.pvPreviewSwitch = [[UISwitch alloc] initWithFrame:CGRectMake(cardW - 60, y, 50, 30)];
    self.pvPreviewSwitch.transform = CGAffineTransformMakeScale(0.82, 0.82);
    [self.pvPreviewSwitch addTarget:self action:@selector(menuControlChanged:) forControlEvents:UIControlEventValueChanged];
    [cv addSubview:self.pvPreviewSwitch];
    y += 40.0;

    // Action buttons row: I'm White / Black | Calibrate | Re-sync
    CGFloat btnW = (cardW - 44.0) / 3.0;
    UIButton *orientBtn = [self makeActionButton:ar ? @"تبديل اللون" : @"White/Black" frame:CGRectMake(16, y, btnW, 34) action:@selector(onOrientTap)];
    UIButton *calBtn    = [self makeActionButton:ar ? @"معايرة" : @"Calibrate"       frame:CGRectMake(22 + btnW, y, btnW, 34) action:@selector(onCalibrateTap)];
    UIButton *syncBtn   = [self makeActionButton:ar ? @"مزامنة" : @"Re-sync"         frame:CGRectMake(28 + btnW * 2, y, btnW, 34) action:@selector(onResyncTap)];
    [cv addSubview:orientBtn];
    [cv addSubview:calBtn];
    [cv addSubview:syncBtn];

    [self.rootViewController.view addSubview:self.menuCard];
}

- (UIButton *)makeActionButton:(NSString *)title frame:(CGRect)frame action:(SEL)sel {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    b.frame = frame;
    b.backgroundColor = [UIColor colorWithRed:0.18 green:0.84 blue:0.65 alpha:0.22];
    b.layer.cornerRadius = 9.0;
    b.layer.borderWidth = 1.0;
    b.layer.borderColor = [UIColor colorWithRed:0.18 green:0.84 blue:0.65 alpha:0.65].CGColor;
    [b setTitle:title forState:UIControlStateNormal];
    [b setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightSemibold];
    [b addTarget:self action:sel forControlEvents:UIControlEventTouchUpInside];
    return b;
}

- (void)toggleMenu:(id)sender {
    @try {
        if (sender && [self.actionDelegate respondsToSelector:@selector(overlayDidTapFloatingButton)]) {
            [self.actionDelegate overlayDidTapFloatingButton];
        }
        if (!self.currentConfig || !self.currentConfig.enabled) {
            self.menuCard.hidden = YES;
            self.floatingButton.hidden = YES;
            self.menuDismissing = NO;
            self.hidden = YES;
            return;
        }
        BOOL willShow = self.menuCard.hidden;
        if (willShow) {
            [self syncMenuFromConfig:self.currentConfig];
            self.menuCard.alpha = 0.0;
            self.menuCard.transform = CGAffineTransformMakeScale(0.92, 0.92);
            self.menuDismissing = NO;
            self.menuCard.hidden = NO;
            [UIView animateWithDuration:0.2 animations:^{
                self.menuCard.alpha = 1.0;
                self.menuCard.transform = CGAffineTransformIdentity;
                self.floatingButton.alpha = 0.96;
            }];
        } else {
            [UIView animateWithDuration:0.18 animations:^{
                self.menuCard.alpha = 0.0;
                self.floatingButton.alpha = 0.48;
            } completion:^(BOOL finished) {
                self.menuCard.hidden = YES;
                self.menuDismissing = NO;
            }];
        }
    } @catch (NSException *e) {
        NSLog(@"[ChessDaD] toggleMenu exception guarded: %@", e);
    }
}

- (void)syncMenuFromConfig:(CDConfig *)cfg {
    @try {
        if (!cfg) return;
        self.enableSwitch.on = cfg.enabled;
        self.presetSeg.selectedSegmentIndex = MAX(0, MIN(3, (NSInteger)cfg.preset));
        self.eloSlider.value = (float)MAX(1320, MIN(3190, cfg.trainingElo));
        BOOL ar = (cfg.language == 0);
        self.eloValueLabel.text = ar
            ? [NSString stringWithFormat:@"مستوى التدريب (Elo): %ld", (long)cfg.trainingElo]
            : [NSString stringWithFormat:@"Training Strength (Elo): %ld", (long)cfg.trainingElo];
        self.multiPVSeg.selectedSegmentIndex = MAX(0, MIN(2, cfg.multiPV - 1));
        self.blunderSeg.selectedSegmentIndex = MAX(0, MIN(3, (NSInteger)cfg.blunderSensitivity));
        self.arrowStyleSeg.selectedSegmentIndex = MAX(0, MIN(2, (NSInteger)cfg.arrowStyle));
        self.explainSwitch.on = cfg.showExplanationPanel;
        self.pvPreviewSwitch.on = cfg.showPVPreview;
    } @catch (NSException *e) {
        NSLog(@"[ChessDaD] syncMenuFromConfig exception guarded: %@", e);
    }
}

- (void)menuControlChanged:(id)sender {
    @try {
        CDConfig *cfg = self.currentConfig ?: [CDConfig sharedConfig];
        if (!cfg) return;
        cfg.enabled              = self.enableSwitch.on;
        cfg.preset               = (CDEnginePreset)MAX(0, MIN(3, self.presetSeg.selectedSegmentIndex));
        cfg.trainingElo          = MAX(1320, MIN(3190, (NSInteger)round(self.eloSlider.value / 50.0) * 50));
        cfg.multiPV              = MAX(1, MIN(3, self.multiPVSeg.selectedSegmentIndex + 1));
        cfg.blunderSensitivity   = (CDBlunderSensitivity)MAX(0, MIN(3, self.blunderSeg.selectedSegmentIndex));
        cfg.arrowStyle           = (CDArrowStyle)MAX(0, MIN(2, self.arrowStyleSeg.selectedSegmentIndex));
        cfg.showExplanationPanel = self.explainSwitch.on;
        cfg.showPVPreview        = self.pvPreviewSwitch.on;
        [cfg save];
        [self syncMenuFromConfig:cfg];
        [self applyConfig:cfg];
        if ([self.actionDelegate respondsToSelector:@selector(overlayDidChangeConfig:)]) {
            [self.actionDelegate overlayDidChangeConfig:cfg];
        }
    } @catch (NSException *e) {
        NSLog(@"[ChessDaD] menuControlChanged exception guarded: %@", e);
    }
}

- (void)onOrientTap {
    @try {
        if (!self.currentConfig || !self.currentConfig.enabled) return;
        self.currentConfig.whiteAtBottom = !self.currentConfig.whiteAtBottom;
        [self.currentConfig save];
        if ([self.actionDelegate respondsToSelector:@selector(overlayDidToggleOrientation:)]) {
            [self.actionDelegate overlayDidToggleOrientation:self.currentConfig.whiteAtBottom];
        }
        BOOL ar = (self.currentConfig.language == 0);
        [self showStatusToast:self.currentConfig.whiteAtBottom
            ? (ar ? @"أنت تلعب بالأبيض ♔" : @"Playing as White ♔")
            : (ar ? @"أنت تلعب بالأسود ♚" : @"Playing as Black ♚")];
    } @catch (NSException *e) {
        NSLog(@"[ChessDaD] onOrientTap exception guarded: %@", e);
    }
}

- (void)onCalibrateTap {
    @try {
        if (!self.currentConfig || !self.currentConfig.enabled) return;
        [self toggleMenu:nil];
        if ([self.actionDelegate respondsToSelector:@selector(overlayDidRequestCalibrate)]) {
            [self.actionDelegate overlayDidRequestCalibrate];
        }
    } @catch (NSException *e) {
        NSLog(@"[ChessDaD] onCalibrateTap exception guarded: %@", e);
    }
}

- (void)onResyncTap {
    @try {
        if (!self.currentConfig || !self.currentConfig.enabled) return;
        [self toggleMenu:nil];
        if ([self.actionDelegate respondsToSelector:@selector(overlayDidRequestResync)]) {
            [self.actionDelegate overlayDidRequestResync];
        }
    } @catch (NSException *e) {
        NSLog(@"[ChessDaD] onResyncTap exception guarded: %@", e);
    }
}

- (void)setBoardFrame:(CGRect)boardFrame {
    _boardFrame = boardFrame;
    self.boardView.boardFrame = boardFrame;
    [self.boardView setNeedsDisplay];
}

- (void)applyConfig:(CDConfig *)config {
    @try {
        if (!config) return;
        self.currentConfig = config;
        self.boardView.config = config;
        if (!config.enabled) {
            self.floatingButton.hidden = YES;
            self.menuCard.hidden = YES;
            self.menuDismissing = NO;
            self.boardView.hidden = YES;
            self.explainPanel.hidden = YES;
            self.blunderBanner.hidden = YES;
            self.hidden = YES;
            return;
        }
        self.hidden = NO;
        self.floatingButton.hidden = NO;
        self.boardView.hidden = NO;
        self.explainPanel.hidden = !(config.showExplanationPanel && self.boardView->_hasAnalysis);

        CGFloat panelH = self.explainCollapsed ? 34.0 : 108.0;
        CGFloat py = (config.panelPosition == 1) ? (self.bounds.size.height - panelH - 36.0) : 52.0;
        self.explainPanel.frame = CGRectMake(12.0, py, self.bounds.size.width - 24.0, panelH);

        BOOL ar = (config.language == 0);
        NSTextAlignment align = ar ? NSTextAlignmentRight : NSTextAlignmentLeft;
        self.explainHeaderLabel.textAlignment = align;
        self.explainBodyLabel.textAlignment = align;

        [self.boardView setNeedsDisplay];
    } @catch (NSException *e) {
        NSLog(@"[ChessDaD] applyConfig exception guarded: %@", e);
    }
}

- (void)updateAnalysis:(const AnalysisResult &)analysis
                 board:(const ChessBoard &)board
           explanation:(const MoveExplanation &)explanation
                config:(CDConfig *)config {
    self.currentConfig = config;
    self.boardView.config = config;
    self.boardView->_analysis = analysis;
    self.boardView->_board = board;
    self.boardView->_hasAnalysis = !analysis.lines.empty();
    [self.boardView setNeedsDisplay];

    if (!config.enabled || !config.showExplanationPanel || analysis.lines.empty()) {
        self.explainPanel.hidden = YES;
        return;
    }

    // Build MultiPV ranked header string: "1. Nf3 (+0.8)  |  2. d4 (+0.5)  |  3. Bc4 (+0.3)"
    NSMutableArray<NSString *> *chips = [NSMutableArray array];
    int maxL = (int)MIN((NSInteger)analysis.lines.size(), MAX(1, config.multiPV));
    for (int i = 0; i < maxL; ++i) {
        const PVLine &l = analysis.lines[i];
        auto mv = board.parseUCI(l.bestMove());
        NSString *san = mv ? [NSString stringWithUTF8String:board.moveToSAN(*mv).c_str()]
                           : [NSString stringWithUTF8String:l.bestMove().c_str()];
        NSString *scoreStr = l.isMate
            ? [NSString stringWithFormat:@"M%d", l.mateIn]
            : [NSString stringWithFormat:@"%+.1f", l.scoreCp / 100.0];
        [chips addObject:[NSString stringWithFormat:@"#%d %@ (%@)", i + 1, san, scoreStr]];
    }
    self.explainHeaderLabel.text = [chips componentsJoinedByString:@"  •  "];

    std::string body = explanation.formatSummary([config toCoreLanguage]);
    self.explainBodyLabel.text = [NSString stringWithUTF8String:body.c_str()];
    self.explainPanel.hidden = NO;
}

- (void)showBlunderWarning:(const BlunderWarning &)warning config:(CDConfig *)config {
    if (warning.severity == BlunderSeverity::None) {
        [self hideBlunderWarning];
        return;
    }
    BOOL ar = (config.language == 0);
    std::string msg = ar ? warning.reasonAr : warning.reasonEn;
    self.blunderLabel.text = [NSString stringWithUTF8String:msg.c_str()];
    if (warning.severity == BlunderSeverity::Blunder) {
        self.blunderBanner.backgroundColor = [UIColor colorWithRed:0.86 green:0.14 blue:0.18 alpha:0.95];
    } else if (warning.severity == BlunderSeverity::Mistake) {
        self.blunderBanner.backgroundColor = [UIColor colorWithRed:0.90 green:0.46 blue:0.10 alpha:0.95];
    } else {
        self.blunderBanner.backgroundColor = [UIColor colorWithRed:0.78 green:0.62 blue:0.12 alpha:0.94];
    }
    CGFloat by = !CGRectIsEmpty(self.boardFrame) ? MAX(54.0, CGRectGetMinY(self.boardFrame) - 48.0) : 168.0;
    self.blunderBanner.frame = CGRectMake(16, by, self.bounds.size.width - 32, 42);
    self.blunderBanner.hidden = NO;
    self.blunderBanner.alpha = 1.0;
}

- (void)hideBlunderWarning {
    self.blunderBanner.hidden = YES;
}

- (void)showStatusToast:(NSString *)message {
    self.toastLabel.text = message;
    self.toastLabel.alpha = 1.0;
    [UIView animateWithDuration:0.35 delay:2.2 options:0 animations:^{
        self.toastLabel.alpha = 0.0;
    } completion:nil];
}

- (void)clearBoardOverlay {
    self.boardView->_hasAnalysis = NO;
    [self.boardView setNeedsDisplay];
    self.explainPanel.hidden = YES;
    [self hideBlunderWarning];
}

@end

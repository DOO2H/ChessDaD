#import "CDOverlayWindow.h"
#import <QuartzCore/QuartzCore.h>
#include <algorithm>
#include <cmath>

using namespace chessdad;

#pragma mark - Board Graphics Overlay View (Passthrough)

@interface CDBoardGraphicsView : UIView {
@public
    AnalysisResult    _analysis;
    ChessBoard        _board;
    BOOL              _hasAnalysis;
    Move              _threatMove;
    BOOL              _hasThreat;
    MoveQualityBadge  _qualityBadge;
    BOOL              _hasQualityBadge;
}
@property (nonatomic, assign) CGRect boardFrame;
@property (nonatomic, strong) CDConfig *config;
@end

@implementation CDBoardGraphicsView

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = [UIColor clearColor];
        self.userInteractionEnabled = NO;
        self.contentMode = UIViewContentModeRedraw;
        _hasAnalysis = NO;
        _hasThreat = NO;
        _hasQualityBadge = NO;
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

- (UIColor *)accentColor:(CGFloat)alpha {
    CDThemeStyle theme = self.config ? self.config.theme : CDThemeStyleMidnight;
    switch (theme) {
        case CDThemeStyleEmerald:
            return [UIColor colorWithRed:0.12 green:0.88 blue:0.62 alpha:alpha];
        case CDThemeStyleRoyal:
            return [UIColor colorWithRed:0.98 green:0.78 blue:0.20 alpha:alpha];
        case CDThemeStyleMidnight:
        default:
            return [UIColor colorWithRed:0.20 green:0.82 blue:0.96 alpha:alpha];
    }
}

- (UIColor *)colorForRank:(int)rank alpha:(CGFloat)alpha {
    CDThemeStyle theme = self.config ? self.config.theme : CDThemeStyleMidnight;
    if (rank == 1) {
        // Best move stays high-contrast vivid yellow across themes; subtle warm shift for Royal Gold.
        if (theme == CDThemeStyleRoyal) {
            return [UIColor colorWithRed:1.0 green:0.86 blue:0.12 alpha:alpha];
        }
        return [UIColor colorWithRed:1.0 green:0.92 blue:0.05 alpha:alpha];
    } else if (rank == 2) {
        if (theme == CDThemeStyleEmerald) {
            return [UIColor colorWithRed:0.18 green:0.90 blue:0.66 alpha:alpha];
        } else if (theme == CDThemeStyleRoyal) {
            return [UIColor colorWithRed:0.96 green:0.62 blue:0.26 alpha:alpha];
        }
        return [UIColor colorWithRed:0.28 green:0.72 blue:0.99 alpha:alpha];
    }
    if (theme == CDThemeStyleEmerald) {
        return [UIColor colorWithRed:0.32 green:0.78 blue:0.94 alpha:alpha];
    } else if (theme == CDThemeStyleRoyal) {
        return [UIColor colorWithRed:0.88 green:0.46 blue:0.82 alpha:alpha];
    }
    return [UIColor colorWithRed:0.74 green:0.54 blue:0.99 alpha:alpha];
}

- (void)drawDualArrowheadAt:(CGPoint)tip
                      angle:(CGFloat)angle
                    headLen:(CGFloat)headLen
                  fillColor:(UIColor *)fillColor
                borderAlpha:(CGFloat)borderAlpha
                        ctx:(CGContextRef)ctx {
    CGFloat wingAngle = 0.52;
    CGPoint p1 = CGPointMake(tip.x - headLen * cos(angle - wingAngle), tip.y - headLen * sin(angle - wingAngle));
    CGPoint p2 = CGPointMake(tip.x - headLen * cos(angle + wingAngle), tip.y - headLen * sin(angle + wingAngle));
    // Slight concave notch at arrowhead base for crisp pro chess broadcast look
    CGPoint notch = CGPointMake(tip.x - headLen * 0.78 * cos(angle), tip.y - headLen * 0.78 * sin(angle));

    CGContextSaveGState(ctx);
    CGContextBeginPath(ctx);
    CGContextMoveToPoint(ctx, tip.x, tip.y);
    CGContextAddLineToPoint(ctx, p1.x, p1.y);
    CGContextAddLineToPoint(ctx, notch.x, notch.y);
    CGContextAddLineToPoint(ctx, p2.x, p2.y);
    CGContextClosePath(ctx);

    // Dark contrast halo first so arrowhead pops on both light and dark squares
    if (borderAlpha > 0.01) {
        CGContextSetStrokeColorWithColor(ctx, [UIColor colorWithWhite:0.04 alpha:borderAlpha].CGColor);
        CGContextSetLineWidth(ctx, 2.8);
        CGContextSetLineJoin(ctx, kCGLineJoinRound);
        CGContextStrokePath(ctx);

        CGContextBeginPath(ctx);
        CGContextMoveToPoint(ctx, tip.x, tip.y);
        CGContextAddLineToPoint(ctx, p1.x, p1.y);
        CGContextAddLineToPoint(ctx, notch.x, notch.y);
        CGContextAddLineToPoint(ctx, p2.x, p2.y);
        CGContextClosePath(ctx);
    }

    CGContextSetFillColorWithColor(ctx, fillColor.CGColor);
    CGContextFillPath(ctx);
    CGContextRestoreGState(ctx);
}

- (void)drawRankBadge:(int)rank atPoint:(CGPoint)center sqSize:(CGFloat)sqSize color:(UIColor *)color ctx:(CGContextRef)ctx {
    CGFloat r = MAX(7.5, MIN(10.5, sqSize * 0.19));
    CGRect circle = CGRectMake(center.x - r, center.y - r, r * 2.0, r * 2.0);
    CGContextSaveGState(ctx);
    CGContextSetFillColorWithColor(ctx, [UIColor colorWithRed:0.06 green:0.08 blue:0.12 alpha:0.92].CGColor);
    CGContextFillEllipseInRect(ctx, circle);
    CGContextSetStrokeColorWithColor(ctx, color.CGColor);
    CGContextSetLineWidth(ctx, 1.6);
    CGContextStrokeEllipseInRect(ctx, CGRectInset(circle, 0.8, 0.8));

    NSString *num = [NSString stringWithFormat:@"%d", rank];
    NSDictionary *attrs = @{
        NSFontAttributeName: [UIFont monospacedDigitSystemFontOfSize:MAX(9.5, r * 1.12) weight:UIFontWeightHeavy],
        NSForegroundColorAttributeName: [UIColor whiteColor]
    };
    CGSize ts = [num sizeWithAttributes:attrs];
    [num drawAtPoint:CGPointMake(center.x - ts.width / 2.0, center.y - ts.height / 2.0) withAttributes:attrs];
    CGContextRestoreGState(ctx);
}

- (void)drawMove:(const Move &)mv onBoard:(const ChessBoard &)board rank:(int)rank showRankBadge:(BOOL)showBadge isPVPreview:(BOOL)isPV ctx:(CGContextRef)ctx {
    CGFloat userOpacity = self.config ? MAX(0.35, MIN(1.0, self.config.arrowOpacity)) : 0.92;
    CGFloat baseAlpha = (isPV ? 0.36 : (rank == 1 ? 0.96 : (rank == 2 ? 0.72 : 0.52))) * userOpacity;
    UIColor *strokeCol = [self colorForRank:rank alpha:baseAlpha];
    CGFloat sqSize = self.boardFrame.size.width / 8.0;
    CDArrowStyle style = self.config ? self.config.arrowStyle : CDArrowStyleClassic;

    CGRect fromRect = [self rectForSquare:mv.from];
    CGRect toRect   = [self rectForSquare:mv.to];

    // 1. Clean, non-occluding square highlights for FROM and TO squares
    if (!isPV) {
        CGFloat fromFillAlpha = (rank == 1 ? 0.16 : (rank == 2 ? 0.10 : 0.06));
        CGFloat toFillAlpha   = (rank == 1 ? 0.22 : (rank == 2 ? 0.13 : 0.08));
        CGFloat cornerR       = MAX(3.0, sqSize * 0.11);

        // FROM square: soft tint + subtle crisp inner ring
        CGContextSaveGState(ctx);
        UIBezierPath *fromPath = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(fromRect, 2.0, 2.0) cornerRadius:cornerR];
        [[self colorForRank:rank alpha:fromFillAlpha] setFill];
        [fromPath fill];
        [[self colorForRank:rank alpha:baseAlpha * 0.72] setStroke];
        fromPath.lineWidth = (rank == 1 ? 2.0 : 1.3);
        [fromPath stroke];
        CGContextRestoreGState(ctx);

        // TO square: bold dual-contrast ring so target square is unmistakable without hiding the piece
        CGContextSaveGState(ctx);
        UIBezierPath *toOuter = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(toRect, 2.0, 2.0) cornerRadius:cornerR];
        [[self colorForRank:rank alpha:toFillAlpha] setFill];
        [toOuter fill];
        if (rank == 1) {
            [[UIColor colorWithWhite:0.04 alpha:0.55] setStroke];
            toOuter.lineWidth = 4.2;
            [toOuter stroke];
        }
        [strokeCol setStroke];
        toOuter.lineWidth = (rank == 1 ? 2.6 : 1.8);
        [toOuter stroke];
        CGContextRestoreGState(ctx);
    }

    // 2. Trace piece path (Knights = smooth rounded Bezier L; Sliders = dual-bordered straight line; Castling = King + Rook)
    Piece moving = board.at(mv.from);
    PieceType pt = pieceType(moving);
    CGPoint pFrom = [self centerForSquare:mv.from];
    CGPoint pTo   = [self centerForSquare:mv.to];

    CGFloat lineWidth = isPV
        ? (sqSize * 0.085)
        : (rank == 1 ? sqSize * (style == CDArrowStyleMinimal ? 0.125 : 0.175) : sqSize * 0.12);
    CGFloat headLen = isPV
        ? (sqSize * 0.27)
        : (rank == 1 ? sqSize * 0.39 : sqSize * 0.31);
    CGFloat borderAlpha = isPV ? 0.22 : (rank == 1 ? 0.58 : 0.38);

    // Pull start slightly off center so piece silhouette remains legible
    CGFloat startOffset = isPV ? 0.0 : (sqSize * 0.16);
    CGPoint badgeAnchor = pTo;

    if (pt == PieceType::Knight) {
        int df = squareFile(mv.to) - squareFile(mv.from);
        int elbowSq = (abs(df) == 2) ? makeSquare(squareFile(mv.to), squareRank(mv.from))
                                     : makeSquare(squareFile(mv.from), squareRank(mv.to));
        CGPoint pElbow = [self centerForSquare:elbowSq];

        CGFloat ang1 = atan2(pElbow.y - pFrom.y, pElbow.x - pFrom.x);
        CGFloat ang2 = atan2(pTo.y - pElbow.y, pTo.x - pElbow.x);
        CGPoint pStart = CGPointMake(pFrom.x + startOffset * cos(ang1), pFrom.y + startOffset * sin(ang1));
        CGPoint pEnd   = CGPointMake(pTo.x - headLen * 0.72 * cos(ang2), pTo.y - headLen * 0.72 * sin(ang2));

        // Smooth rounded corner radius at elbow
        CGFloat bendR = sqSize * 0.32;
        CGPoint preElbow  = CGPointMake(pElbow.x - bendR * cos(ang1), pElbow.y - bendR * sin(ang1));
        CGPoint postElbow = CGPointMake(pElbow.x + bendR * cos(ang2), pElbow.y + bendR * sin(ang2));

        auto strokeKnightPath = ^(UIColor *col, CGFloat width, BOOL withGlow) {
            CGContextSaveGState(ctx);
            if (withGlow) {
                // The blur used to run on the whole window at 3x. Clip it to the arrow.
                CGRect box = CGRectInset(CGRectUnion(fromRect, toRect), -sqSize, -sqSize);
                CGContextClipToRect(ctx, box);
                CGContextSetShadowWithColor(ctx, CGSizeZero, 4.0, strokeCol.CGColor);
            }
            CGContextSetStrokeColorWithColor(ctx, col.CGColor);
            CGContextSetLineWidth(ctx, width);
            CGContextSetLineCap(ctx, kCGLineCapRound);
            CGContextSetLineJoin(ctx, kCGLineJoinRound);
            if (isPV) {
                CGFloat dash[] = {6.0, 5.0};
                CGContextSetLineDash(ctx, 0, dash, 2);
            }
            CGContextBeginPath(ctx);
            CGContextMoveToPoint(ctx, pStart.x, pStart.y);
            CGContextAddLineToPoint(ctx, preElbow.x, preElbow.y);
            CGContextAddQuadCurveToPoint(ctx, pElbow.x, pElbow.y, postElbow.x, postElbow.y);
            CGContextAddLineToPoint(ctx, pEnd.x, pEnd.y);
            CGContextStrokePath(ctx);
            CGContextRestoreGState(ctx);
        };

        // Outer dark contrast border + crisp inner colored shaft
        strokeKnightPath([UIColor colorWithWhite:0.04 alpha:borderAlpha], lineWidth + 3.2, NO);
        strokeKnightPath(strokeCol, lineWidth, (style == CDArrowStyleNeon && rank == 1 && !isPV));

        [self drawDualArrowheadAt:pTo angle:ang2 headLen:headLen fillColor:strokeCol borderAlpha:borderAlpha ctx:ctx];
        badgeAnchor = CGPointMake(pElbow.x * 0.72 + pTo.x * 0.28, pElbow.y * 0.72 + pTo.y * 0.28);
    } else {
        CGFloat angle = atan2(pTo.y - pFrom.y, pTo.x - pFrom.x);
        CGPoint pStart = CGPointMake(pFrom.x + startOffset * cos(angle), pFrom.y + startOffset * sin(angle));
        CGPoint pEnd   = CGPointMake(pTo.x - headLen * 0.72 * cos(angle), pTo.y - headLen * 0.72 * sin(angle));

        // Subtle path dots for sliding pieces (B/R/Q)
        if (!isPV && (pt == PieceType::Bishop || pt == PieceType::Rook || pt == PieceType::Queen)) {
            auto path = ChessBoard::sliderPath(mv.from, mv.to, pt);
            CGContextSaveGState(ctx);
            for (int psq : path) {
                CGPoint pc = [self centerForSquare:psq];
                CGFloat dotR = sqSize * (rank == 1 ? 0.11 : 0.08);
                CGContextSetFillColorWithColor(ctx, [self colorForRank:rank alpha:baseAlpha * 0.28].CGColor);
                CGContextFillEllipseInRect(ctx, CGRectMake(pc.x - dotR, pc.y - dotR, dotR * 2, dotR * 2));
            }
            CGContextRestoreGState(ctx);
        }

        auto strokeStraight = ^(UIColor *col, CGFloat width, BOOL withGlow) {
            CGContextSaveGState(ctx);
            if (withGlow) {
                // The blur used to run on the whole window at 3x. Clip it to the arrow.
                CGRect box = CGRectInset(CGRectUnion(fromRect, toRect), -sqSize, -sqSize);
                CGContextClipToRect(ctx, box);
                CGContextSetShadowWithColor(ctx, CGSizeZero, 4.0, strokeCol.CGColor);
            }
            CGContextSetStrokeColorWithColor(ctx, col.CGColor);
            CGContextSetLineWidth(ctx, width);
            CGContextSetLineCap(ctx, kCGLineCapRound);
            if (isPV) {
                CGFloat dash[] = {6.0, 5.0};
                CGContextSetLineDash(ctx, 0, dash, 2);
            }
            CGContextBeginPath(ctx);
            CGContextMoveToPoint(ctx, pStart.x, pStart.y);
            CGContextAddLineToPoint(ctx, pEnd.x, pEnd.y);
            CGContextStrokePath(ctx);
            CGContextRestoreGState(ctx);
        };

        strokeStraight([UIColor colorWithWhite:0.04 alpha:borderAlpha], lineWidth + 3.2, NO);
        strokeStraight(strokeCol, lineWidth, (style == CDArrowStyleNeon && rank == 1 && !isPV));

        [self drawDualArrowheadAt:pTo angle:angle headLen:headLen fillColor:strokeCol borderAlpha:borderAlpha ctx:ctx];

        // Place badge cleanly on top-right corner of destination square to keep arrow unobstructed
        badgeAnchor = CGPointMake(CGRectGetMaxX(toRect) - sqSize * 0.18, CGRectGetMinY(toRect) + sqSize * 0.18);

        // Castling: also draw secondary Rook path
        if (!isPV && pt == PieceType::King && abs(squareFile(mv.to) - squareFile(mv.from)) == 2) {
            int r = squareRank(mv.from);
            int rookFrom = (squareFile(mv.to) == 6) ? makeSquare(7, r) : makeSquare(0, r);
            int rookTo   = (squareFile(mv.to) == 6) ? makeSquare(5, r) : makeSquare(3, r);
            CGPoint rf = [self centerForSquare:rookFrom];
            CGPoint rt = [self centerForSquare:rookTo];
            CGFloat rAng = atan2(rt.y - rf.y, rt.x - rf.x);
            UIColor *rookCol = [self colorForRank:rank alpha:baseAlpha * 0.78];
            CGPoint rEnd = CGPointMake(rt.x - headLen * 0.55 * cos(rAng), rt.y - headLen * 0.55 * sin(rAng));

            CGContextSaveGState(ctx);
            CGContextSetStrokeColorWithColor(ctx, [UIColor colorWithWhite:0.04 alpha:0.45].CGColor);
            CGContextSetLineWidth(ctx, lineWidth * 0.72 + 2.4);
            CGContextSetLineCap(ctx, kCGLineCapRound);
            CGContextMoveToPoint(ctx, rf.x, rf.y);
            CGContextAddLineToPoint(ctx, rEnd.x, rEnd.y);
            CGContextStrokePath(ctx);

            CGContextSetStrokeColorWithColor(ctx, rookCol.CGColor);
            CGContextSetLineWidth(ctx, lineWidth * 0.72);
            CGContextMoveToPoint(ctx, rf.x, rf.y);
            CGContextAddLineToPoint(ctx, rEnd.x, rEnd.y);
            CGContextStrokePath(ctx);
            CGContextRestoreGState(ctx);
            [self drawDualArrowheadAt:rt angle:rAng headLen:headLen * 0.72 fillColor:rookCol borderAlpha:0.40 ctx:ctx];
        }
    }

    if (showBadge && !isPV) {
        [self drawRankBadge:rank atPoint:badgeAnchor sqSize:sqSize color:strokeCol ctx:ctx];
    }
}

- (void)drawEvalBar:(CGContextRef)ctx {
    if (!self.config || !self.config.showEvalBar || _analysis.lines.empty()) return;
    const PVLine &top = _analysis.lines[0];
    int cpWhite = (_board.sideToMove == Color::White) ? top.normalizedCp() : -top.normalizedCp();
    CGFloat winProbWhite = 1.0 / (1.0 + exp(-cpWhite / 340.0));
    winProbWhite = MAX(0.05, MIN(0.95, winProbWhite));

    CGFloat barW = 12.0;
    CGFloat barX = (self.boardFrame.origin.x >= barW + 6.0)
        ? (self.boardFrame.origin.x - barW - 4.0)
        : MAX(2.0, self.boardFrame.origin.x + 2.0);
    CGRect barRect = CGRectMake(barX, self.boardFrame.origin.y, barW, self.boardFrame.size.height);

    CGContextSaveGState(ctx);
    UIBezierPath *clipPath = [UIBezierPath bezierPathWithRoundedRect:barRect cornerRadius:5.0];
    [clipPath addClip];

    // Dark side fill
    [[UIColor colorWithRed:0.12 green:0.13 blue:0.16 alpha:0.94] setFill];
    UIRectFill(barRect);

    // White advantage fill
    CGFloat wH = barRect.size.height * winProbWhite;
    CGRect wRect = self.config.whiteAtBottom
        ? CGRectMake(barRect.origin.x, CGRectGetMaxY(barRect) - wH, barW, wH)
        : CGRectMake(barRect.origin.x, barRect.origin.y, barW, wH);
    [[UIColor colorWithWhite:0.96 alpha:0.96] setFill];
    UIRectFill(wRect);

    // Subtle 0.00 midpoint tick
    CGFloat midY = CGRectGetMidY(barRect);
    CGContextSetStrokeColorWithColor(ctx, [UIColor colorWithRed:0.96 green:0.62 blue:0.18 alpha:0.85].CGColor);
    CGContextSetLineWidth(ctx, 1.2);
    CGContextMoveToPoint(ctx, barRect.origin.x, midY);
    CGContextAddLineToPoint(ctx, CGRectGetMaxX(barRect), midY);
    CGContextStrokePath(ctx);
    CGContextRestoreGState(ctx);

    // Sleek border around eval bar
    UIBezierPath *borderPath = [UIBezierPath bezierPathWithRoundedRect:barRect cornerRadius:5.0];
    [[UIColor colorWithWhite:1.0 alpha:0.22] setStroke];
    borderPath.lineWidth = 0.9;
    [borderPath stroke];

    // Compact numeric readout pill at advantageous end of the eval bar
    NSString *evalText = nil;
    if (top.isMate) {
        int absM = abs(top.mateIn);
        evalText = [NSString stringWithFormat:@"M%d", absM];
    } else {
        double pawns = fabs(cpWhite) / 100.0;
        evalText = (pawns >= 10.0)
            ? [NSString stringWithFormat:@"%.0f", pawns]
            : [NSString stringWithFormat:@"%.1f", pawns];
    }
    BOOL whiteAhead = (cpWhite >= 0);
    BOOL putAtBottom = (whiteAhead == self.config.whiteAtBottom);
    UIColor *txtCol = whiteAhead ? [UIColor colorWithWhite:0.10 alpha:1.0] : [UIColor colorWithWhite:0.96 alpha:1.0];
    UIColor *pillBg = whiteAhead ? [UIColor colorWithWhite:0.96 alpha:0.94] : [UIColor colorWithRed:0.10 green:0.11 blue:0.14 alpha:0.92];

    NSDictionary *attrs = @{
        NSFontAttributeName: [UIFont monospacedDigitSystemFontOfSize:8.5 weight:UIFontWeightBold],
        NSForegroundColorAttributeName: txtCol
    };
    CGSize ts = [evalText sizeWithAttributes:attrs];
    CGFloat pillW = MAX(barW + 6.0, ts.width + 6.0);
    CGFloat pillH = ts.height + 3.0;
    CGFloat pillX = MAX(2.0, MIN(self.bounds.size.width - pillW - 2.0, CGRectGetMidX(barRect) - pillW / 2.0));
    CGFloat pillY = putAtBottom ? (CGRectGetMaxY(barRect) - pillH - 3.0) : (barRect.origin.y + 3.0);
    CGRect pillRect = CGRectMake(pillX, pillY, pillW, pillH);

    UIBezierPath *pill = [UIBezierPath bezierPathWithRoundedRect:pillRect cornerRadius:4.0];
    [pillBg setFill];
    [pill fill];
    [[UIColor colorWithWhite:0.5 alpha:0.35] setStroke];
    pill.lineWidth = 0.7;
    [pill stroke];
    [evalText drawAtPoint:CGPointMake(CGRectGetMidX(pillRect) - ts.width / 2.0,
                                      CGRectGetMidY(pillRect) - ts.height / 2.0)
           withAttributes:attrs];
}

- (void)drawHangingPieces:(CGContextRef)ctx {
    if (!self.config || !self.config.showHangingPieces) return;
    auto hanging = _board.findHangingPieces();
    if (hanging.empty()) return;
    Color myColor = self.config.whiteAtBottom ? Color::White : Color::Black;
    CGFloat sqSize = self.boardFrame.size.width / 8.0;
    CGFloat cornerLen = MAX(5.0, sqSize * 0.24);
    for (const auto &hp : hanging) {
        if (hp.square < 0 || hp.square >= 64) continue;
        CGRect r = CGRectInset([self rectForSquare:hp.square], 2.5, 2.5);
        BOOL isMine = (hp.color == myColor);
        // Crimson corner brackets for our piece in danger; amber-gold for enemy undefended target
        UIColor *col = isMine
            ? [UIColor colorWithRed:1.0 green:0.20 blue:0.24 alpha:0.90]
            : [UIColor colorWithRed:1.0 green:0.68 blue:0.14 alpha:0.86];
        CGContextSaveGState(ctx);
        CGContextSetStrokeColorWithColor(ctx, col.CGColor);
        CGContextSetLineWidth(ctx, isMine ? 2.4 : 2.0);
        CGContextSetLineCap(ctx, kCGLineCapRound);
        CGFloat x0 = CGRectGetMinX(r), y0 = CGRectGetMinY(r);
        CGFloat x1 = CGRectGetMaxX(r), y1 = CGRectGetMaxY(r);
        // 4 subtle corner L-brackets (never obscures the piece silhouette)
        CGContextMoveToPoint(ctx, x0, y0 + cornerLen); CGContextAddLineToPoint(ctx, x0, y0); CGContextAddLineToPoint(ctx, x0 + cornerLen, y0);
        CGContextMoveToPoint(ctx, x1 - cornerLen, y0); CGContextAddLineToPoint(ctx, x1, y0); CGContextAddLineToPoint(ctx, x1, y0 + cornerLen);
        CGContextMoveToPoint(ctx, x0, y1 - cornerLen); CGContextAddLineToPoint(ctx, x0, y1); CGContextAddLineToPoint(ctx, x0 + cornerLen, y1);
        CGContextMoveToPoint(ctx, x1 - cornerLen, y1); CGContextAddLineToPoint(ctx, x1, y1); CGContextAddLineToPoint(ctx, x1, y1 - cornerLen);
        CGContextStrokePath(ctx);
        CGContextRestoreGState(ctx);
    }
}

- (void)drawThreatArrow:(CGContextRef)ctx {
    if (!self.config || !self.config.showThreatArrow || !_hasThreat || !_threatMove.isValid()) return;
    CGFloat userOpacity = MAX(0.35, MIN(1.0, self.config.arrowOpacity));
    UIColor *threatCol = [UIColor colorWithRed:0.98 green:0.20 blue:0.26 alpha:0.86 * userOpacity];
    CGFloat sqSize = self.boardFrame.size.width / 8.0;
    CGPoint pFrom = [self centerForSquare:_threatMove.from];
    CGPoint pTo   = [self centerForSquare:_threatMove.to];
    CGFloat angle = atan2(pTo.y - pFrom.y, pTo.x - pFrom.x);
    CGFloat headLen = sqSize * 0.32;
    CGFloat lineW = sqSize * 0.115;
    CGPoint pStart = CGPointMake(pFrom.x + sqSize * 0.16 * cos(angle), pFrom.y + sqSize * 0.16 * sin(angle));
    CGPoint pEnd   = CGPointMake(pTo.x - headLen * 0.72 * cos(angle), pTo.y - headLen * 0.72 * sin(angle));

    CGFloat dash[] = {7.0, 5.0};
    CGContextSaveGState(ctx);
    CGContextSetStrokeColorWithColor(ctx, [UIColor colorWithWhite:0.04 alpha:0.50 * userOpacity].CGColor);
    CGContextSetLineWidth(ctx, lineW + 2.8);
    CGContextSetLineCap(ctx, kCGLineCapRound);
    CGContextSetLineDash(ctx, 0, dash, 2);
    CGContextMoveToPoint(ctx, pStart.x, pStart.y);
    CGContextAddLineToPoint(ctx, pEnd.x, pEnd.y);
    CGContextStrokePath(ctx);

    CGContextSetStrokeColorWithColor(ctx, threatCol.CGColor);
    CGContextSetLineWidth(ctx, lineW);
    CGContextMoveToPoint(ctx, pStart.x, pStart.y);
    CGContextAddLineToPoint(ctx, pEnd.x, pEnd.y);
    CGContextStrokePath(ctx);
    CGContextRestoreGState(ctx);

    [self drawDualArrowheadAt:pTo angle:angle headLen:headLen fillColor:threatCol borderAlpha:0.48 * userOpacity ctx:ctx];
}

- (void)drawMoveQualityBadge:(CGContextRef)ctx {
    if (!self.config || !self.config.showMoveQuality || !_hasQualityBadge) return;
    if (_qualityBadge.quality == MoveQuality::None || _qualityBadge.toSquare < 0 || _qualityBadge.toSquare >= 64) return;
    CGRect sqRect = [self rectForSquare:_qualityBadge.toSquare];
    CGFloat sqSize = self.boardFrame.size.width / 8.0;
    CGFloat r = MAX(8.5, MIN(12.5, sqSize * 0.22));
    CGPoint c = CGPointMake(CGRectGetMaxX(sqRect) - r * 0.78, CGRectGetMinY(sqRect) + r * 0.78);
    CGRect circle = CGRectMake(c.x - r, c.y - r, r * 2.0, r * 2.0);

    UIColor *bg = nil;
    switch (_qualityBadge.quality) {
        case MoveQuality::Best:
            bg = [UIColor colorWithRed:0.12 green:0.78 blue:0.44 alpha:0.96]; break;
        case MoveQuality::Great:
            bg = [UIColor colorWithRed:0.16 green:0.72 blue:0.86 alpha:0.96]; break;
        case MoveQuality::Inaccuracy:
            bg = [UIColor colorWithRed:0.92 green:0.74 blue:0.12 alpha:0.96]; break;
        case MoveQuality::Mistake:
            bg = [UIColor colorWithRed:0.95 green:0.50 blue:0.10 alpha:0.96]; break;
        case MoveQuality::Blunder:
        default:
            bg = [UIColor colorWithRed:0.90 green:0.16 blue:0.20 alpha:0.97]; break;
    }

    CGContextSaveGState(ctx);
    CGContextSetFillColorWithColor(ctx, bg.CGColor);
    CGContextFillEllipseInRect(ctx, circle);
    CGContextSetStrokeColorWithColor(ctx, [UIColor colorWithWhite:1.0 alpha:0.90].CGColor);
    CGContextSetLineWidth(ctx, 1.4);
    CGContextStrokeEllipseInRect(ctx, CGRectInset(circle, 0.7, 0.7));

    NSString *sym = [NSString stringWithUTF8String:_qualityBadge.symbol.c_str()] ?: @"!";
    NSDictionary *attrs = @{
        NSFontAttributeName: [UIFont systemFontOfSize:MAX(9.5, r * 1.05) weight:UIFontWeightHeavy],
        NSForegroundColorAttributeName: [UIColor whiteColor]
    };
    CGSize ts = [sym sizeWithAttributes:attrs];
    [sym drawAtPoint:CGPointMake(c.x - ts.width / 2.0, c.y - ts.height / 2.0) withAttributes:attrs];
    CGContextRestoreGState(ctx);
}

- (void)drawRect:(CGRect)rect {
    if ((!_hasAnalysis && !_hasQualityBadge) || !self.config || !self.config.enabled) return;
    if (CGRectIsEmpty(self.boardFrame) || CGRectIsNull(self.boardFrame)) return;
    if (!std::isfinite(self.boardFrame.origin.x) || !std::isfinite(self.boardFrame.origin.y) ||
        !std::isfinite(self.boardFrame.size.width) || !std::isfinite(self.boardFrame.size.height) ||
        self.boardFrame.size.width < 64.0 || self.boardFrame.size.height < 64.0) return;
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (!ctx) return;
    try {
    @try {

    if (_hasAnalysis) {
        [self drawEvalBar:ctx];
        [self drawHangingPieces:ctx];
        [self drawThreatArrow:ctx];

        // Best line last, so the yellow arrow is painted on top. Rank follows the score,
        // not the order Stockfish happened to emit.
        int maxLines = (int)MIN((NSInteger)_analysis.lines.size(), MAX(1, self.config.multiPV));
        int order[5];
        int n = MIN(maxLines, 5);
        for (int i = 0; i < n; ++i) order[i] = i;
        for (int i = 1; i < n; ++i) {
            int key = order[i];
            int j = i - 1;
            auto better = [&](int a, int b) {
                const PVLine &A = _analysis.lines[a];
                const PVLine &B = _analysis.lines[b];
                int sa = A.normalizedCp();
                int sb = B.normalizedCp();
                return sa > sb;
            };
            while (j >= 0 && better(key, order[j])) {
                order[j + 1] = order[j];
                --j;
            }
            order[j + 1] = key;
        }
        BOOL showBadges = (n >= 2);
        for (int draw = n - 1; draw >= 0; --draw) {
            int rank = draw + 1;
            const PVLine &line = _analysis.lines[order[draw]];
            if (line.uciMoves.empty()) continue;
            auto mv = _board.parseUCI(line.uciMoves[0]);
            if (!mv) continue;
            [self drawMove:*mv onBoard:_board rank:rank showRankBadge:showBadges isPVPreview:NO ctx:ctx];
        }

        // Optional PV preview: next 2 plies of best line as subtle dashed arrows
        if (self.config.showPVPreview && !_analysis.lines.empty() && _analysis.lines[0].uciMoves.size() >= 2) {
            ChessBoard sim = _board;
            auto m0 = sim.parseUCI(_analysis.lines[0].uciMoves[0]);
            if (m0) {
                sim = sim.applyMove(*m0);
                for (size_t k = 1; k < _analysis.lines[0].uciMoves.size() && k <= 2; ++k) {
                    auto mk = sim.parseUCI(_analysis.lines[0].uciMoves[k]);
                    if (!mk) break;
                    [self drawMove:*mk onBoard:sim rank:2 showRankBadge:NO isPVPreview:YES ctx:ctx];
                    sim = sim.applyMove(*mk);
                }
            }
        }
    }
    [self drawMoveQualityBadge:ctx];
    } @catch (NSException *e) {
        (void)e;
    }
    } catch (...) {
    }
}

@end

#pragma mark - CDOverlayWindow

@interface CDOverlayWindow ()
@property (nonatomic, strong) CDBoardGraphicsView *boardView;
@property (nonatomic, strong) UIButton *floatingButton;
@property (nonatomic, strong) UIView *floatingStatusDot;
@property (nonatomic, strong) UIVisualEffectView *menuCard;
@property (nonatomic, strong) UIScrollView *menuScrollView;
@property (nonatomic, assign) CGFloat menuContentHeight;
@property (nonatomic, strong) UIVisualEffectView *explainPanel;
@property (nonatomic, strong) UIView *explainAccentBar;
@property (nonatomic, strong) UILabel *explainHeaderLabel;
@property (nonatomic, strong) UILabel *explainBodyLabel;
@property (nonatomic, assign) BOOL explainCollapsed;
@property (nonatomic, assign) BOOL waitingMode;
@property (nonatomic, assign) BOOL menuDismissing;
@property (nonatomic, copy) NSString *lastRenderKey;
@property (nonatomic, strong) UIView *blunderBanner;
@property (nonatomic, strong) UILabel *blunderLabel;
@property (nonatomic, strong) UILabel *toastLabel;
@property (nonatomic, strong) CDConfig *currentConfig;
// Live menu controls
@property (nonatomic, strong) UISwitch *enableSwitch;
@property (nonatomic, strong) UILabel *menuStatusLabel;
@property (nonatomic, strong) UIButton *standbyToggleButton;
@property (nonatomic, strong) UIButton *showHintsButton;
@property (nonatomic, strong) UIButton *fenCopyButton;
@property (nonatomic, strong) UIButton *pgnCopyButton;
@property (nonatomic, strong) UILabel *quickTipLabel;
@property (nonatomic, strong) UIButton *profileBlitzBtn;
@property (nonatomic, strong) UIButton *profileRapidBtn;
@property (nonatomic, strong) UIButton *profileCoachBtn;
@property (nonatomic, strong) UISegmentedControl *presetSeg;
@property (nonatomic, strong) UISlider *eloSlider;
@property (nonatomic, strong) UILabel *eloValueLabel;
@property (nonatomic, strong) UISlider *opacitySlider;
@property (nonatomic, strong) UILabel *opacityValueLabel;
@property (nonatomic, strong) UISegmentedControl *multiPVSeg;
@property (nonatomic, strong) UISegmentedControl *hintSideSeg;
@property (nonatomic, strong) UISegmentedControl *blunderSeg;
@property (nonatomic, strong) UISwitch *explainSwitch;
@property (nonatomic, strong) UISwitch *pvPreviewSwitch;
@property (nonatomic, strong) UISwitch *evalBarSwitch;
@property (nonatomic, strong) UISwitch *threatSwitch;
@property (nonatomic, strong) UISwitch *hangingSwitch;
@property (nonatomic, strong) UISegmentedControl *arrowStyleSeg;
@property (nonatomic, strong) UILabel *menuTitleLabel;
@property (nonatomic, strong) UILabel *presetLabel;
@property (nonatomic, strong) UILabel *multiPVLabel;
@property (nonatomic, strong) UILabel *hintSideLabel;
@property (nonatomic, strong) UILabel *blunderTitleLabel;
@property (nonatomic, strong) UILabel *explainToggleLabel;
@property (nonatomic, strong) UILabel *pvToggleLabel;
@property (nonatomic, strong) UILabel *evalBarToggleLabel;
@property (nonatomic, strong) UILabel *threatToggleLabel;
@property (nonatomic, strong) UILabel *hangingToggleLabel;
@property (nonatomic, strong) UIButton *orientButton;
@property (nonatomic, strong) UIButton *calibrateButton;
@property (nonatomic, strong) UIButton *resyncButton;
@property (nonatomic, assign) NSInteger localizedMenuLang;
@end

@implementation CDOverlayWindow

- (BOOL)canBecomeKeyWindow {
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
        self.waitingMode = NO;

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
    return nil;
}

- (void)setupBoardView {
    self.boardView = [[CDBoardGraphicsView alloc] initWithFrame:self.bounds];
    self.boardView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.rootViewController.view addSubview:self.boardView];
}

- (void)setupFloatingButton {
    CGFloat sz = 48.0;
    CGFloat x = (self.currentConfig.floatingButtonX >= 0) ? self.currentConfig.floatingButtonX : (self.bounds.size.width - sz - 10.0);
    CGFloat y = (self.currentConfig.floatingButtonY >= 0) ? self.currentConfig.floatingButtonY : 92.0;

    self.floatingButton = [UIButton buttonWithType:UIButtonTypeCustom];
    self.floatingButton.frame = CGRectMake(x, y, sz, sz);
    self.floatingButton.layer.cornerRadius = sz / 2.0;
    self.floatingButton.backgroundColor = [UIColor colorWithRed:0.08 green:0.10 blue:0.15 alpha:0.94];
    self.floatingButton.layer.borderWidth = 1.8;
    self.floatingButton.layer.borderColor = [UIColor colorWithRed:0.16 green:0.86 blue:0.66 alpha:0.95].CGColor;
    self.floatingButton.layer.shadowColor = [UIColor blackColor].CGColor;
    self.floatingButton.layer.shadowOpacity = 0.48;
    self.floatingButton.layer.shadowRadius = 7.0;
    self.floatingButton.layer.shadowOffset = CGSizeMake(0, 2);
    self.floatingButton.alpha = 0.62;
    [self.floatingButton setTitle:@"♞" forState:UIControlStateNormal];
    self.floatingButton.titleLabel.font = [UIFont systemFontOfSize:24.0 weight:UIFontWeightBold];
    [self.floatingButton setTitleColor:[UIColor colorWithRed:0.16 green:0.86 blue:0.66 alpha:1.0] forState:UIControlStateNormal];

    // Live status dot (top-right): green = active hints, amber = review mode, gray = standby
    CGFloat dotSz = 11.0;
    self.floatingStatusDot = [[UIView alloc] initWithFrame:CGRectMake(sz - dotSz - 1.0, 1.0, dotSz, dotSz)];
    self.floatingStatusDot.layer.cornerRadius = dotSz / 2.0;
    self.floatingStatusDot.layer.borderWidth = 1.8;
    self.floatingStatusDot.layer.borderColor = [UIColor colorWithRed:0.07 green:0.09 blue:0.14 alpha:1.0].CGColor;
    self.floatingStatusDot.backgroundColor = [UIColor colorWithWhite:0.55 alpha:0.9];
    self.floatingStatusDot.userInteractionEnabled = NO;
    [self.floatingButton addSubview:self.floatingStatusDot];

    [self.floatingButton addTarget:self action:@selector(toggleMenu:) forControlEvents:UIControlEventTouchUpInside];
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleButtonPan:)];
    [self.floatingButton addGestureRecognizer:pan];

    // Long-press (0.38s) directly restores/refreshes hints without opening the menu
    UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handleButtonLongPress:)];
    lp.minimumPressDuration = 0.38;
    [self.floatingButton addGestureRecognizer:lp];

    [self.rootViewController.view addSubview:self.floatingButton];
}

- (void)updateFloatingStatusDot {
    if (!self.floatingStatusDot) return;
    if (self.standbyMode) {
        self.floatingStatusDot.backgroundColor = [UIColor colorWithWhite:0.55 alpha:0.92];
    } else if (self.reviewMode) {
        self.floatingStatusDot.backgroundColor = [UIColor colorWithRed:0.98 green:0.74 blue:0.18 alpha:1.0];
    } else if (self.hintsActive) {
        self.floatingStatusDot.backgroundColor = [UIColor colorWithRed:0.18 green:0.92 blue:0.52 alpha:1.0];
    } else {
        // Active & watching for board / opponent move (not stuck in Standby)
        self.floatingStatusDot.backgroundColor = [UIColor colorWithRed:0.18 green:0.80 blue:0.96 alpha:1.0];
    }
    [self updateMenuStatusLabel];
    [self updateStandbyToggleButton];
}

- (void)setReviewMode:(BOOL)reviewMode {
    if (_reviewMode == reviewMode) return;
    _reviewMode = reviewMode;
    self.lastRenderKey = nil;
    [self updateFloatingStatusDot];
}

- (void)setHintsActive:(BOOL)hintsActive {
    if (_hintsActive == hintsActive) return;
    _hintsActive = hintsActive;
    [self updateFloatingStatusDot];
}

- (void)setStandbyMode:(BOOL)standbyMode {
    if (_standbyMode == standbyMode) return;
    _standbyMode = standbyMode;
    [self updateFloatingStatusDot];
}

- (void)handleButtonLongPress:(UILongPressGestureRecognizer *)lp {
    if (lp.state != UIGestureRecognizerStateBegan) return;
    @try {
        UIImpactFeedbackGenerator *gen = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
        [gen impactOccurred];
        [UIView animateWithDuration:0.12 animations:^{
            self.floatingButton.transform = CGAffineTransformMakeScale(1.16, 1.16);
            self.floatingButton.alpha = 1.0;
        } completion:^(BOOL finished) {
            [UIView animateWithDuration:0.20 animations:^{
                self.floatingButton.transform = CGAffineTransformIdentity;
                self.floatingButton.alpha = self.menuCard.hidden ? 0.62 : 0.96;
            }];
        }];
        if ([self.actionDelegate respondsToSelector:@selector(overlayDidRequestShowHints)]) {
            [self.actionDelegate overlayDidRequestShowHints];
        }
    } @catch (NSException *e) {
        NSLog(@"[ChessDaD] handleButtonLongPress exception guarded: %@", e);
    }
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
        UIEdgeInsets insets = self.safeAreaInsets;
        CGFloat half = self.floatingButton.bounds.size.width / 2.0;
        CGFloat minY = MAX(half + 12.0, insets.top + half + 6.0);
        CGFloat maxY = MIN(self.bounds.size.height - half - 12.0, self.bounds.size.height - insets.bottom - half - 6.0);
        c.x = MAX(half + 6.0 + insets.left, MIN(self.bounds.size.width - half - 6.0 - insets.right, c.x));
        c.y = MAX(minY, MIN(maxY, c.y));
        self.floatingButton.center = c;

        if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled) {
            CGFloat snapX = (c.x < self.bounds.size.width / 2.0) ? (half + 8.0 + insets.left) : (self.bounds.size.width - half - 8.0 - insets.right);
            CGFloat snapY = c.y;
            if (!CGRectIsEmpty(self.boardFrame)) {
                CGRect expandedBoard = CGRectInset(self.boardFrame, -6.0, -6.0);
                if (CGRectContainsPoint(expandedBoard, CGPointMake(snapX, snapY))) {
                    CGFloat aboveY = CGRectGetMinY(self.boardFrame) - half - 10.0;
                    CGFloat belowY = CGRectGetMaxY(self.boardFrame) + half + 10.0;
                    snapY = (fabs(snapY - aboveY) < fabs(snapY - belowY) && aboveY >= minY)
                        ? aboveY
                        : MIN(belowY, maxY);
                }
            }
            [UIView animateWithDuration:0.25 delay:0 usingSpringWithDamping:0.78 initialSpringVelocity:0.4 options:0 animations:^{
                self.floatingButton.center = CGPointMake(snapX, snapY);
                self.floatingButton.alpha = 0.62;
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
    UIBlurEffect *blur = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemChromeMaterialDark];
    self.explainPanel = [[UIVisualEffectView alloc] initWithEffect:blur];
    self.explainPanel.frame = CGRectMake(12.0, 52.0, self.bounds.size.width - 24.0, 108.0);
    self.explainPanel.layer.cornerRadius = 15.0;
    self.explainPanel.clipsToBounds = YES;
    self.explainPanel.layer.borderWidth = 1.0;
    self.explainPanel.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.16].CGColor;
    self.explainPanel.backgroundColor = [UIColor colorWithRed:0.06 green:0.08 blue:0.12 alpha:0.55];
    self.explainPanel.hidden = YES;

    self.explainAccentBar = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.explainPanel.bounds.size.width, 2.5)];
    self.explainAccentBar.backgroundColor = [UIColor colorWithRed:0.16 green:0.86 blue:0.66 alpha:0.95];
    self.explainAccentBar.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [self.explainPanel.contentView addSubview:self.explainAccentBar];

    self.explainHeaderLabel = [[UILabel alloc] initWithFrame:CGRectMake(12, 8, self.explainPanel.bounds.size.width - 24, 22)];
    self.explainHeaderLabel.font = [UIFont monospacedDigitSystemFontOfSize:12.5 weight:UIFontWeightBold];
    self.explainHeaderLabel.textColor = [UIColor colorWithRed:0.20 green:0.92 blue:0.70 alpha:1.0];
    self.explainHeaderLabel.adjustsFontSizeToFitWidth = YES;
    self.explainHeaderLabel.minimumScaleFactor = 0.80;
    [self.explainPanel.contentView addSubview:self.explainHeaderLabel];

    self.explainBodyLabel = [[UILabel alloc] initWithFrame:CGRectMake(12, 32, self.explainPanel.bounds.size.width - 24, 70)];
    self.explainBodyLabel.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightMedium];
    self.explainBodyLabel.textColor = [UIColor colorWithWhite:0.95 alpha:1.0];
    self.explainBodyLabel.numberOfLines = 4;
    self.explainBodyLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [self.explainPanel.contentView addSubview:self.explainBodyLabel];

    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(toggleExplainCollapse)];
    [self.explainPanel addGestureRecognizer:tap];
    [self.rootViewController.view addSubview:self.explainPanel];
}

- (void)layoutExplainPanel {
    if (!self.explainPanel) return;
    UIEdgeInsets insets = self.safeAreaInsets;
    CGFloat topMargin = MAX(48.0, insets.top + 6.0);
    CGFloat botMargin = MAX(32.0, insets.bottom + 8.0);
    CGFloat panelW = MAX(200.0, self.bounds.size.width - 24.0 - insets.left - insets.right);
    CGFloat px = 12.0 + insets.left;
    CGFloat panelH = (self.explainCollapsed || self.waitingMode) ? 36.0 : 108.0;
    CGFloat py = (self.currentConfig && self.currentConfig.panelPosition == 1)
        ? (self.bounds.size.height - panelH - botMargin)
        : topMargin;

    // Avoid overlapping the detected board rect if possible
    if (!CGRectIsEmpty(self.boardFrame)) {
        CGRect candidate = CGRectMake(px, py, panelW, panelH);
        if (CGRectIntersectsRect(candidate, CGRectInset(self.boardFrame, -2.0, -2.0))) {
            CGFloat altTop = topMargin;
            CGFloat altBottom = self.bounds.size.height - panelH - botMargin;
            CGRect topRect = CGRectMake(px, altTop, panelW, panelH);
            CGRect botRect = CGRectMake(px, altBottom, panelW, panelH);
            if (!CGRectIntersectsRect(botRect, self.boardFrame) && (self.currentConfig.panelPosition == 0)) {
                py = altBottom;
            } else if (!CGRectIntersectsRect(topRect, self.boardFrame)) {
                py = altTop;
            }
        }
    }

    self.explainPanel.frame = CGRectMake(px, py, panelW, panelH);
    self.explainHeaderLabel.frame = CGRectMake(12.0, 8.0, panelW - 24.0, 22.0);
    self.explainBodyLabel.frame = CGRectMake(12.0, 32.0, panelW - 24.0, MAX(0.0, panelH - 38.0));
    self.explainBodyLabel.alpha = (self.explainCollapsed || self.waitingMode) ? 0.0 : 1.0;
}

- (void)toggleExplainCollapse {
    if (self.waitingMode) return;
    self.explainCollapsed = !self.explainCollapsed;
    [UIView animateWithDuration:0.2 animations:^{
        [self layoutExplainPanel];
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
    self.toastLabel.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.90];
    self.toastLabel.textColor = [UIColor whiteColor];
    self.toastLabel.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightSemibold];
    self.toastLabel.textAlignment = NSTextAlignmentCenter;
    self.toastLabel.layer.cornerRadius = 10.0;
    self.toastLabel.clipsToBounds = YES;
    self.toastLabel.alpha = 0.0;
    [self.rootViewController.view addSubview:self.toastLabel];
}

- (void)setupLiveMenuCard {
    CGFloat cardW = MIN(356.0, self.bounds.size.width - 24.0);
    UIBlurEffect *blur = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemChromeMaterialDark];
    self.menuCard = [[UIVisualEffectView alloc] initWithEffect:blur];
    self.menuCard.layer.cornerRadius = 22.0;
    self.menuCard.clipsToBounds = YES;
    self.menuCard.layer.borderWidth = 1.0;
    self.menuCard.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.18].CGColor;
    self.menuCard.hidden = YES;

    self.menuScrollView = [[UIScrollView alloc] initWithFrame:CGRectZero];
    self.menuScrollView.showsVerticalScrollIndicator = NO;
    self.menuScrollView.alwaysBounceVertical = NO;
    [self.menuCard.contentView addSubview:self.menuScrollView];

    UIView *cv = self.menuScrollView;
    BOOL ar = (self.currentConfig.language == 0);
    self.localizedMenuLang = self.currentConfig.language;
    CGFloat y = 14.0;

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(16, y, cardW - 84, 24)];
    title.text = ar ? @"♞ ChessDaD — تحكم مباشر" : @"♞ ChessDaD — Live Controls";
    title.font = [UIFont systemFontOfSize:16.0 weight:UIFontWeightBold];
    title.textColor = [UIColor whiteColor];
    [cv addSubview:title];
    self.menuTitleLabel = title;

    self.enableSwitch = [[UISwitch alloc] initWithFrame:CGRectMake(cardW - 66, y - 3, 50, 30)];
    self.enableSwitch.onTintColor = [UIColor colorWithRed:0.16 green:0.86 blue:0.66 alpha:1.0];
    [self.enableSwitch addTarget:self action:@selector(menuControlChanged:) forControlEvents:UIControlEventValueChanged];
    [cv addSubview:self.enableSwitch];
    y += 26.0;

    // Live / Review + Detected Bottom Side + Thermal HUD status pill
    self.menuStatusLabel = [[UILabel alloc] initWithFrame:CGRectMake(16, y, cardW - 32, 18)];
    self.menuStatusLabel.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightSemibold];
    self.menuStatusLabel.textColor = [UIColor colorWithRed:0.24 green:0.92 blue:0.68 alpha:1.0];
    self.menuStatusLabel.adjustsFontSizeToFitWidth = YES;
    self.menuStatusLabel.minimumScaleFactor = 0.80;
    [cv addSubview:self.menuStatusLabel];
    y += 22.0;

    // Explicit Standby <-> Live Active mode toggle button
    UIButton *standbyBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    standbyBtn.frame = CGRectMake(16, y, cardW - 32, 34);
    standbyBtn.layer.cornerRadius = 11.0;
    standbyBtn.layer.borderWidth = 1.2;
    standbyBtn.titleLabel.font = [UIFont systemFontOfSize:12.8 weight:UIFontWeightBold];
    standbyBtn.titleLabel.adjustsFontSizeToFitWidth = YES;
    standbyBtn.titleLabel.minimumScaleFactor = 0.80;
    [standbyBtn addTarget:self action:@selector(onStandbyToggleTap) forControlEvents:UIControlEventTouchUpInside];
    [cv addSubview:standbyBtn];
    self.standbyToggleButton = standbyBtn;
    [self updateStandbyToggleButton];
    y += 38.0;

    // Prominent Show / Refresh Hints button + Quick Copy FEN / PGN pills
    UIButton *showBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    showBtn.frame = CGRectMake(16, y, cardW - 32, 36);
    showBtn.backgroundColor = [UIColor colorWithRed:0.16 green:0.86 blue:0.66 alpha:0.92];
    showBtn.layer.cornerRadius = 11.0;
    [showBtn setTitle:ar ? @"⚡ إظهار / تحديث التلميحات" : @"⚡ Show / Refresh Hints" forState:UIControlStateNormal];
    [showBtn setTitleColor:[UIColor colorWithRed:0.04 green:0.07 blue:0.10 alpha:1.0] forState:UIControlStateNormal];
    showBtn.titleLabel.font = [UIFont systemFontOfSize:13.5 weight:UIFontWeightBold];
    [showBtn addTarget:self action:@selector(onShowHintsTap) forControlEvents:UIControlEventTouchUpInside];
    [cv addSubview:showBtn];
    self.showHintsButton = showBtn;
    y += 40.0;

    CGFloat copyW = (cardW - 38.0) / 2.0;
    self.fenCopyButton = [self makeActionButton:ar ? @"📋 نسخ FEN" : @"📋 Copy FEN" frame:CGRectMake(16, y, copyW, 30) action:@selector(onCopyFENTap)];
    self.pgnCopyButton = [self makeActionButton:ar ? @"📜 نسخ PGN" : @"📜 Copy PGN" frame:CGRectMake(22 + copyW, y, copyW, 30) action:@selector(onCopyPGNTap)];
    [cv addSubview:self.fenCopyButton];
    [cv addSubview:self.pgnCopyButton];
    y += 33.0;

    self.quickTipLabel = [[UILabel alloc] initWithFrame:CGRectMake(16, y, cardW - 32, 13)];
    self.quickTipLabel.text = ar ? @"تلميح: اضغط مطوّلاً على زر ♞ لإظهار التلميحات فوراً" : @"Tip: long-press ♞ anytime to restore hints";
    self.quickTipLabel.font = [UIFont systemFontOfSize:9.8 weight:UIFontWeightMedium];
    self.quickTipLabel.textColor = [UIColor colorWithWhite:0.68 alpha:1.0];
    self.quickTipLabel.textAlignment = NSTextAlignmentCenter;
    [cv addSubview:self.quickTipLabel];
    y += 17.0;

    // One-tap Quick Profiles row (Blitz / Rapid / Coach)
    CGFloat profW = (cardW - 44.0) / 3.0;
    self.profileBlitzBtn = [self makeActionButton:ar ? @"⚡ بليتز" : @"⚡ Blitz" frame:CGRectMake(16, y, profW, 28) action:@selector(onProfileBlitzTap)];
    self.profileRapidBtn = [self makeActionButton:ar ? @"🎯 رابيد" : @"🎯 Rapid" frame:CGRectMake(22 + profW, y, profW, 28) action:@selector(onProfileRapidTap)];
    self.profileCoachBtn = [self makeActionButton:ar ? @"🎓 تدريب" : @"🎓 Coach" frame:CGRectMake(28 + profW * 2, y, profW, 28) action:@selector(onProfileCoachTap)];
    [cv addSubview:self.profileBlitzBtn];
    [cv addSubview:self.profileRapidBtn];
    [cv addSubview:self.profileCoachBtn];
    y += 34.0;

    // Preset
    UILabel *pLbl = [[UILabel alloc] initWithFrame:CGRectMake(16, y, cardW - 32, 15)];
    pLbl.text = ar ? @"وضع القوة والدقة:" : @"Strength & Accuracy Preset:";
    pLbl.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightSemibold];
    pLbl.textColor = [UIColor colorWithWhite:0.78 alpha:1.0];
    [cv addSubview:pLbl];
    self.presetLabel = pLbl;
    y += 17.0;

    self.presetSeg = [[UISegmentedControl alloc] initWithItems:ar
        ? @[@"متوازن", @"سريع", @"أقصى دقة", @"تدريب"]
        : @[@"Balanced", @"Fast", @"Max Acc", @"Train"]];
    self.presetSeg.frame = CGRectMake(16, y, cardW - 32, 27);
    [self.presetSeg addTarget:self action:@selector(menuControlChanged:) forControlEvents:UIControlEventValueChanged];
    [cv addSubview:self.presetSeg];
    y += 32.0;

    // Training Elo slider (preview label live while dragging, commit engine config on touch-up)
    self.eloValueLabel = [[UILabel alloc] initWithFrame:CGRectMake(16, y, cardW - 32, 15)];
    self.eloValueLabel.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightMedium];
    self.eloValueLabel.textColor = [UIColor colorWithWhite:0.82 alpha:1.0];
    [cv addSubview:self.eloValueLabel];
    y += 15.0;

    self.eloSlider = [[UISlider alloc] initWithFrame:CGRectMake(16, y, cardW - 32, 22)];
    self.eloSlider.minimumValue = 1320;
    self.eloSlider.maximumValue = 3190;
    self.eloSlider.minimumTrackTintColor = [UIColor colorWithRed:0.16 green:0.86 blue:0.66 alpha:1.0];
    [self.eloSlider addTarget:self action:@selector(eloSliderPreviewChanged:) forControlEvents:UIControlEventValueChanged];
    [self.eloSlider addTarget:self action:@selector(menuControlChanged:)
             forControlEvents:(UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel)];
    [cv addSubview:self.eloSlider];
    y += 28.0;

    // Arrow Opacity slider (instant live visual preview — never restarts Stockfish)
    self.opacityValueLabel = [[UILabel alloc] initWithFrame:CGRectMake(16, y, cardW - 32, 15)];
    self.opacityValueLabel.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightMedium];
    self.opacityValueLabel.textColor = [UIColor colorWithWhite:0.82 alpha:1.0];
    [cv addSubview:self.opacityValueLabel];
    y += 15.0;

    self.opacitySlider = [[UISlider alloc] initWithFrame:CGRectMake(16, y, cardW - 32, 22)];
    self.opacitySlider.minimumValue = 0.35;
    self.opacitySlider.maximumValue = 1.00;
    self.opacitySlider.minimumTrackTintColor = [UIColor colorWithRed:0.16 green:0.86 blue:0.66 alpha:1.0];
    [self.opacitySlider addTarget:self action:@selector(opacitySliderChanged:) forControlEvents:UIControlEventValueChanged];
    [self.opacitySlider addTarget:self action:@selector(opacitySliderCommitted:)
                 forControlEvents:(UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel)];
    [cv addSubview:self.opacitySlider];
    y += 28.0;

    // MultiPV lines
    UILabel *mLbl = [[UILabel alloc] initWithFrame:CGRectMake(16, y, cardW - 32, 15)];
    mLbl.text = ar ? @"عدد النقلات المقترحة (MultiPV):" : @"Suggested Lines (MultiPV):";
    mLbl.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightSemibold];
    mLbl.textColor = [UIColor colorWithWhite:0.78 alpha:1.0];
    [cv addSubview:mLbl];
    self.multiPVLabel = mLbl;
    y += 17.0;

    self.multiPVSeg = [[UISegmentedControl alloc] initWithItems:@[@"1", @"2", @"3"]];
    self.multiPVSeg.frame = CGRectMake(16, y, cardW - 32, 26);
    [self.multiPVSeg addTarget:self action:@selector(menuControlChanged:) forControlEvents:UIControlEventValueChanged];
    [cv addSubview:self.multiPVSeg];
    y += 31.0;

    // Hint Side (Both / My Side / White / Black)
    UILabel *hLbl = [[UILabel alloc] initWithFrame:CGRectMake(16, y, cardW - 32, 15)];
    hLbl.text = ar ? @"جهة التلميحات:" : @"Hint Side:";
    hLbl.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightSemibold];
    hLbl.textColor = [UIColor colorWithWhite:0.78 alpha:1.0];
    [cv addSubview:hLbl];
    self.hintSideLabel = hLbl;
    y += 17.0;

    self.hintSideSeg = [[UISegmentedControl alloc] initWithItems:ar
        ? @[@"الكل", @"جهتي", @"الأبيض", @"الأسود"]
        : @[@"Both", @"My Side", @"White", @"Black"]];
    self.hintSideSeg.frame = CGRectMake(16, y, cardW - 32, 26);
    [self.hintSideSeg addTarget:self action:@selector(menuControlChanged:) forControlEvents:UIControlEventValueChanged];
    [cv addSubview:self.hintSideSeg];
    y += 31.0;

    // Blunder sensitivity
    UILabel *bLbl = [[UILabel alloc] initWithFrame:CGRectMake(16, y, cardW - 32, 15)];
    bLbl.text = ar ? @"حساسية تحذير الأخطاء:" : @"Pre-Move Blunder Warning:";
    bLbl.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightSemibold];
    bLbl.textColor = [UIColor colorWithWhite:0.78 alpha:1.0];
    [cv addSubview:bLbl];
    self.blunderTitleLabel = bLbl;
    y += 17.0;

    self.blunderSeg = [[UISegmentedControl alloc] initWithItems:ar
        ? @[@"إيقاف", @"صارم", @"عادي", @"فادح"]
        : @[@"Off", @"Strict", @"Normal", @"Blunder"]];
    self.blunderSeg.frame = CGRectMake(16, y, cardW - 32, 26);
    [self.blunderSeg addTarget:self action:@selector(menuControlChanged:) forControlEvents:UIControlEventValueChanged];
    [cv addSubview:self.blunderSeg];
    y += 31.0;

    // Arrow style
    self.arrowStyleSeg = [[UISegmentedControl alloc] initWithItems:ar
        ? @[@"كلاسيكي", @"نيون", @"بسيط"]
        : @[@"Classic", @"Neon", @"Minimal"]];
    self.arrowStyleSeg.frame = CGRectMake(16, y, cardW - 32, 26);
    [self.arrowStyleSeg addTarget:self action:@selector(menuControlChanged:) forControlEvents:UIControlEventValueChanged];
    [cv addSubview:self.arrowStyleSeg];
    y += 32.0;

    // Visual toggle switches row 1: Explain Panel + PV Preview
    CGFloat halfW = (cardW - 32.0) / 2.0;
    UILabel *exLbl = [[UILabel alloc] initWithFrame:CGRectMake(16, y + 4, halfW - 50, 20)];
    exLbl.text = ar ? @"لوحة الشرح" : @"Explain Panel";
    exLbl.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightMedium];
    exLbl.textColor = [UIColor whiteColor];
    [cv addSubview:exLbl];
    self.explainToggleLabel = exLbl;

    self.explainSwitch = [[UISwitch alloc] initWithFrame:CGRectMake(16 + halfW - 52, y, 50, 30)];
    self.explainSwitch.transform = CGAffineTransformMakeScale(0.76, 0.76);
    [self.explainSwitch addTarget:self action:@selector(menuControlChanged:) forControlEvents:UIControlEventValueChanged];
    [cv addSubview:self.explainSwitch];

    UILabel *pvLbl = [[UILabel alloc] initWithFrame:CGRectMake(16 + halfW + 4, y + 4, halfW - 54, 20)];
    pvLbl.text = ar ? @"مسار PV" : @"PV Preview";
    pvLbl.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightMedium];
    pvLbl.textColor = [UIColor whiteColor];
    [cv addSubview:pvLbl];
    self.pvToggleLabel = pvLbl;

    self.pvPreviewSwitch = [[UISwitch alloc] initWithFrame:CGRectMake(cardW - 62, y, 50, 30)];
    self.pvPreviewSwitch.transform = CGAffineTransformMakeScale(0.76, 0.76);
    [self.pvPreviewSwitch addTarget:self action:@selector(menuControlChanged:) forControlEvents:UIControlEventValueChanged];
    [cv addSubview:self.pvPreviewSwitch];
    y += 30.0;

    // Visual toggle switches row 2: Threat Arrow + Hanging Pieces
    UILabel *thLbl = [[UILabel alloc] initWithFrame:CGRectMake(16, y + 4, halfW - 50, 20)];
    thLbl.text = ar ? @"سهم التهديد" : @"Threat Arrow";
    thLbl.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightMedium];
    thLbl.textColor = [UIColor whiteColor];
    [cv addSubview:thLbl];
    self.threatToggleLabel = thLbl;

    self.threatSwitch = [[UISwitch alloc] initWithFrame:CGRectMake(16 + halfW - 52, y, 50, 30)];
    self.threatSwitch.transform = CGAffineTransformMakeScale(0.76, 0.76);
    [self.threatSwitch addTarget:self action:@selector(menuControlChanged:) forControlEvents:UIControlEventValueChanged];
    [cv addSubview:self.threatSwitch];

    UILabel *hgLbl = [[UILabel alloc] initWithFrame:CGRectMake(16 + halfW + 4, y + 4, halfW - 54, 20)];
    hgLbl.text = ar ? @"قطع معلّقة" : @"Hanging Pieces";
    hgLbl.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightMedium];
    hgLbl.textColor = [UIColor whiteColor];
    [cv addSubview:hgLbl];
    self.hangingToggleLabel = hgLbl;

    self.hangingSwitch = [[UISwitch alloc] initWithFrame:CGRectMake(cardW - 62, y, 50, 30)];
    self.hangingSwitch.transform = CGAffineTransformMakeScale(0.76, 0.76);
    [self.hangingSwitch addTarget:self action:@selector(menuControlChanged:) forControlEvents:UIControlEventValueChanged];
    [cv addSubview:self.hangingSwitch];
    y += 30.0;

    // Visual toggle row 3: Eval Bar
    UILabel *ebLbl = [[UILabel alloc] initWithFrame:CGRectMake(16, y + 4, cardW - 92, 20)];
    ebLbl.text = ar ? @"شريط التقييم (Eval Bar)" : @"Evaluation Bar";
    ebLbl.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightMedium];
    ebLbl.textColor = [UIColor whiteColor];
    [cv addSubview:ebLbl];
    self.evalBarToggleLabel = ebLbl;

    self.evalBarSwitch = [[UISwitch alloc] initWithFrame:CGRectMake(cardW - 62, y, 50, 30)];
    self.evalBarSwitch.transform = CGAffineTransformMakeScale(0.76, 0.76);
    [self.evalBarSwitch addTarget:self action:@selector(menuControlChanged:) forControlEvents:UIControlEventValueChanged];
    [cv addSubview:self.evalBarSwitch];
    y += 34.0;

    // Action buttons row: Flip Side / Calibrate / Re-sync
    CGFloat btnW = (cardW - 44.0) / 3.0;
    UIButton *orientBtn = [self makeActionButton:ar ? @"تبديل الجهة ♔/♚" : @"Flip ♔/♚" frame:CGRectMake(16, y, btnW, 35) action:@selector(onOrientTap)];
    UIButton *calBtn    = [self makeActionButton:ar ? @"معايرة" : @"Calibrate"         frame:CGRectMake(22 + btnW, y, btnW, 35) action:@selector(onCalibrateTap)];
    UIButton *syncBtn   = [self makeActionButton:ar ? @"مزامنة" : @"Re-sync"           frame:CGRectMake(28 + btnW * 2, y, btnW, 35) action:@selector(onResyncTap)];
    self.orientButton = orientBtn;
    self.calibrateButton = calBtn;
    self.resyncButton = syncBtn;
    [cv addSubview:orientBtn];
    [cv addSubview:calBtn];
    [cv addSubview:syncBtn];
    y += 49.0;

    self.menuContentHeight = y;
    [self layoutMenuCard];
    [self updateMenuStatusLabel];
    [self.rootViewController.view addSubview:self.menuCard];
}

- (void)layoutMenuCard {
    if (!self.menuCard || !self.menuScrollView) return;
    UIEdgeInsets insets = self.safeAreaInsets;
    CGFloat cardW = MIN(356.0, self.bounds.size.width - 24.0);
    CGFloat availH = MAX(300.0, self.bounds.size.height - insets.top - insets.bottom - 36.0);
    CGFloat cardH = MIN(self.menuContentHeight, availH);
    CGFloat cardY = MAX(insets.top + 14.0, (self.bounds.size.height - cardH) / 2.0);
    self.menuCard.frame = CGRectMake((self.bounds.size.width - cardW) / 2.0, cardY, cardW, cardH);
    self.menuScrollView.frame = self.menuCard.bounds;
    self.menuScrollView.contentSize = CGSizeMake(cardW, self.menuContentHeight);
}

- (void)updateStandbyToggleButton {
    if (!self.standbyToggleButton) return;
    CDConfig *cfg = self.currentConfig ?: [CDConfig sharedConfig];
    BOOL ar = (!cfg || cfg.language == 0);
    if (self.standbyMode) {
        [self.standbyToggleButton setTitle:ar ? @"▶ تفعيل فوري (خروج من Standby)" : @"▶ Activate Live (Exit Standby)"
                                  forState:UIControlStateNormal];
        [self.standbyToggleButton setTitleColor:[UIColor colorWithRed:0.04 green:0.07 blue:0.10 alpha:1.0]
                                       forState:UIControlStateNormal];
        self.standbyToggleButton.backgroundColor = [UIColor colorWithRed:0.98 green:0.74 blue:0.18 alpha:0.95];
        self.standbyToggleButton.layer.borderColor = [UIColor colorWithRed:1.0 green:0.86 blue:0.42 alpha:0.95].CGColor;
    } else {
        [self.standbyToggleButton setTitle:ar ? @"⏸ الوضع نشط — تحويل للانتظار (Standby)" : @"⏸ Active Mode — Switch to Standby"
                                  forState:UIControlStateNormal];
        [self.standbyToggleButton setTitleColor:[UIColor whiteColor]
                                       forState:UIControlStateNormal];
        self.standbyToggleButton.backgroundColor = [UIColor colorWithRed:0.12 green:0.56 blue:0.38 alpha:0.36];
        self.standbyToggleButton.layer.borderColor = [UIColor colorWithRed:0.20 green:0.90 blue:0.56 alpha:0.78].CGColor;
    }
}

- (void)updateMenuStatusLabel {
    if (!self.menuStatusLabel) return;
    CDConfig *cfg = self.currentConfig ?: [CDConfig sharedConfig];
    BOOL ar = (!cfg || cfg.language == 0);
    BOOL wab = (!cfg || cfg.whiteAtBottom);
    NSString *modeStr = self.standbyMode
        ? (ar ? @"⏸ انتظار (Standby)" : @"⏸ Standby")
        : (self.reviewMode
            ? (ar ? @"↺ مراجعة" : @"↺ Review")
            : (self.hintsActive
                ? (ar ? @"● مباشر" : @"● Live")
                : (ar ? @"◉ نشط (يراقب الرقعة)" : @"◉ Active (Watching)")));
    NSString *sideStr = wab
        ? (ar ? @"جهتي: أبيض ♔" : @"Side: White ♔")
        : (ar ? @"جهتي: أسود ♚" : @"Side: Black ♚");
    NSProcessInfoThermalState th = NSProcessInfo.processInfo.thermalState;
    NSString *thStr = @"";
    if (th == NSProcessInfoThermalStateCritical) {
        thStr = ar ? @"  •  🔥 حار جداً" : @"  •  🔥 Hot";
    } else if (th == NSProcessInfoThermalStateSerious) {
        thStr = ar ? @"  •  🌡️ دافئ" : @"  •  🌡️ Warm";
    }
    self.menuStatusLabel.text = [NSString stringWithFormat:@"%@  •  %@%@", modeStr, sideStr, thStr];
    if (th >= NSProcessInfoThermalStateSerious) {
        self.menuStatusLabel.textColor = [UIColor colorWithRed:1.0 green:0.46 blue:0.24 alpha:1.0];
    } else if (self.standbyMode) {
        self.menuStatusLabel.textColor = [UIColor colorWithWhite:0.72 alpha:1.0];
    } else if (self.reviewMode) {
        self.menuStatusLabel.textColor = [UIColor colorWithRed:0.98 green:0.76 blue:0.22 alpha:1.0];
    } else if (self.hintsActive) {
        self.menuStatusLabel.textColor = [UIColor colorWithRed:0.22 green:0.94 blue:0.62 alpha:1.0];
    } else {
        self.menuStatusLabel.textColor = [UIColor colorWithRed:0.26 green:0.84 blue:0.98 alpha:1.0];
    }
}

- (UIButton *)makeActionButton:(NSString *)title frame:(CGRect)frame action:(SEL)sel {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    b.frame = frame;
    b.backgroundColor = [UIColor colorWithRed:0.16 green:0.86 blue:0.66 alpha:0.22];
    b.layer.cornerRadius = 10.0;
    b.layer.borderWidth = 1.0;
    b.layer.borderColor = [UIColor colorWithRed:0.16 green:0.86 blue:0.66 alpha:0.65].CGColor;
    [b setTitle:title forState:UIControlStateNormal];
    [b setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightSemibold];
    b.titleLabel.adjustsFontSizeToFitWidth = YES;
    b.titleLabel.minimumScaleFactor = 0.80;
    [b addTarget:self action:sel forControlEvents:UIControlEventTouchUpInside];
    return b;
}

- (void)toggleMenu:(id)sender {
    @try {
        BOOL willShow = self.menuCard.hidden;
        if (sender) {
            if ([self.actionDelegate respondsToSelector:@selector(overlayDidTapFloatingButton:)]) {
                [self.actionDelegate overlayDidTapFloatingButton:willShow];
            } else if ([self.actionDelegate respondsToSelector:@selector(overlayDidTapFloatingButton)]) {
                [self.actionDelegate overlayDidTapFloatingButton];
            }
        }
        if (!self.currentConfig || !self.currentConfig.enabled) {
            self.menuCard.hidden = YES;
            self.floatingButton.hidden = YES;
            self.menuDismissing = NO;
            self.hidden = YES;
            return;
        }
        if (willShow) {
            [self layoutMenuCard];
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
                self.floatingButton.alpha = 0.62;
            } completion:^(BOOL finished) {
                self.menuCard.hidden = YES;
                self.menuDismissing = NO;
            }];
        }
    } @catch (NSException *e) {
        NSLog(@"[ChessDaD] toggleMenu exception guarded: %@", e);
    }
}

- (void)localizeMenuForLanguage:(NSInteger)lang {
    if (self.localizedMenuLang == lang) return;
    self.localizedMenuLang = lang;
    BOOL ar = (lang == 0);
    self.menuTitleLabel.text = ar ? @"♞ ChessDaD — تحكم مباشر" : @"♞ ChessDaD — Live Controls";
    [self.showHintsButton setTitle:ar ? @"⚡ إظهار / تحديث التلميحات" : @"⚡ Show / Refresh Hints" forState:UIControlStateNormal];
    [self.fenCopyButton setTitle:ar ? @"📋 نسخ FEN" : @"📋 Copy FEN" forState:UIControlStateNormal];
    [self.pgnCopyButton setTitle:ar ? @"📜 نسخ PGN" : @"📜 Copy PGN" forState:UIControlStateNormal];
    self.quickTipLabel.text = ar ? @"تلميح: اضغط مطوّلاً على زر ♞ لإظهار التلميحات فوراً" : @"Tip: long-press ♞ anytime to restore hints";
    [self.profileBlitzBtn setTitle:ar ? @"⚡ بليتز" : @"⚡ Blitz" forState:UIControlStateNormal];
    [self.profileRapidBtn setTitle:ar ? @"🎯 رابيد" : @"🎯 Rapid" forState:UIControlStateNormal];
    [self.profileCoachBtn setTitle:ar ? @"🎓 تدريب" : @"🎓 Coach" forState:UIControlStateNormal];
    self.presetLabel.text = ar ? @"وضع القوة والدقة:" : @"Strength & Accuracy Preset:";
    NSArray<NSString *> *presets = ar ? @[@"متوازن", @"سريع", @"أقصى دقة", @"تدريب"] : @[@"Balanced", @"Fast", @"Max Acc", @"Train"];
    for (NSUInteger i = 0; i < presets.count && i < self.presetSeg.numberOfSegments; ++i) {
        [self.presetSeg setTitle:presets[i] forSegmentAtIndex:i];
    }
    self.multiPVLabel.text = ar ? @"عدد النقلات المقترحة (MultiPV):" : @"Suggested Lines (MultiPV):";
    NSArray<NSString *> *sides = ar ? @[@"الكل", @"جهتي", @"الأبيض", @"الأسود"] : @[@"Both", @"My Side", @"White", @"Black"];
    for (NSUInteger i = 0; i < sides.count && i < self.hintSideSeg.numberOfSegments; ++i) {
        [self.hintSideSeg setTitle:sides[i] forSegmentAtIndex:i];
    }
    self.hintSideLabel.text = ar ? @"جهة التلميحات:" : @"Hint Side:";
    self.blunderTitleLabel.text = ar ? @"حساسية تحذير الأخطاء:" : @"Pre-Move Blunder Warning:";
    NSArray<NSString *> *blunders = ar ? @[@"إيقاف", @"صارم", @"عادي", @"فادح"] : @[@"Off", @"Strict", @"Normal", @"Blunder"];
    for (NSUInteger i = 0; i < blunders.count && i < self.blunderSeg.numberOfSegments; ++i) {
        [self.blunderSeg setTitle:blunders[i] forSegmentAtIndex:i];
    }
    NSArray<NSString *> *arrows = ar ? @[@"كلاسيكي", @"نيون", @"بسيط"] : @[@"Classic", @"Neon", @"Minimal"];
    for (NSUInteger i = 0; i < arrows.count && i < self.arrowStyleSeg.numberOfSegments; ++i) {
        [self.arrowStyleSeg setTitle:arrows[i] forSegmentAtIndex:i];
    }
    self.explainToggleLabel.text = ar ? @"لوحة الشرح" : @"Explain Panel";
    self.pvToggleLabel.text = ar ? @"مسار PV" : @"PV Preview";
    self.threatToggleLabel.text = ar ? @"سهم التهديد" : @"Threat Arrow";
    self.hangingToggleLabel.text = ar ? @"قطع معلّقة" : @"Hanging Pieces";
    self.evalBarToggleLabel.text = ar ? @"شريط التقييم (Eval Bar)" : @"Evaluation Bar";
    [self.orientButton setTitle:ar ? @"تبديل الجهة ♔/♚" : @"Flip ♔/♚" forState:UIControlStateNormal];
    [self.calibrateButton setTitle:ar ? @"معايرة" : @"Calibrate" forState:UIControlStateNormal];
    [self.resyncButton setTitle:ar ? @"مزامنة" : @"Re-sync" forState:UIControlStateNormal];
    [self updateMenuStatusLabel];
    [self updateStandbyToggleButton];
}

- (void)syncMenuFromConfig:(CDConfig *)cfg {
    @try {
        if (!cfg) return;
        [self localizeMenuForLanguage:cfg.language];
        self.enableSwitch.on = cfg.enabled;
        self.presetSeg.selectedSegmentIndex = MAX(0, MIN(3, (NSInteger)cfg.preset));
        BOOL isTraining = (cfg.preset == CDEnginePresetTrainingElo);
        self.eloSlider.enabled = isTraining;
        self.eloSlider.alpha = isTraining ? 1.0 : 0.45;
        self.eloSlider.value = (float)MAX(1320, MIN(3190, cfg.trainingElo));
        BOOL ar = (cfg.language == 0);
        self.eloValueLabel.text = isTraining
            ? (ar ? [NSString stringWithFormat:@"مستوى التدريب (Elo): %ld", (long)cfg.trainingElo]
                  : [NSString stringWithFormat:@"Training Strength (Elo): %ld", (long)cfg.trainingElo])
            : (ar ? [NSString stringWithFormat:@"مستوى التدريب (Elo): %ld (فعّل «تدريب»)", (long)cfg.trainingElo]
                  : [NSString stringWithFormat:@"Training Strength (Elo): %ld (select Train)", (long)cfg.trainingElo]);
        CGFloat op = MAX(0.35, MIN(1.0, cfg.arrowOpacity));
        self.opacitySlider.value = (float)op;
        self.opacityValueLabel.text = ar
            ? [NSString stringWithFormat:@"شفافية الأسهم: %d%%", (int)round(op * 100.0)]
            : [NSString stringWithFormat:@"Arrow Opacity: %d%%", (int)round(op * 100.0)];
        self.multiPVSeg.selectedSegmentIndex = MAX(0, MIN(2, cfg.multiPV - 1));
        self.hintSideSeg.selectedSegmentIndex = MAX(0, MIN(3, (NSInteger)cfg.hintSide));
        self.blunderSeg.selectedSegmentIndex = MAX(0, MIN(3, (NSInteger)cfg.blunderSensitivity));
        self.arrowStyleSeg.selectedSegmentIndex = MAX(0, MIN(2, (NSInteger)cfg.arrowStyle));
        self.explainSwitch.on = cfg.showExplanationPanel;
        self.pvPreviewSwitch.on = cfg.showPVPreview;
        self.threatSwitch.on = cfg.showThreatArrow;
        self.hangingSwitch.on = cfg.showHangingPieces;
        self.evalBarSwitch.on = cfg.showEvalBar;
        [self updateMenuStatusLabel];
        [self updateStandbyToggleButton];
    } @catch (NSException *e) {
        NSLog(@"[ChessDaD] syncMenuFromConfig exception guarded: %@", e);
    }
}

- (void)eloSliderPreviewChanged:(UISlider *)slider {
    @try {
        CDConfig *cfg = self.currentConfig ?: [CDConfig sharedConfig];
        BOOL ar = (!cfg || cfg.language == 0);
        NSInteger elo = MAX(1320, MIN(3190, (NSInteger)round(slider.value / 50.0) * 50));
        self.eloValueLabel.text = ar
            ? [NSString stringWithFormat:@"مستوى التدريب (Elo): %ld", (long)elo]
            : [NSString stringWithFormat:@"Training Strength (Elo): %ld", (long)elo];
    } @catch (NSException *e) {
        (void)e;
    }
}

- (void)opacitySliderChanged:(UISlider *)slider {
    @try {
        CDConfig *cfg = self.currentConfig ?: [CDConfig sharedConfig];
        if (!cfg) return;
        CGFloat op = MAX(0.35, MIN(1.0, (CGFloat)slider.value));
        cfg.arrowOpacity = op;
        BOOL ar = (cfg.language == 0);
        self.opacityValueLabel.text = ar
            ? [NSString stringWithFormat:@"شفافية الأسهم: %d%%", (int)round(op * 100.0)]
            : [NSString stringWithFormat:@"Arrow Opacity: %d%%", (int)round(op * 100.0)];
        self.lastRenderKey = nil;
        [self.boardView setNeedsDisplay];
    } @catch (NSException *e) { (void)e; }
}

- (void)opacitySliderCommitted:(UISlider *)slider {
    @try {
        CDConfig *cfg = self.currentConfig ?: [CDConfig sharedConfig];
        if (!cfg) return;
        cfg.arrowOpacity = MAX(0.35, MIN(1.0, (CGFloat)slider.value));
        [cfg save];
    } @catch (NSException *e) { (void)e; }
}

- (void)applyQuickProfile:(NSInteger)profile {
    @try {
        CDConfig *cfg = self.currentConfig ?: [CDConfig sharedConfig];
        if (!cfg) return;
        BOOL ar = (cfg.language == 0);
        NSString *toast = nil;
        if (profile == 0) {
            // Blitz: ultra-fast 400ms, 1 crisp arrow, minimal distraction
            cfg.preset = CDEnginePresetFast;
            cfg.multiPV = 1;
            cfg.showThreatArrow = NO;
            cfg.showPVPreview = NO;
            cfg.showHangingPieces = YES;
            cfg.blunderSensitivity = CDBlunderSensitivityBlunderOnly;
            toast = ar ? @"⚡ تم تفعيل وضع بليتز السريع" : @"⚡ Blitz profile activated";
        } else if (profile == 1) {
            // Rapid: deep MultiPV 3 + Threat Arrow + Hanging Pieces + Eval Bar
            cfg.preset = CDEnginePresetBalanced;
            cfg.multiPV = 3;
            cfg.showThreatArrow = YES;
            cfg.showPVPreview = YES;
            cfg.showHangingPieces = YES;
            cfg.showEvalBar = YES;
            cfg.showExplanationPanel = YES;
            cfg.blunderSensitivity = CDBlunderSensitivityNormal;
            toast = ar ? @"🎯 تم تفعيل وضع رابيد المتكامل" : @"🎯 Rapid Pro profile activated";
        } else {
            // Coach: Training Elo + Strict Blunder Warnings + Full Explanation
            cfg.preset = CDEnginePresetTrainingElo;
            cfg.multiPV = 2;
            cfg.showThreatArrow = YES;
            cfg.showHangingPieces = YES;
            cfg.showExplanationPanel = YES;
            cfg.blunderSensitivity = CDBlunderSensitivityStrict;
            toast = ar ? @"🎓 تم تفعيل وضع التدريب التعليمي" : @"🎓 Coach training profile activated";
        }
        [cfg save];
        self.lastRenderKey = nil;
        [self syncMenuFromConfig:cfg];
        [self applyConfig:cfg];
        if ([self.actionDelegate respondsToSelector:@selector(overlayDidChangeConfig:)]) {
            [self.actionDelegate overlayDidChangeConfig:cfg];
        }
        if (toast.length) [self showStatusToast:toast];
    } @catch (NSException *e) {
        NSLog(@"[ChessDaD] applyQuickProfile exception guarded: %@", e);
    }
}

- (void)onProfileBlitzTap { [self applyQuickProfile:0]; }
- (void)onProfileRapidTap { [self applyQuickProfile:1]; }
- (void)onProfileCoachTap { [self applyQuickProfile:2]; }

- (void)onCopyFENTap {
    @try {
        [self toggleMenu:nil];
        if ([self.actionDelegate respondsToSelector:@selector(overlayDidRequestCopyFEN)]) {
            [self.actionDelegate overlayDidRequestCopyFEN];
        }
    } @catch (NSException *e) { (void)e; }
}

- (void)onCopyPGNTap {
    @try {
        [self toggleMenu:nil];
        if ([self.actionDelegate respondsToSelector:@selector(overlayDidRequestCopyPGN)]) {
            [self.actionDelegate overlayDidRequestCopyPGN];
        }
    } @catch (NSException *e) { (void)e; }
}

- (void)menuControlChanged:(id)sender {
    @try {
        CDConfig *cfg = self.currentConfig ?: [CDConfig sharedConfig];
        if (!cfg) return;
        cfg.enabled              = self.enableSwitch.on;
        cfg.preset               = (CDEnginePreset)MAX(0, MIN(3, self.presetSeg.selectedSegmentIndex));
        cfg.trainingElo          = MAX(1320, MIN(3190, (NSInteger)round(self.eloSlider.value / 50.0) * 50));
        cfg.multiPV              = MAX(1, MIN(3, self.multiPVSeg.selectedSegmentIndex + 1));
        cfg.hintSide             = (CDHintSide)MAX(0, MIN(3, self.hintSideSeg.selectedSegmentIndex));
        cfg.blunderSensitivity   = (CDBlunderSensitivity)MAX(0, MIN(3, self.blunderSeg.selectedSegmentIndex));
        cfg.arrowStyle           = (CDArrowStyle)MAX(0, MIN(2, self.arrowStyleSeg.selectedSegmentIndex));
        cfg.showExplanationPanel = self.explainSwitch.on;
        cfg.showPVPreview        = self.pvPreviewSwitch.on;
        cfg.showThreatArrow      = self.threatSwitch.on;
        cfg.showHangingPieces    = self.hangingSwitch.on;
        cfg.showEvalBar          = self.evalBarSwitch.on;
        [cfg save];
        self.lastRenderKey = nil;
        [self syncMenuFromConfig:cfg];
        [self applyConfig:cfg];
        if ([self.actionDelegate respondsToSelector:@selector(overlayDidChangeConfig:)]) {
            [self.actionDelegate overlayDidChangeConfig:cfg];
        }
    } @catch (NSException *e) {
        NSLog(@"[ChessDaD] menuControlChanged exception guarded: %@", e);
    }
}

- (void)onStandbyToggleTap {
    @try {
        UIImpactFeedbackGenerator *gen = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
        [gen impactOccurred];
        BOOL activate = self.standbyMode;
        self.standbyMode = !activate;
        if (activate) {
            [self toggleMenu:nil];
        }
        if ([self.actionDelegate respondsToSelector:@selector(overlayDidToggleStandbyMode:)]) {
            [self.actionDelegate overlayDidToggleStandbyMode:activate];
        }
    } @catch (NSException *e) {
        NSLog(@"[ChessDaD] onStandbyToggleTap exception guarded: %@", e);
    }
}

- (void)onShowHintsTap {
    @try {
        UIImpactFeedbackGenerator *gen = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
        [gen impactOccurred];
        self.standbyMode = NO;
        [self toggleMenu:nil];
        if ([self.actionDelegate respondsToSelector:@selector(overlayDidRequestShowHints)]) {
            [self.actionDelegate overlayDidRequestShowHints];
        }
    } @catch (NSException *e) {
        NSLog(@"[ChessDaD] onShowHintsTap exception guarded: %@", e);
    }
}

- (void)onOrientTap {
    @try {
        if (!self.currentConfig || !self.currentConfig.enabled) return;
        self.currentConfig.whiteAtBottom = !self.currentConfig.whiteAtBottom;
        [self.currentConfig save];
        self.lastRenderKey = nil;
        [self updateMenuStatusLabel];
        [self toggleMenu:nil];
        if ([self.actionDelegate respondsToSelector:@selector(overlayDidToggleOrientation:)]) {
            [self.actionDelegate overlayDidToggleOrientation:self.currentConfig.whiteAtBottom];
        }
        BOOL ar = (self.currentConfig.language == 0);
        [self showStatusToast:self.currentConfig.whiteAtBottom
            ? (ar ? @"جهتي: الأبيض ♔ — جاري التحديث..." : @"My Side: White ♔ — refreshing...")
            : (ar ? @"جهتي: الأسود ♚ — جاري التحديث..." : @"My Side: Black ♚ — refreshing...")];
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
    // Ignore sub-1.5pt jitter so arrows stay rock-steady
    if (!CGRectIsEmpty(_boardFrame) && !CGRectIsEmpty(boardFrame) &&
        fabs(_boardFrame.origin.x - boardFrame.origin.x) < 1.5 &&
        fabs(_boardFrame.origin.y - boardFrame.origin.y) < 1.5 &&
        fabs(_boardFrame.size.width - boardFrame.size.width) < 1.5 &&
        fabs(_boardFrame.size.height - boardFrame.size.height) < 1.5) {
        return;
    }
    _boardFrame = boardFrame;
    self.boardView.boardFrame = boardFrame;
    self.lastRenderKey = nil;
    [self layoutExplainPanel];
    [self.boardView setNeedsDisplay];
}

- (void)applyConfig:(CDConfig *)config {
    @try {
        if (!config) return;
        self.currentConfig = config;
        self.boardView.config = config;
        self.lastRenderKey = nil;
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
        self.explainPanel.hidden = !(config.showExplanationPanel && (self.boardView->_hasAnalysis || self.waitingMode));
        if (config.blunderSensitivity == CDBlunderSensitivityOff) {
            [self hideBlunderWarning];
        }

        // Apply selected theme palette (Midnight Dark / Emerald Glass / Royal Gold)
        UIColor *accent = [self.boardView accentColor:0.95];
        UIColor *panelBg = nil;
        UIColor *cardBorder = [accent colorWithAlphaComponent:0.35];
        switch (config.theme) {
            case CDThemeStyleEmerald:
                panelBg = [UIColor colorWithRed:0.03 green:0.12 blue:0.09 alpha:0.62];
                break;
            case CDThemeStyleRoyal:
                panelBg = [UIColor colorWithRed:0.12 green:0.09 blue:0.03 alpha:0.64];
                break;
            case CDThemeStyleMidnight:
            default:
                panelBg = [UIColor colorWithRed:0.05 green:0.07 blue:0.12 alpha:0.60];
                break;
        }
        self.explainPanel.backgroundColor = panelBg;
        self.explainPanel.layer.borderColor = cardBorder.CGColor;
        self.explainAccentBar.backgroundColor = accent;
        self.explainHeaderLabel.textColor = accent;
        self.menuCard.layer.borderColor = cardBorder.CGColor;
        self.enableSwitch.onTintColor = accent;
        self.explainSwitch.onTintColor = accent;
        self.pvPreviewSwitch.onTintColor = accent;
        self.threatSwitch.onTintColor = accent;
        self.hangingSwitch.onTintColor = accent;
        self.evalBarSwitch.onTintColor = accent;
        self.eloSlider.minimumTrackTintColor = accent;
        self.opacitySlider.minimumTrackTintColor = accent;
        self.showHintsButton.backgroundColor = accent;
        UIColor *btnBg = [accent colorWithAlphaComponent:0.20];
        UIColor *btnBorder = [accent colorWithAlphaComponent:0.58];
        NSArray<UIButton *> *styledBtns = @[
            self.fenCopyButton ?: [UIButton new], self.pgnCopyButton ?: [UIButton new],
            self.profileBlitzBtn ?: [UIButton new], self.profileRapidBtn ?: [UIButton new], self.profileCoachBtn ?: [UIButton new],
            self.orientButton ?: [UIButton new], self.calibrateButton ?: [UIButton new], self.resyncButton ?: [UIButton new]
        ];
        for (UIButton *b in styledBtns) {
            b.backgroundColor = btnBg;
            b.layer.borderColor = btnBorder.CGColor;
        }
        self.floatingButton.layer.borderColor = accent.CGColor;
        [self.floatingButton setTitleColor:accent forState:UIControlStateNormal];

        [self localizeMenuForLanguage:config.language];
        [self updateMenuStatusLabel];
        [self updateStandbyToggleButton];
        [self updateFloatingStatusDot];
        BOOL ar = (config.language == 0);
        NSTextAlignment align = ar ? NSTextAlignmentRight : NSTextAlignmentLeft;
        UISemanticContentAttribute sem = ar ? UISemanticContentAttributeForceRightToLeft : UISemanticContentAttributeForceLeftToRight;
        self.explainHeaderLabel.textAlignment = align;
        self.explainBodyLabel.textAlignment = align;
        self.explainPanel.semanticContentAttribute = sem;
        self.menuCard.semanticContentAttribute = sem;
        [self layoutExplainPanel];
        [self layoutMenuCard];
        [self.boardView setNeedsDisplay];
    } @catch (NSException *e) {
        NSLog(@"[ChessDaD] applyConfig exception guarded: %@", e);
    }
}

- (void)updateAnalysis:(const AnalysisResult &)analysis
                 board:(const ChessBoard &)board
           explanation:(const MoveExplanation &)explanation
                config:(CDConfig *)config {
    if (!config) return;
    self.currentConfig = config;
    self.boardView.config = config;
    self.waitingMode = NO;

    AnalysisResult sorted = analysis;
    std::stable_sort(sorted.lines.begin(), sorted.lines.end(), [](const PVLine &a, const PVLine &b) {
        return a.normalizedCp() > b.normalizedCp();
    });
    if (!sorted.lines.empty()) sorted.bestMoveUCI = sorted.lines[0].bestMove();

    // Build deduplication signature including all visual config flags so settings changes always repaint.
    NSMutableString *sig = [NSMutableString stringWithFormat:@"%s|d%d|m%ld|t%ld|a%ld|w%d|e%d|p%d|l%ld|x%d|pp%ld|hs%ld|rv%d|th%d|hg%d|op%d",
                            sorted.fen.c_str(), sorted.depth, (long)config.multiPV,
                            (long)config.theme, (long)config.arrowStyle,
                            config.whiteAtBottom ? 1 : 0, config.showEvalBar ? 1 : 0, config.showPVPreview ? 1 : 0,
                            (long)config.language, config.showExplanationPanel ? 1 : 0,
                            (long)config.panelPosition, (long)config.hintSide,
                            self.reviewMode ? 1 : 0, config.showThreatArrow ? 1 : 0, config.showHangingPieces ? 1 : 0,
                            (int)round(config.arrowOpacity * 100.0)];
    int maxL = (int)MIN((NSInteger)sorted.lines.size(), MAX(1, config.multiPV));
    for (int i = 0; i < maxL; ++i) {
        const PVLine &l = sorted.lines[i];
        [sig appendFormat:@"|%s:%d:%d", l.bestMove().c_str(), l.scoreCp, l.isMate ? l.mateIn : 0];
    }
    if (self.lastRenderKey && [self.lastRenderKey isEqualToString:sig] && self.boardView->_hasAnalysis) {
        return;
    }
    self.lastRenderKey = sig;

    self.boardView->_analysis = sorted;
    self.boardView->_board = board;
    self.boardView->_hasAnalysis = !sorted.lines.empty();
    [self.boardView setNeedsDisplay];

    if (!config.enabled || !config.showExplanationPanel || sorted.lines.empty()) {
        self.explainPanel.hidden = YES;
        return;
    }

    // Build crisp MultiPV ranked header string matching the exact arrow ranking
    NSMutableArray<NSString *> *chips = [NSMutableArray array];
    for (int i = 0; i < maxL; ++i) {
        const PVLine &l = sorted.lines[i];
        auto mv = board.parseUCI(l.bestMove());
        NSString *san = mv ? [NSString stringWithUTF8String:board.moveToSAN(*mv).c_str()]
                           : [NSString stringWithUTF8String:l.bestMove().c_str()];
        NSString *scoreStr = l.isMate
            ? [NSString stringWithFormat:@"M%d", l.mateIn]
            : [NSString stringWithFormat:@"%+.1f", l.scoreCp / 100.0];
        [chips addObject:[NSString stringWithFormat:@"#%d %@ (%@)", i + 1, san, scoreStr]];
    }
    BOOL ar = (config.language == 0);
    NSString *modeTag = self.reviewMode ? (ar ? @"[مراجعة] " : @"[Review] ") : @"";
    NSString *header = [modeTag stringByAppendingString:[chips componentsJoinedByString:@"  •  "]];
    if (sorted.depth > 0) {
        header = [header stringByAppendingFormat:@"   [d%d]", sorted.depth];
    }
    self.explainAccentBar.backgroundColor = self.reviewMode
        ? [UIColor colorWithRed:0.98 green:0.74 blue:0.18 alpha:0.95]
        : [self.boardView accentColor:0.95];
    self.explainHeaderLabel.text = header;

    std::string body = explanation.formatSummary([config toCoreLanguage]);
    self.explainBodyLabel.text = [NSString stringWithUTF8String:body.c_str()];
    [self layoutExplainPanel];
    self.explainPanel.hidden = NO;
}

- (void)showWaitingForTurn:(BOOL)whiteToMove config:(CDConfig *)config {
    self.currentConfig = config;
    self.boardView.config = config;
    self.waitingMode = YES;
    self.lastRenderKey = nil;
    if (self.boardView->_hasAnalysis) {
        self.boardView->_hasAnalysis = NO;
        [self.boardView setNeedsDisplay];
    }
    [self hideBlunderWarning];

    if (!config.enabled || !config.showExplanationPanel) {
        self.explainPanel.hidden = YES;
        return;
    }
    BOOL ar = (config.language == 0);
    self.explainHeaderLabel.text = ar
        ? (whiteToMove ? @"⏳ بانتظار نقلة الأبيض..." : @"⏳ بانتظار نقلة الأسود...")
        : (whiteToMove ? @"⏳ Waiting for White's move..." : @"⏳ Waiting for Black's move...");
    self.explainBodyLabel.text = @"";
    [self layoutExplainPanel];
    self.explainPanel.hidden = NO;
}

- (void)showBlunderWarning:(const BlunderWarning &)warning config:(CDConfig *)config {
    if (!config || config.blunderSensitivity == CDBlunderSensitivityOff || warning.severity == BlunderSeverity::None) {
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
    UIEdgeInsets insets = self.safeAreaInsets;
    CGFloat minTop = MAX(54.0, insets.top + 8.0);
    CGFloat by = !CGRectIsEmpty(self.boardFrame) ? MAX(minTop, CGRectGetMinY(self.boardFrame) - 48.0) : MAX(minTop, 168.0);
    self.blunderBanner.frame = CGRectMake(16 + insets.left, by, MAX(200.0, self.bounds.size.width - 32 - insets.left - insets.right), 42);
    self.blunderBanner.hidden = NO;
    self.blunderBanner.alpha = 1.0;
}

- (void)hideBlunderWarning {
    self.blunderBanner.hidden = YES;
}

- (void)showStatusToast:(NSString *)message {
    UIEdgeInsets insets = self.safeAreaInsets;
    CGFloat w = MAX(200.0, self.bounds.size.width - 48.0 - insets.left - insets.right);
    self.toastLabel.frame = CGRectMake(24.0 + insets.left, self.bounds.size.height - MAX(64.0, insets.bottom + 46.0), w, 34.0);
    [self.toastLabel.layer removeAllAnimations];
    self.toastLabel.text = message;
    self.toastLabel.alpha = 1.0;
    [UIView animateWithDuration:0.35 delay:2.2 options:UIViewAnimationOptionBeginFromCurrentState animations:^{
        self.toastLabel.alpha = 0.0;
    } completion:nil];
}

- (void)updateThreatMove:(const Move &)threatMove forBoard:(const ChessBoard &)board {
    if (!threatMove.isValid()) {
        [self clearThreatMove];
        return;
    }
    self.boardView->_threatMove = threatMove;
    self.boardView->_hasThreat = YES;
    [self.boardView setNeedsDisplay];
}

- (void)clearThreatMove {
    if (!self.boardView->_hasThreat) return;
    self.boardView->_hasThreat = NO;
    [self.boardView setNeedsDisplay];
}

- (void)showMoveQualityBadge:(const MoveQualityBadge &)badge {
    if (badge.quality == MoveQuality::None || badge.toSquare < 0 || badge.toSquare >= 64) {
        [self clearMoveQualityBadge];
        return;
    }
    self.boardView->_qualityBadge = badge;
    self.boardView->_hasQualityBadge = YES;
    [self.boardView setNeedsDisplay];
}

- (void)clearMoveQualityBadge {
    if (!self.boardView->_hasQualityBadge) return;
    self.boardView->_hasQualityBadge = NO;
    [self.boardView setNeedsDisplay];
}

- (void)setBoardOverlayFaded:(BOOL)faded {
    CGFloat target = faded ? 0.24 : 1.0;
    if (fabs(self.boardView.alpha - target) < 0.02) return;
    [UIView animateWithDuration:0.12 delay:0 options:UIViewAnimationOptionBeginFromCurrentState animations:^{
        self.boardView.alpha = target;
    } completion:nil];
}

- (void)clearBoardOverlay {
    self.waitingMode = NO;
    self.lastRenderKey = nil;
    self.boardView->_hasAnalysis = NO;
    self.boardView->_hasThreat = NO;
    self.boardView->_hasQualityBadge = NO;
    self.boardView->_analysis = AnalysisResult{};
    self.boardView.alpha = 1.0;
    [self.boardView setNeedsDisplay];
    self.explainPanel.hidden = YES;
    [self hideBlunderWarning];
}

@end

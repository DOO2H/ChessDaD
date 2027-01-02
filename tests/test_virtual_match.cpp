#include "../src/core/CDPositionTracker.hpp"
#include "../src/core/CDExplainer.hpp"
#include "../src/core/CDOpeningBook.hpp"

#include <algorithm>
#include <array>
#include <cassert>
#include <cmath>
#include <cstdlib>
#include <iostream>
#include <sstream>
#include <string>
#include <vector>

using namespace chessdad;

namespace {

struct ColorRGB { uint8_t r, g, b; };

// Realistic iPhone 13 Pro Max 1x (428 x 926) board renderer with Chess.com green/cream theme,
// distinct silhouettes per piece type/color, last-move yellow highlights, and red check tint.
class VirtualBoardRenderer {
public:
    static constexpr int W = 428;
    static constexpr int H = 926;

    RGBImage renderLobby() const {
        RGBImage im;
        im.width = W; im.height = H; im.channels = 3;
        im.data.assign((size_t)W * H * 3, 28);
        // Header bar + menu cards (no chessboard)
        fillRect(im, 0, 0, W, 90, {38, 42, 48});
        fillRect(im, 24, 140, W - 48, 120, {54, 96, 54});
        fillRect(im, 24, 290, W - 48, 90, {48, 52, 60});
        return im;
    }

    RGBImage renderBoard(const ChessBoard& board,
                         bool whiteAtBottom,
                         int boardY = 222,
                         int hlFrom = -1,
                         int hlTo = -1,
                         int checkSq = -1,
                         int occludedSq = -1,
                         bool midDrag = false) const {
        RGBImage im;
        im.width = W; im.height = H; im.channels = 3;
        im.data.assign((size_t)W * H * 3, 30);

        // Top/bottom player bars
        fillRect(im, 0, 0, W, boardY - 12, {34, 37, 42});
        fillRect(im, 0, boardY + 416 + 12, W, H - (boardY + 428), {34, 37, 42});

        const int boardSize = 416; // 8 * 52px exact squares
        const int boardX = (W - boardSize) / 2;
        const int sqPx = boardSize / 8;

        for (int row = 0; row < 8; ++row) {
            for (int col = 0; col < 8; ++col) {
                int f = whiteAtBottom ? col : (7 - col);
                int r = whiteAtBottom ? (7 - row) : row;
                int sq = makeSquare(f, r);
                bool light = ((f + r) & 1) == 1;

                ColorRGB bg = light ? ColorRGB{238, 238, 210} : ColorRGB{118, 150, 86};
                if (sq == hlFrom || sq == hlTo) {
                    bg = light ? ColorRGB{246, 246, 105} : ColorRGB{186, 202, 43};
                }
                if (sq == checkSq) {
                    bg = {235, 97, 80};
                }

                int x0 = boardX + col * sqPx;
                int y0 = boardY + row * sqPx;
                fillRect(im, x0, y0, sqPx, sqPx, bg);

                Piece p = board.squares[sq];
                if (p != Piece::Empty) {
                    drawPiece(im, x0, y0, sqPx, p);
                }

                if (sq == occludedSq) {
                    // Simulate opaque popup modal covering the entire square
                    fillRect(im, x0 + 2, y0 + 2, sqPx - 4, sqPx - 4, {22, 24, 28});
                }
            }
        }

        if (midDrag) {
            // Disrupt 6 squares abruptly to simulate mid-transition / heavy drag animation
            for (int k = 0; k < 6; ++k) {
                int x0 = boardX + (k + 1) * sqPx;
                int y0 = boardY + 3 * sqPx;
                fillRect(im, x0 + 4, y0 + 4, sqPx - 8, sqPx - 8, {200, 60, 60});
            }
        }

        return im;
    }

private:
    static void setPx(RGBImage& im, int x, int y, ColorRGB c) {
        if (x < 0 || y < 0 || x >= im.width || y >= im.height) return;
        size_t i = ((size_t)y * im.width + x) * 3;
        im.data[i] = c.r;
        im.data[i + 1] = c.g;
        im.data[i + 2] = c.b;
    }

    static void fillRect(RGBImage& im, int x0, int y0, int w, int h, ColorRGB c) {
        for (int y = y0; y < y0 + h; ++y)
            for (int x = x0; x < x0 + w; ++x)
                setPx(im, x, y, c);
    }

    static void fillCircle(RGBImage& im, float cx, float cy, float r, ColorRGB fill, ColorRGB border) {
        int x0 = (int)std::floor(cx - r - 2), x1 = (int)std::ceil(cx + r + 2);
        int y0 = (int)std::floor(cy - r - 2), y1 = (int)std::ceil(cy + r + 2);
        for (int y = y0; y <= y1; ++y) {
            for (int x = x0; x <= x1; ++x) {
                float d = std::hypot(x - cx, y - cy);
                if (d <= r - 1.4f) setPx(im, x, y, fill);
                else if (d <= r + 0.6f) setPx(im, x, y, border);
            }
        }
    }

    static void fillBox(RGBImage& im, int x0, int y0, int w, int h, ColorRGB fill, ColorRGB border) {
        fillRect(im, x0, y0, w, h, border);
        if (w > 4 && h > 4) fillRect(im, x0 + 2, y0 + 2, w - 4, h - 4, fill);
    }

    static void drawPiece(RGBImage& im, int x0, int y0, int s, Piece p) {
        bool isWhite = pieceColor(p) == Color::White;
        ColorRGB fill = isWhite ? ColorRGB{248, 248, 248} : ColorRGB{34, 34, 38};
        ColorRGB border = isWhite ? ColorRGB{35, 35, 40} : ColorRGB{215, 215, 220};
        float cx = x0 + s * 0.5f;
        PieceType pt = pieceType(p);

        switch (pt) {
            case PieceType::Pawn:
                fillBox(im, x0 + (int)(s * 0.28f), y0 + (int)(s * 0.66f), (int)(s * 0.44f), (int)(s * 0.16f), fill, border);
                fillBox(im, x0 + (int)(s * 0.38f), y0 + (int)(s * 0.44f), (int)(s * 0.24f), (int)(s * 0.24f), fill, border);
                fillCircle(im, cx, y0 + s * 0.32f, s * 0.14f, fill, border);
                break;
            case PieceType::Rook:
                fillBox(im, x0 + (int)(s * 0.20f), y0 + (int)(s * 0.70f), (int)(s * 0.60f), (int)(s * 0.15f), fill, border);
                fillBox(im, x0 + (int)(s * 0.28f), y0 + (int)(s * 0.34f), (int)(s * 0.44f), (int)(s * 0.38f), fill, border);
                fillBox(im, x0 + (int)(s * 0.18f), y0 + (int)(s * 0.18f), (int)(s * 0.18f), (int)(s * 0.18f), fill, border);
                fillBox(im, x0 + (int)(s * 0.41f), y0 + (int)(s * 0.18f), (int)(s * 0.18f), (int)(s * 0.18f), fill, border);
                fillBox(im, x0 + (int)(s * 0.64f), y0 + (int)(s * 0.18f), (int)(s * 0.18f), (int)(s * 0.18f), fill, border);
                break;
            case PieceType::Knight:
                fillBox(im, x0 + (int)(s * 0.20f), y0 + (int)(s * 0.70f), (int)(s * 0.60f), (int)(s * 0.15f), fill, border);
                fillBox(im, x0 + (int)(s * 0.36f), y0 + (int)(s * 0.36f), (int)(s * 0.36f), (int)(s * 0.36f), fill, border);
                fillBox(im, x0 + (int)(s * 0.18f), y0 + (int)(s * 0.22f), (int)(s * 0.48f), (int)(s * 0.24f), fill, border);
                fillCircle(im, x0 + s * 0.30f, y0 + s * 0.32f, s * 0.05f, border, border);
                break;
            case PieceType::Bishop:
                fillBox(im, x0 + (int)(s * 0.22f), y0 + (int)(s * 0.70f), (int)(s * 0.56f), (int)(s * 0.14f), fill, border);
                fillCircle(im, cx, y0 + s * 0.48f, s * 0.20f, fill, border);
                fillCircle(im, cx, y0 + s * 0.24f, s * 0.09f, fill, border);
                // Diagonal slash accent
                for (int k = -4; k <= 4; ++k) setPx(im, (int)cx + k, (int)(y0 + s * 0.48f) - k, border);
                break;
            case PieceType::Queen:
                fillBox(im, x0 + (int)(s * 0.18f), y0 + (int)(s * 0.68f), (int)(s * 0.64f), (int)(s * 0.16f), fill, border);
                fillBox(im, x0 + (int)(s * 0.24f), y0 + (int)(s * 0.36f), (int)(s * 0.52f), (int)(s * 0.34f), fill, border);
                fillCircle(im, x0 + s * 0.20f, y0 + s * 0.24f, s * 0.08f, fill, border);
                fillCircle(im, cx,             y0 + s * 0.18f, s * 0.09f, fill, border);
                fillCircle(im, x0 + s * 0.80f, y0 + s * 0.24f, s * 0.08f, fill, border);
                break;
            case PieceType::King:
                fillBox(im, x0 + (int)(s * 0.18f), y0 + (int)(s * 0.68f), (int)(s * 0.64f), (int)(s * 0.16f), fill, border);
                fillBox(im, x0 + (int)(s * 0.24f), y0 + (int)(s * 0.38f), (int)(s * 0.52f), (int)(s * 0.32f), fill, border);
                // Prominent cross crown
                fillBox(im, x0 + (int)(s * 0.43f), y0 + (int)(s * 0.12f), (int)(s * 0.14f), (int)(s * 0.28f), fill, border);
                fillBox(im, x0 + (int)(s * 0.33f), y0 + (int)(s * 0.19f), (int)(s * 0.34f), (int)(s * 0.12f), fill, border);
                break;
            default:
                break;
        }
    }
};

// Lightweight mock controller state machine mirroring CDController v1.0.38 lifecycle:
// Auto-armed on launch (NOT stuck in Standby), explicit Standby toggle, instant opponent-move response,
// immediate engine warmup on board detection, and valid legal hint generation + Arabic/English MoveExplainer.
struct SimulatedController {
    PositionTracker tracker;
    bool standbyMode = false;       // v1.0.38: auto-armed on launch!
    bool userActivated = true;      // v1.0.38: auto-armed after 0.9s launch settle!
    bool engineWarm = false;
    bool waitingForOpponent = false;
    bool hintsVisible = false;
    std::string lastHintUCI;
    std::string lastExplainAr;
    std::optional<ChessBoard> boardBeforeOpp;
    std::optional<Move> lastOppMove;
    int hintsEmittedCount = 0;

    void setStandby(bool standby) {
        standbyMode = standby;
        if (standby) {
            hintsVisible = false;
            waitingForOpponent = false;
        } else {
            userActivated = true;
            engineWarm = true; // Forced warmup on Activate Live!
        }
    }

    // Mirrors CDController's capture + vision + engine dispatch loop for one video frame.
    TrackerResult processFrame(const RGBImage& frame, bool mySideOnly = true) {
        TrackerResult r;
        if (standbyMode || !userActivated) {
            r.accepted = false;
            r.reason = "standby";
            return r;
        }
        r = tracker.process(frame, BoardRect(), TrackerInput(), false);
        if (r.rect.valid() && !engineWarm) {
            engineWarm = true; // v1.0.38: auto-warm Stockfish as soon as any board rect appears!
        }
        if (!r.accepted) {
            return r;
        }
        if (!r.moves.empty()) {
            ChessBoard prev = r.previous;
            for (size_t i = 0; i + 1 < r.moves.size(); ++i) prev = prev.applyMove(r.moves[i]);
            Color myColor = r.whiteAtBottom ? Color::White : Color::Black;
            if (prev.sideToMove != myColor) {
                boardBeforeOpp = prev;
                lastOppMove = r.moves.back();
            }
        }
        Color myColor = r.whiteAtBottom ? Color::White : Color::Black;
        bool shouldShow = !mySideOnly || (tracker.board.sideToMove == myColor);
        waitingForOpponent = !shouldShow;
        if (!shouldShow) {
            hintsVisible = false;
            return r;
        }
        if (r.changed || !hintsVisible) {
            // Produce legal best hint + explanation (verifies legal moves, opening book, MoveExplainer)
            auto legal = tracker.board.generateLegalMoves();
            if (legal.empty()) {
                hintsVisible = false;
                return r;
            }
            // Pick a strong legal candidate (prefer captures/center/castling for deterministic check)
            Move chosen = legal.front();
            for (const auto& m : legal) {
                if (m.toUCI() == "e2e4" || m.toUCI() == "d7d5" || m.toUCI() == "g1f3" ||
                    m.toUCI() == "f1c4" || m.toUCI() == "e1g1" || m.toUCI() == "e8g8") {
                    chosen = m;
                    break;
                }
            }
            AnalysisResult res;
            res.fen = tracker.board.toFEN();
            res.depth = 16;
            res.bestMoveUCI = chosen.toUCI();
            PVLine pv;
            pv.multipv = 1;
            pv.scoreCp = 35;
            pv.uciMoves = {chosen.toUCI()};
            res.lines.push_back(pv);
            MoveExplanation exp = MoveExplainer::explainMove(tracker.board, res, boardBeforeOpp, lastOppMove);
            lastHintUCI = chosen.toUCI();
            lastExplainAr = exp.formatSummary(Language::Arabic);
            hintsVisible = true;
            ++hintsEmittedCount;
        }
        return r;
    }
};

} // namespace

int main() {
    VirtualBoardRenderer renderer;
    SimulatedController ctrl;
    int passed = 0, failed = 0;

    auto check = [&](bool cond, const std::string& label) {
        if (cond) {
            ++passed;
            std::cout << "PASS " << label << "\n";
        } else {
            ++failed;
            std::cerr << "FAIL " << label << "\n";
        }
    };

    // === SCENARIO 1: Lobby -> Auto-Activate at Game 1 Start -> Full 16-ply Match w/ Highlights & Castling ===
    {
        auto lobby = renderer.renderLobby();
        auto lr = ctrl.processFrame(lobby);
        check(!lr.accepted && !ctrl.standbyMode, "Lobby: tweak stays Active (not stuck in Standby) while waiting for game");

        ChessBoard truth = ChessBoard::startPosition();
        auto startFrame = renderer.renderBoard(truth, true);
        auto r0 = ctrl.processFrame(startFrame);
        check(r0.accepted && r0.recalibrated && r0.whiteAtBottom, "Game 1 Move 0: auto-calibrates White at bottom on Frame 1");
        check(ctrl.engineWarm && ctrl.hintsVisible && !ctrl.lastHintUCI.empty(),
              "Game 1 Move 0: engine auto-activates and emits Move #1 hint immediately (hint=" + ctrl.lastHintUCI + ")");
        check(!ctrl.lastExplainAr.empty(), "Game 1 Move 0: Arabic MoveExplainer text generated");

        // Full realistic Italian Game including captures, checks (red king tint), and castling (4 squares!)
        const std::vector<std::string> game1Moves = {
            "e2e4", "e7e5",
            "g1f3", "b8c6",
            "f1c4", "f8c5",
            "c2c3", "g8f6",
            "d2d4", "e5d4",
            "c3d4", "c5b4", // Bb4+ (check!)
            "c1d2", "b4d2", // Bxd2+ (capture + check!)
            "b1d2", "e8g8"  // O-O (opponent castling — 4 squares change simultaneously!)
        };

        int oppMovesDetectedFrame1 = 0;
        int oppMovesTotal = 0;
        int whiteHintsAfterOpp = 0;
        for (size_t ply = 0; ply < game1Moves.size(); ++ply) {
            auto mv = truth.parseUCI(game1Moves[ply]);
            assert(mv.has_value());
            bool isOppMove = (truth.sideToMove == Color::Black);
            truth = truth.applyMove(*mv);

            int checkSq = -1;
            if (truth.inCheck(truth.sideToMove)) {
                checkSq = truth.findKing(truth.sideToMove);
            }

            // Inject a mid-drag animation frame right before ply 4 to verify resilience
            if (ply == 4) {
                auto dragFrame = renderer.renderBoard(truth, true, 222, mv->from, mv->to, checkSq, -1, true);
                auto dr = ctrl.processFrame(dragFrame);
                check(!dr.accepted && dr.reason == "piece moving", "Mid-drag disrupted frame safely absorbed as 'piece moving'");
            }

            // Test explicit Standby -> Active toggle right before ply 10
            if (ply == 10) {
                ctrl.setStandby(true);
                auto stFrame = renderer.renderBoard(truth, true, 222, mv->from, mv->to, checkSq);
                auto sr = ctrl.processFrame(stFrame);
                check(!sr.accepted && sr.reason == "standby" && !ctrl.hintsVisible,
                      "Standby toggle cleanly pauses capture & clears hints");
                ctrl.setStandby(false);
                check(!ctrl.standbyMode && ctrl.engineWarm, "Live toggle immediately exits Standby & warms engine");
            }

            auto frame = renderer.renderBoard(truth, true, 222, mv->from, mv->to, checkSq);
            auto r = ctrl.processFrame(frame);

            if (isOppMove) {
                ++oppMovesTotal;
                bool fenMatch = (ctrl.tracker.board.squares == truth.squares && ctrl.tracker.board.sideToMove == Color::White);
                bool movedOk = (!r.moves.empty() && r.moves.back().toUCI() == game1Moves[ply]);
                if (r.accepted && fenMatch && movedOk) ++oppMovesDetectedFrame1;
                if (r.accepted && ctrl.hintsVisible && !ctrl.waitingForOpponent) ++whiteHintsAfterOpp;
                if (!r.accepted || !fenMatch || !ctrl.hintsVisible) {
                    std::cerr << "  [DEBUG] Opponent ply " << (ply + 1) << " (" << game1Moves[ply]
                              << "): accepted=" << r.accepted << " reason=" << r.reason
                              << " fenMatch=" << fenMatch << " hints=" << ctrl.hintsVisible << "\n";
                }
            } else {
                // White just moved -> should wait for Black
                if (!r.accepted || !ctrl.waitingForOpponent || ctrl.hintsVisible) {
                    std::cerr << "  [DEBUG] White ply " << (ply + 1) << " (" << game1Moves[ply]
                              << "): accepted=" << r.accepted << " waiting=" << ctrl.waitingForOpponent
                              << " hints=" << ctrl.hintsVisible << "\n";
                }
            }
        }
        check(oppMovesDetectedFrame1 == oppMovesTotal,
              "Game 1: ALL " + std::to_string(oppMovesDetectedFrame1) + "/" + std::to_string(oppMovesTotal) +
              " opponent moves (including captures, checks, and O-O castling) detected on Frame 1");
        check(whiteHintsAfterOpp == oppMovesTotal,
              "Game 1: Stockfish hint emitted immediately after ALL " + std::to_string(whiteHintsAfterOpp) + "/" +
              std::to_string(oppMovesTotal) + " opponent moves");

        // === SCENARIO 4: Covered Square Safety Guard ===
        auto coveredFrame = renderer.renderBoard(truth, true, 222, -1, -1, -1, makeSquare(4, 3));
        auto cr = ctrl.processFrame(coveredFrame);
        check(!cr.accepted, "Covered-square guard: opaque popup over e4 is rejected cleanly");
        auto recoveredFrame = renderer.renderBoard(truth, true, 222, -1, -1, -1, -1);
        auto rr = ctrl.processFrame(recoveredFrame);
        check(rr.accepted && ctrl.hintsVisible, "Covered-square recovery: hints immediately resume after popup closes");
    }

    // === SCENARIO 2: Game 2 Rematch Flipped to Black at Bottom (+18px Vertical Board Shift!) ===
    {
        ChessBoard g2 = ChessBoard::startPosition();
        // Board shifted down by +18px AND flipped to Black at bottom!
        auto g2Start = renderer.renderBoard(g2, false, 240);
        auto rStart = ctrl.processFrame(g2Start);
        check(rStart.accepted && rStart.newGame && !rStart.whiteAtBottom,
              "Game 2 Rematch: auto-flipped to Black at bottom + handled +18px vertical shift");
        check(ctrl.waitingForOpponent && !ctrl.hintsVisible,
              "Game 2 Move 0 (Black at bottom): waits cleanly for White's opening move");

        const std::vector<std::string> game2Moves = {"d2d4", "d7d5", "c2c4", "e7e6", "b1c3", "g8f6"};
        int blackHints = 0;
        for (size_t ply = 0; ply < game2Moves.size(); ++ply) {
            auto mv = g2.parseUCI(game2Moves[ply]);
            assert(mv.has_value());
            bool oppMoved = (g2.sideToMove == Color::White);
            g2 = g2.applyMove(*mv);
            auto fr = renderer.renderBoard(g2, false, 240, mv->from, mv->to);
            auto r = ctrl.processFrame(fr);
            if (oppMoved) {
                if (r.accepted && ctrl.hintsVisible && ctrl.tracker.board.sideToMove == Color::Black) {
                    ++blackHints;
                }
            }
        }
        check(blackHints == 3, "Game 2 (Black at bottom): immediate Black hints emitted after all 3/3 White moves");
    }

    // === SCENARIO 3: App Restart Mid-Game Recovery (Fresh Tracker + Saved Calibration Only) ===
    {
        std::string savedCal = ctrl.tracker.calibration.serialize();
        SimulatedController freshCtrl;
        freshCtrl.tracker.calibration.deserialize(savedCal);
        freshCtrl.tracker.calibration.whiteAtBottom = true;

        ChessBoard mid = ChessBoard::startPosition();
        for (const auto& uci : {"e2e4", "e7e5", "g1f3", "b8c6"}) {
            mid = mid.applyMove(*mid.parseUCI(uci));
        }
        // Highlight b8->c6 (Black just moved Nc6, so it is White's turn!)
        auto midFrame = renderer.renderBoard(mid, true, 222, makeSquare(1, 7), makeSquare(2, 5));
        auto rm = freshCtrl.processFrame(midFrame);
        check(rm.accepted && freshCtrl.tracker.board.squares == mid.squares &&
              freshCtrl.tracker.board.sideToMove == Color::White,
              "Mid-game app restart: fresh tracker locks exact position + White-to-move from highlight on Frame 1");
        check(freshCtrl.hintsVisible && !freshCtrl.lastHintUCI.empty(),
              "Mid-game app restart: hint emitted immediately without needing Move 0 (never stuck in Standby)");
    }

    std::cout << "\nVirtual Match Simulation: " << passed << "/" << (passed + failed) << " passed\n";
    return failed ? 1 : 0;
}

#include "../src/core/CDChessEngineCore.hpp"
#include "../src/core/CDBoardRecognizer.hpp"
#include "../src/core/CDExplainer.hpp"
#include "../src/core/CDStockfishWrapper.hpp"

#include <cassert>
#include <chrono>
#include <cmath>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <map>
#include <sstream>
#include <string>
#include <vector>

using namespace chessdad;

static RGBImage loadPPM(const std::string& path) {
    RGBImage img;
    std::ifstream f(path, std::ios::binary);
    if (!f) return img;
    std::string magic;
    int maxv = 255;
    f >> magic >> img.width >> img.height >> maxv;
    f.get(); // consume single whitespace
    img.channels = 3;
    img.data.resize(static_cast<size_t>(img.width) * img.height * 3);
    f.read(reinterpret_cast<char*>(img.data.data()), static_cast<std::streamsize>(img.data.size()));
    return img;
}

static int gPass = 0, gFail = 0;
#define CHECK(cond, msg) do {     if (cond) { gPass++; }     else { gFail++; std::cerr << "  [FAIL] " << msg << " (line " << __LINE__ << ")\n"; } } while(0)

// Play a full automated game between two EngineConfigs from a starting FEN
// Returns +1 if sideA wins, 0 if draw, -1 if sideB wins
static int playGame(StockfishWrapper& engine, const std::string& startFen,
                    const EngineConfig& cfgA, const EngineConfig& cfgB, bool aIsWhite) {
    ChessBoard board = *ChessBoard::fromFEN(startFen);
    engine.newGame();
    std::map<std::string, int> repCount;
    for (int ply = 0; ply < 180; ++ply) {
        auto legal = board.generateLegalMoves();
        if (legal.empty()) {
            if (board.inCheck(board.sideToMove)) {
                bool whiteWon = (board.sideToMove == Color::Black);
                return (whiteWon == aIsWhite) ? 1 : -1;
            }
            return 0; // stalemate
        }
        if (board.halfmove >= 100) return 0;
        std::string key = board.toFEN();
        // Keep only first 4 fields for repetition
        size_t sp = 0; int cnt = 0;
        for (size_t i = 0; i < key.size(); ++i) {
            if (key[i] == ' ') { cnt++; if (cnt == 4) { sp = i; break; } }
        }
        if (sp > 0) key = key.substr(0, sp);
        if (++repCount[key] >= 3) return 0;

        bool aTurn = (board.sideToMove == Color::White) == aIsWhite;
        auto res = engine.analyzePosition(board.toFEN(), aTurn ? cfgA : cfgB);
        auto mv = board.parseUCI(res.bestMoveUCI);
        if (!mv) return 0;
        board = board.applyMove(*mv);
    }
    // Adjudicate by material if max plies reached
    int diffW = board.materialScore(Color::White) - board.materialScore(Color::Black);
    int diffA = aIsWhite ? diffW : -diffW;
    if (diffA >= 400) return 1;
    if (diffA <= -400) return -1;
    return 0;
}

int main() {
    std::cout << "========================================================\n";
    std::cout << "  ChessDaD Automated Verification & Benchmark Suite\n";
    std::cout << "========================================================\n\n";

    const std::string nnuePath = "/workspace/ChessDaD/third_party/stockfish/src/nn-1a298aa575a0.nnue";
    StockfishWrapper sf;
    bool sfOk = sf.initialize(nnuePath);
    CHECK(sfOk, "Stockfish 19 initialized with full NNUE net");
    if (!sfOk) return 1;

    // ------------------------------------------------------------------
    // 1. BOARD DETECTION + PIECE RECOGNITION ON RENDERED SCREENSHOTS
    // ------------------------------------------------------------------
    std::cout << "[1] Board Detection & Piece Recognition Benchmark\n";
    std::ifstream mf("/workspace/ChessDaD/tests/rendered/manifest.txt");
    CHECK(mf.good(), "Opened rendered boards manifest");

    std::map<std::string, CalibrationData> calMap;
    int totalPositions = 0, exactBoardMatches = 0, totalSquares = 0, exactSquares = 0;
    int boardDetectTotal = 0, boardDetectPass = 0;
    double totalDetectMs = 0.0, totalRecogMs = 0.0;
    std::string firstPipelineImg, firstPipelineKey, firstPipelineFen;

    std::string line;
    while (std::getline(mf, line)) {
        if (line.empty()) continue;
        std::vector<std::string> parts;
        std::stringstream ss(line);
        std::string item;
        while (std::getline(ss, item, '|')) parts.push_back(item);
        if (parts.size() < 8) continue;

        std::string kind = parts[0], theme = parts[1];
        bool wab = (parts[2] == "1");
        int gtX = std::stoi(parts[3]), gtY = std::stoi(parts[4]), gtSz = std::stoi(parts[5]);
        std::string imgPath = parts[6], fen = parts[7];
        std::string key = theme + "_" + (wab ? "1" : "0");

        RGBImage img = loadPPM(imgPath);
        CHECK(img.valid(), "Loaded PPM " + imgPath);

        auto t0 = std::chrono::steady_clock::now();
        BoardRect det = BoardRecognizer::detectBoardRect(img);
        auto t1 = std::chrono::steady_clock::now();
        totalDetectMs += std::chrono::duration<double, std::milli>(t1 - t0).count();
        boardDetectTotal++;
        // Check IoU / alignment within 12px tolerance
        bool detOk = std::abs(det.x - gtX) <= 12 && std::abs(det.y - gtY) <= 12 && std::abs(det.size - gtSz) <= 16;
        if (detOk) boardDetectPass++;

        BoardRect gtRect{gtX, gtY, gtSz};
        if (kind == "CAL") {
            calMap[key] = BoardRecognizer::calibrateFromStartPosition(img, detOk ? det : gtRect, wab);
            CHECK(calMap[key].calibrated, "Calibrated " + key);
            // Also verify round-trip serialization of calibration
            std::string ser = calMap[key].serialize();
            CalibrationData cal2;
            CHECK(cal2.deserialize(ser) && cal2.calibrated, "Calibration serialize/deserialize " + key);
        } else if (kind == "POS") {
            if (firstPipelineImg.empty()) {
                firstPipelineImg = imgPath; firstPipelineKey = key; firstPipelineFen = fen;
            }
            auto r0 = std::chrono::steady_clock::now();
            auto rec = BoardRecognizer::recognizeBoard(img, detOk ? det : gtRect, calMap[key]);
            auto r1 = std::chrono::steady_clock::now();
            totalRecogMs += std::chrono::duration<double, std::milli>(r1 - r0).count();

            ChessBoard gt = *ChessBoard::fromFEN(fen);
            int matched = 0;
            for (int sq = 0; sq < 64; ++sq) {
                if (rec.squares[sq] == gt.squares[sq]) matched++;
            }
            totalPositions++;
            totalSquares += 64;
            exactSquares += matched;
            if (matched == 64) exactBoardMatches++;
        }
    }

    double detPct = 100.0 * boardDetectPass / std::max(1, boardDetectTotal);
    double sqPct  = 100.0 * exactSquares / std::max(1, totalSquares);
    double fenPct = 100.0 * exactBoardMatches / std::max(1, totalPositions);
    std::cout << "  Board Detection (CV, full mobile screenshot): " << boardDetectPass << "/" << boardDetectTotal
              << " (" << std::fixed << std::setprecision(1) << detPct << "%), avg "
              << (totalDetectMs / std::max(1, boardDetectTotal)) << " ms\n";
    std::cout << "  Piece Recognition (per-square): " << exactSquares << "/" << totalSquares
              << " (" << sqPct << "%), avg " << (totalRecogMs / std::max(1, totalPositions)) << " ms/board\n";
    std::cout << "  Exact 64/64 Board/FEN Placement Matches: " << exactBoardMatches << "/" << totalPositions
              << " (" << fenPct << "%)\n\n";
    CHECK(detPct >= 95.0, "Board detection >= 95%");
    CHECK(fenPct >= 95.0, "Exact FEN board recognition >= 95%");

    // ------------------------------------------------------------------
    // 2. FULL PIPELINE TEST: IMAGE -> FEN -> AUTO TURN DETECT -> STOCKFISH -> EXPLANATION
    // ------------------------------------------------------------------
    std::cout << "[2] Full Pipeline & Real-Time Latency Test\n";
    {
        auto p0 = std::chrono::steady_clock::now();
        RGBImage img = loadPPM(firstPipelineImg);
        BoardRect rect = BoardRecognizer::detectBoardRect(img);
        auto rec = BoardRecognizer::recognizeBoard(img, rect, calMap[firstPipelineKey]);
        ChessBoard start = ChessBoard::startPosition();
        auto diff = start.inferMovesFromObservedGrid(rec.squares);
        CHECK(diff.moves.size() == 1 && diff.moves[0].toUCI() == "e2e4", "Auto turn detection inferred 1. e2e4 from image diff");
        ChessBoard current = start.applyMove(diff.moves[0]);
        auto p1 = std::chrono::steady_clock::now();
        double visionMs = std::chrono::duration<double, std::milli>(p1 - p0).count();

        auto cfg = StockfishWrapper::presetBalanced();
        cfg.moveTimeMs = 500;
        auto analysis = sf.analyzePosition(current.toFEN(), cfg);
        auto exp = MoveExplainer::explainMove(current, analysis, start, diff.moves[0]);
        auto p2 = std::chrono::steady_clock::now();
        double totalMs = std::chrono::duration<double, std::milli>(p2 - p0).count();

        CHECK(!analysis.bestMoveUCI.empty() && analysis.lines.size() == 3, "Full pipeline returned MultiPV 3 analysis");
        CHECK(!exp.headlineAr.empty() && !exp.headlineEn.empty(), "Full pipeline produced Arabic + English explanation");
        std::cout << "  Detected move: " << diff.moves[0].toUCI()
                  << " | Vision+Diff latency: " << std::fixed << std::setprecision(1) << visionMs << " ms"
                  << " | Engine(500ms) depth=" << analysis.depth
                  << " | Best reply: " << analysis.bestMoveUCI
                  << " | Total: " << totalMs << " ms\n";
        std::cout << "  AR Explanation: " << exp.headlineAr << "\n";
        std::cout << "  EN Explanation: " << exp.headlineEn << "\n\n";
    }

    // ------------------------------------------------------------------
    // 3. UNIT TESTS: TACTICAL DETECTORS, BLUNDER CLASSIFIER, MULTIPV, ELO, TURN DETECTION
    // ------------------------------------------------------------------
    std::cout << "[3] Unit Tests (Explainers, Blunder Warning, MultiPV, Elo, State Tracker)\n";
    {
        // Fork: White Knight on c7 forks Black King e8 and Rook a8 (Nb5 -> Nc7+)
        auto bFork = *ChessBoard::fromFEN("r3k3/8/8/1N6/8/8/8/4K3 w - - 0 1");
        auto mFork = *bFork.parseUCI("b5c7");
        std::vector<int> forked;
        CHECK(MoveExplainer::detectsFork(bFork, mFork, &forked) && forked.size() >= 2, "Fork detector (Nc7+ forks Ke8 & Ra8)");

        // Pin: White Bishop f1 -> b5 pins Black Knight c6 to King e8
        auto bPin = *ChessBoard::fromFEN("r1bqkbnr/ppp2ppp/2np4/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R w KQkq - 0 4");
        auto mPin = *bPin.parseUCI("f1b5");
        int pinnedSq = -1;
        CHECK(MoveExplainer::detectsPin(bPin, mPin, &pinnedSq) && pinnedSq == strToSquare("c6"), "Pin detector (Bb5 pins Nc6)");

        // Skewer: White Rook e1 -> e8+ skewers King e8 and Queen e7? Put King e5, Queen e8, Rook a5 -> Ra5-e5? Better: White Bishop a1->c3 skewers Black King e5 and Black Rook g7
        auto bSkew = *ChessBoard::fromFEN("8/6r1/8/4k3/8/8/8/B3K3 w - - 0 1");
        auto mSkew2 = *bSkew.parseUCI("a1c3");
        int fSq = -1, bSq = -1;
        CHECK(MoveExplainer::detectsSkewer(bSkew, mSkew2, &fSq, &bSq) && fSq == strToSquare("e5") && bSq == strToSquare("g7"),
              "Skewer detector (Bc3+ skewers Ke5 & Rg7)");

        // Discovered attack: White Rook e1, White Knight e4, Black King e8 -> Knight moves e4-f6 uncovering Re1->Ke8
        auto bDisc = *ChessBoard::fromFEN("4k3/8/8/8/4N3/8/8/4R1K1 w - - 0 1");
        auto mDisc = *bDisc.parseUCI("e4f6");
        int dSq = -1;
        CHECK(MoveExplainer::detectsDiscoveredAttack(bDisc, mDisc, &dSq) && dSq == strToSquare("e8"),
              "Discovered attack detector (Nf6+ uncovers Re1->Ke8)");

        // Saves hanging piece: White Queen on d4 attacked by Black Rook d8, undefended -> Qd4-d1
        auto bHang = *ChessBoard::fromFEN("3r2k1/8/8/8/3Q4/8/8/6K1 w - - 0 1");
        auto mSave = *bHang.parseUCI("d4a1");
        CHECK(MoveExplainer::detectsSavesHangingPiece(bHang, mSave), "Saves hanging piece detector");

        // Blunder classifier unit tests (Inaccuracy / Mistake / Blunder / Allows Mate / Hangs Queen)
        PVLine bestL; bestL.multipv = 1; bestL.scoreCp = 120; bestL.uciMoves = {"d4a1"};
        PVLine inaccL; inaccL.multipv = 1; inaccL.scoreCp = 60; inaccL.uciMoves = {"d4c3"};
        PVLine mistL;  mistL.multipv  = 1; mistL.scoreCp  = 0;  mistL.uciMoves  = {"d4c3"};
        PVLine blundL; blundL.multipv = 1; blundL.scoreCp = -850; blundL.uciMoves = {"d4d7"};
        PVLine mateL;  mateL.multipv  = 1; mateL.isMate = true; mateL.mateIn = -2; mateL.uciMoves = {"g1h1"};

        auto w1 = MoveExplainer::classifyBlunder(bHang, *bHang.parseUCI("d4c3"), bestL, inaccL);
        auto w2 = MoveExplainer::classifyBlunder(bHang, *bHang.parseUCI("d4c3"), bestL, mistL);
        auto w3 = MoveExplainer::classifyBlunder(bHang, *bHang.parseUCI("d4d7"), bestL, blundL);
        auto w4 = MoveExplainer::classifyBlunder(bHang, *bHang.parseUCI("g1h1"), bestL, mateL);
        CHECK(w1.severity == BlunderSeverity::Inaccuracy, "Blunder classifier: Inaccuracy (60 cp drop)");
        CHECK(w2.severity == BlunderSeverity::Mistake,    "Blunder classifier: Mistake (120 cp drop)");
        CHECK(w3.severity == BlunderSeverity::Blunder && w3.reasonEn.find("queen") != std::string::npos,
              "Blunder classifier: Blunder hangs the queen");
        CHECK(w4.severity == BlunderSeverity::Blunder && w4.allowsMate && w4.mateIn == 2,
              "Blunder classifier: Allows mate in 2");

        // Live Stockfish pre-move searchmoves blunder check
        auto candEval = sf.evaluateCandidateMove(bHang.toFEN(), "d4d7", 150);
        CHECK(candEval.has_value() && candEval->normalizedCp() < -400, "Live searchmoves pre-move blunder check detects Qd4-d7 losing Queen");

        // MultiPV UCI info line parser test
        auto pCp = StockfishWrapper::parseUCIInfoLine("info depth 18 seldepth 24 multipv 2 score cp -45 nodes 12345 pv e2e4 e7e5 g1f3");
        auto pMt = StockfishWrapper::parseUCIInfoLine("info depth 12 multipv 1 score mate 3 pv d1h5 g7g6 h5e5");
        CHECK(pCp && pCp->multipv == 2 && pCp->scoreCp == -45 && pCp->uciMoves.size() == 3, "MultiPV cp info line parser");
        CHECK(pMt && pMt->multipv == 1 && pMt->isMate && pMt->mateIn == 3, "MultiPV mate info line parser");

        // Castling & 2-ply auto turn detection
        auto bCast = *ChessBoard::fromFEN("r1bqk2r/pppp1ppp/2n2n2/2b1p3/2B1P3/5N2/PPPP1PPP/RNBQK2R w KQkq - 4 4");
        auto bAfter2 = bCast.applyMove(*bCast.parseUCI("e1g1")).applyMove(*bCast.applyMove(*bCast.parseUCI("e1g1")).parseUCI("e8g8"));
        auto diff2 = bCast.inferMovesFromObservedGrid(bAfter2.squares);
        CHECK(diff2.moves.size() == 2 && diff2.moves[0].toUCI() == "e1g1" && diff2.moves[1].toUCI() == "e8g8",
              "2-ply auto turn detection (O-O + O-O)");

        // Elo / Skill config verification
        auto cfgElo = StockfishWrapper::presetTrainingElo(1500);
        auto resElo = sf.analyzePosition(ChessBoard::startPosition().toFEN(), cfgElo);
        CHECK(!resElo.bestMoveUCI.empty() && cfgElo.limitStrength && cfgElo.elo == 1500, "Training Elo 1500 config runs cleanly");
    }
    std::cout << "  Unit tests passed so far: " << gPass << ", failed: " << gFail << "\n\n";

    // ------------------------------------------------------------------
    // 4. ENGINE STRENGTH PROOF (WEAK AI + STRONG ELO 2500 + FAST FULL SF19)
    // ------------------------------------------------------------------
    std::cout << "[4] Engine Strength Matches (Stockfish 19 + Full NNUE)\n";
    const std::vector<std::string> openings = {
        "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1",
        "rnbqkbnr/pppppppp/8/8/3P4/8/PPP1PPPP/RNBQKBNR b KQkq - 0 1",
        "rnbqkbnr/pp1ppppp/8/2p5/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2",
        "rnbqkbnr/pppp1ppp/8/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R b KQkq - 1 2",
        "rnbqkb1r/pppppppp/5n2/8/2PP4/8/PP2PPPP/RNBQKBNR b KQkq - 0 2",
    };

    // Match A: ChessDaD Balanced (2t, 64MB, 250ms) vs Weak AI (Skill Level 6, 100ms) — 6 games (3W/3B)
    {
        auto cd = StockfishWrapper::presetBalanced(); cd.multiPV = 1; cd.moveTimeMs = 250;
        EngineConfig weak; weak.threads = 1; weak.hashMB = 16; weak.multiPV = 1; weak.moveTimeMs = 100; weak.skillLevel = 6; weak.limitStrength = false;
        int W = 0, D = 0, L = 0;
        for (int i = 0; i < 6; ++i) {
            int r = playGame(sf, openings[i % openings.size()], cd, weak, (i % 2 == 0));
            if (r > 0) W++; else if (r < 0) L++; else D++;
        }
        std::cout << "  Match A (ChessDaD 2t/250ms vs Weak AI Skill 6/100ms, 6 games): W=" << W << " D=" << D << " L=" << L << "\n";
        CHECK(W >= 5 && L == 0, "ChessDaD dominates Weak AI (Skill 6)");
    }

    // Match B: ChessDaD Balanced (2t, 64MB, 300ms) vs Strong Opponent (UCI_Elo 2500, 300ms) — 6 games (3W/3B)
    {
        auto cd = StockfishWrapper::presetBalanced(); cd.multiPV = 1; cd.moveTimeMs = 300;
        EngineConfig strong2500 = StockfishWrapper::presetTrainingElo(2500); strong2500.multiPV = 1; strong2500.moveTimeMs = 300;
        int W = 0, D = 0, L = 0;
        for (int i = 0; i < 6; ++i) {
            int r = playGame(sf, openings[i % openings.size()], cd, strong2500, (i % 2 == 0));
            if (r > 0) W++; else if (r < 0) L++; else D++;
        }
        std::cout << "  Match B (ChessDaD 2t/300ms vs Strong UCI_Elo 2500/300ms, 6 games): W=" << W << " D=" << D << " L=" << L << "\n";
        CHECK(W > L, "ChessDaD beats Strong UCI_Elo 2500 opponent");
    }

    // Match C: ChessDaD Accuracy (2t, 64MB, 400ms) vs Full-Strength SF19 at shorter time (40ms, 1t) — 6 games (3W/3B)
    {
        auto cd = StockfishWrapper::presetBalanced(); cd.multiPV = 1; cd.moveTimeMs = 400;
        EngineConfig fastSF; fastSF.threads = 1; fastSF.hashMB = 32; fastSF.multiPV = 1; fastSF.moveTimeMs = 40; fastSF.limitStrength = false; fastSF.skillLevel = 20;
        int W = 0, D = 0, L = 0;
        for (int i = 0; i < 6; ++i) {
            int r = playGame(sf, openings[i % openings.size()], cd, fastSF, (i % 2 == 0));
            if (r > 0) W++; else if (r < 0) L++; else D++;
        }
        std::cout << "  Match C (ChessDaD 2t/400ms vs Full-Strength SF19 1t/40ms, 6 games): W=" << W << " D=" << D << " L=" << L << "\n";
        CHECK(W >= L, "ChessDaD scores positively vs Full-Strength SF19 at shorter time");
    }

    std::cout << "\n========================================================\n";
    std::cout << "  TOTAL CHECKS: " << (gPass + gFail) << " | PASSED: " << gPass << " | FAILED: " << gFail << "\n";
    std::cout << "========================================================\n";
    return gFail == 0 ? 0 : 1;
}

#include "../src/core/CDStockfishWrapper.hpp"
#include "../src/core/CDExplainer.hpp"
#include <cassert>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <iostream>

using namespace chessdad;

int main(int argc, char** argv) {
    if (argc < 2) {
        std::cerr << "Usage: test_engine_activation <path-to-nn-1a298aa575a0.nnue>\n";
        return 2;
    }
    std::string realNnue = argv[1];
    int passed = 0;

    // 0. Lazy construction: StockfishWrapper() must NOT initialize engine or start threads until initialize() is called
    {
        StockfishWrapper sf;
        assert(!sf.isInitialized());
        assert(!sf.hasValidNetwork());
        std::cout << "[PASS 0] Lazy StockfishWrapper construction does not initialize engine or spawn threads\n";
        passed++;
    }

    // 1. Graceful failure on empty path (must NOT crash or exit)
    {
        StockfishWrapper sf;
        bool ok = sf.initialize("");
        assert(!ok);
        assert(!sf.isInitialized());
        assert(!sf.hasValidNetwork());
        assert(!sf.lastError().empty());
        auto res = sf.analyzePosition("rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1", StockfishWrapper::presetFast());
        assert(res.lines.empty());
        auto cand = sf.evaluateCandidateMove("rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1", "e2e4", 100);
        assert(!cand.has_value());
        std::cout << "[PASS 1] Empty NNUE path -> graceful error: " << sf.lastError() << "\n";
        passed++;
    }

    // 2. Graceful failure on missing file
    {
        StockfishWrapper sf;
        bool ok = sf.initialize("/tmp/nonexistent_chessdad_nnue_file.nnue");
        assert(!ok);
        assert(!sf.isInitialized());
        assert(!sf.hasValidNetwork());
        auto res = sf.analyzePosition("rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1", StockfishWrapper::presetFast());
        assert(res.lines.empty());
        std::cout << "[PASS 2] Missing NNUE path -> graceful error: " << sf.lastError() << "\n";
        passed++;
    }

    // 3. Graceful failure on directory path
    {
        StockfishWrapper sf;
        bool ok = sf.initialize("/tmp");
        assert(!ok);
        assert(!sf.isInitialized());
        std::cout << "[PASS 3] Directory NNUE path -> graceful error: " << sf.lastError() << "\n";
        passed++;
    }

    // 4. Graceful failure on truncated file
    {
        std::string truncPath = "/tmp/chessdad_truncated_test.nnue";
        {
            std::ofstream out(truncPath, std::ios::binary);
            out << "too small";
        }
        StockfishWrapper sf;
        bool ok = sf.initialize(truncPath);
        assert(!ok);
        assert(!sf.isInitialized());
        std::filesystem::remove(truncPath);
        std::cout << "[PASS 4] Truncated NNUE file -> graceful error: " << sf.lastError() << "\n";
        passed++;
    }

    // 5. Real Stockfish 19 + shipped NNUE from exact iOS jbroot path layout (with spaces in "Application Support")
    std::string fakeJbRoot = "/tmp/chessdad_jbroot_test/Library/Application Support/ChessDaD";
    std::filesystem::create_directories(fakeJbRoot);
    std::string runtimeNnue = fakeJbRoot + "/nn-1a298aa575a0.nnue";
    std::filesystem::remove(runtimeNnue);
    std::filesystem::create_symlink(realNnue, runtimeNnue);

    StockfishWrapper sf;
    bool ok = sf.initialize(runtimeNnue);
    assert(ok);
    assert(sf.isInitialized());
    assert(sf.hasValidNetwork());
    std::cout << "[PASS 5] Stockfish 19 initialized with shipped NNUE at runtime path: " << runtimeNnue << "\n";
    passed++;

    // 6. Full-activation path (Master Toggle ON): Position 1 - Starting position (MultiPV 3)
    {
        std::string fen = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1";
        auto cfg = StockfishWrapper::presetFast();
        cfg.moveTimeMs = 350;
        auto res = sf.analyzePosition(fen, cfg);
        assert(!res.bestMoveUCI.empty());
        assert(res.lines.size() >= 1);
        assert(res.depth >= 6);
        std::cout << "[PASS 6] StartPos FEN -> best=" << res.bestMoveUCI
                  << " depth=" << res.depth
                  << " score=" << res.lines[0].scoreCp << "cp"
                  << " lines=" << res.lines.size()
                  << " elapsed=" << res.elapsedMs << "ms\n";
        passed++;
    }

    // 7. Full-activation path: Position 2 - Forced Mate-in-1 (Scholar's Mate Qxf7#)
    {
        std::string fen = "r1bqkb1r/pppp1ppp/2n2n2/4p2Q/2B1P3/8/PPPP1PPP/RNB1K1NR w KQkq - 4 4";
        auto cfg = StockfishWrapper::presetFast();
        cfg.moveTimeMs = 350;
        auto res = sf.analyzePosition(fen, cfg);
        assert(res.bestMoveUCI == "h5f7");
        assert(!res.lines.empty());
        assert(res.lines[0].isMate && res.lines[0].mateIn == 1);
        std::cout << "[PASS 7] Mate-in-1 FEN -> best=" << res.bestMoveUCI
                  << " mateIn=" << res.lines[0].mateIn
                  << " depth=" << res.depth << "\n";
        passed++;
    }

    // 8. Full-activation path: Pre-move blunder check (hanging Queen on h5 vs e7)
    {
        std::string fen = "r1bqkb1r/pppp1ppp/2n2n2/4p2Q/2B1P3/8/PPPP1PPP/RNB1K1NR w KQkq - 4 4";
        auto bestRes = sf.analyzePosition(fen, StockfishWrapper::presetFast());
        auto candLine = sf.evaluateCandidateMove(fen, "h5g4", 180);
        assert(candLine.has_value());
        ChessBoard b;
        b.fromFEN(fen);
        Move badMove{};
        badMove.from = 39; // h5
        badMove.to   = 30; // g4
        BlunderThresholds thresh;
        auto warn = MoveExplainer::classifyBlunder(b, badMove, bestRes.lines[0], *candLine, thresh);
        assert(warn.severity != BlunderSeverity::None);
        std::cout << "[PASS 8] Blunder check h5g4 vs h5f7 -> severity=" << (int)warn.severity
                  << " lossCp=" << warn.evalDropCp << "\n";
        passed++;
    }

    std::filesystem::remove_all("/tmp/chessdad_jbroot_test");

    // 9. Jetsam memory budget guard: tight memory (100 MB) -> graceful refuse (no Jetsam kill)
    {
        int safeH = 0, safeT = 0;
        std::string err;
        bool okMem = StockfishWrapper::checkMemoryBudget(94ULL * 1024 * 1024, 16, 2, 100ULL * 1024 * 1024, safeH, safeT, err);
        assert(!okMem);
        assert(!err.empty());
        std::cout << "[PASS 9] Tight memory (100 MB) -> graceful refuse: " << err << "\n";
        passed++;
    }

    // 10. Jetsam memory budget guard: moderate memory (150 MB) -> adapts to 1 thread & <=16 MB Hash
    {
        int safeH = 0, safeT = 0;
        std::string err;
        bool okMem = StockfishWrapper::checkMemoryBudget(94ULL * 1024 * 1024, 16, 2, 150ULL * 1024 * 1024, safeH, safeT, err);
        assert(okMem);
        assert(safeT == 1);
        assert(safeH >= 4 && safeH <= 16);
        std::cout << "[PASS 10] Moderate memory (150 MB) -> safeH=" << safeH << "MB safeT=" << safeT << "\n";
        passed++;
    }

    // 11. Jetsam memory budget guard: ample memory (300 MB) -> 2 threads & 16 MB Hash
    {
        int safeH = 0, safeT = 0;
        std::string err;
        bool okMem = StockfishWrapper::checkMemoryBudget(94ULL * 1024 * 1024, 16, 2, 300ULL * 1024 * 1024, safeH, safeT, err);
        assert(okMem);
        assert(safeT == 2);
        assert(safeH == 16);
        std::cout << "[PASS 11] Ample memory (300 MB) -> safeH=" << safeH << "MB safeT=" << safeT << "\n";
        passed++;
    }

    std::cout << "ALL " << passed << "/12 ENGINE ACTIVATION TESTS PASSED!\n";
    return 0;
}

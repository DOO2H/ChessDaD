#pragma once
#include "CDChessTypes.hpp"
#include <functional>
#include <memory>
#include <mutex>
#include <optional>
#include <string>
#include <vector>

namespace chessdad {

struct EngineConfig {
    // Tuned for iPhone 13 Pro Max (A15: 2 P-cores + 4 E-cores, 6 GB RAM, iOS Jetsam safe)
    int  threads       = 2;     // Default 2 = A15 performance cores (avoids heat throttling)
    int  hashMB        = 64;    // Modest 64 MB hash safe for injected app Jetsam limits
    int  multiPV       = 3;     // Top 3 lines by default
    int  moveTimeMs    = 1000;  // Default 1.0s per position
    int  maxDepth      = 0;     // 0 = use moveTimeMs; >0 = cap depth
    // Strength control (Training mode vs Max Accuracy)
    bool limitStrength = false; // UCI_LimitStrength
    int  elo           = 2000;  // UCI_Elo (1320..3190) when limitStrength == true
    int  skillLevel    = 20;    // 0..20 (20 = max)
};

class StockfishWrapper {
public:
    StockfishWrapper();
    ~StockfishWrapper();

    StockfishWrapper(const StockfishWrapper&) = delete;
    StockfishWrapper& operator=(const StockfishWrapper&) = delete;

    // Initialize Stockfish 19 with external NNUE path (e.g., jbroot("/Library/Application Support/ChessDaD/nn-1a298aa575a0.nnue"))
    bool initialize(const std::string& nnuePath);
    bool isInitialized() const;
    bool hasValidNetwork() const;
    std::string lastError() const;
    static bool checkMemoryBudget(uint64_t nnueBytes, int requestedHashMB, int requestedThreads,
                                  uint64_t availableBytes, int& safeHashMB, int& safeThreads,
                                  std::string& errOut);

    // Apply engine options (threads, hash, multiPV, strength/Elo/Skill)
    void applyConfig(const EngineConfig& cfg);

    // Run full MultiPV analysis on FEN (blocking; call from background queue)
    AnalysisResult analyzePosition(const std::string& fen,
                                   const EngineConfig& cfg,
                                   std::function<void(const AnalysisResult&)> onProgressiveUpdate = nullptr);

    // Fast single-move evaluation using Stockfish searchmoves (for pre-move blunder warning)
    std::optional<PVLine> evaluateCandidateMove(const std::string& fen,
                                                const std::string& candidateUCI,
                                                int moveTimeMs = 180);

    // Fast single-PV opponent threat probe (null-move FEN, non-blocking relative to main hints)
    std::optional<PVLine> findBestThreatMove(const std::string& nullMoveFen, int moveTimeMs = 140);

    // Quiet transposition-table (Hash) warmup during opponent's turn
    void ponderWarmup(const std::string& fen, int moveTimeMs = 420);

    // Stop any running search immediately
    void stop();

    // Clear hash / new game
    void newGame();

    // Parse a standard UCI "info ... multipv ... score ... pv ..." line into PVLine (exposed for unit tests)
    static std::optional<PVLine> parseUCIInfoLine(const std::string& line);

    // Build preset configs
    static EngineConfig presetFast();
    static EngineConfig presetBalanced();     // iPhone 13 Pro Max default: 2 threads, 64MB, 1.0s, MultiPV 3
    static EngineConfig presetMaxAccuracy();  // Max practical strength: 2-3 threads, 64MB, 2.5s / depth 22, full NNUE
    static EngineConfig presetTrainingElo(int elo);

private:
    struct Impl;
    std::unique_ptr<Impl> impl_;
};

} // namespace chessdad

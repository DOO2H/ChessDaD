#pragma once
#include "CDChessEngineCore.hpp"
#include <string>
#include <vector>

namespace chessdad {

enum class Language : uint8_t {
    Arabic  = 0,
    English = 1
};

enum class TacticalTag : uint8_t {
    Checkmate,
    Check,
    Capture,
    FreePiece,
    Fork,
    Pin,
    Skewer,
    DiscoveredAttack,
    SavesHangingPiece,
    Promotion,
    Castling,
    CenterControl,
    Development,
    PassedPawn,
    KingSafety,
    AttackPlan,
    DefensePlan
};

struct MoveExplanation {
    std::string              moveUCI;
    std::string              moveSAN;
    std::vector<TacticalTag> tags;
    std::string              headlineAr;
    std::string              headlineEn;
    std::vector<std::string> reasonsAr;
    std::vector<std::string> reasonsEn;
    std::string              openingAr;
    std::string              openingEn;
    std::string              opponentThreatAr;
    std::string              opponentThreatEn;
    std::string              whyNotSecondAr;
    std::string              whyNotSecondEn;

    std::string formatSummary(Language lang) const;
};

enum class MoveQuality : uint8_t {
    None       = 0,
    Best       = 1, // ★ exact best or <= 10 cp loss
    Great      = 2, // ! <= 35 cp loss
    Inaccuracy = 3, // ?!
    Mistake    = 4, // ?
    Blunder    = 5  // ??
};

struct MoveQualityBadge {
    MoveQuality quality = MoveQuality::None;
    int         toSquare = -1;
    int         cpLoss = 0;
    std::string symbol;   // "★", "!", "?!", "?", "??"
    std::string labelAr;
    std::string labelEn;
};

enum class BlunderSeverity : uint8_t {
    None       = 0,
    Inaccuracy = 1,
    Mistake    = 2,
    Blunder    = 3
};

struct BlunderThresholds {
    int inaccuracyCp = 50;
    int mistakeCp    = 100;
    int blunderCp    = 200;
};

struct BlunderWarning {
    BlunderSeverity severity = BlunderSeverity::None;
    int             evalDropCp = 0;
    bool            allowsMate = false;
    int             mateIn     = 0;
    std::string     candidateUCI;
    std::string     bestMoveUCI;
    std::string     reasonAr;
    std::string     reasonEn;
};

class MoveExplainer {
public:
    // Full educational explanation of the best move, tactical tags, opponent's last move threat, and MultiPV comparison
    static MoveExplanation explainMove(const ChessBoard& boardBefore,
                                       const AnalysisResult& analysis,
                                       const std::optional<ChessBoard>& boardBeforeOpponent = std::nullopt,
                                       const std::optional<Move>& opponentLastMove = std::nullopt);

    // Individual tactical detectors (exposed for direct unit testing)
    static bool detectsFork(const ChessBoard& before, const Move& m, std::vector<int>* forkedSquares = nullptr);
    static bool detectsPin(const ChessBoard& before, const Move& m, int* pinnedSq = nullptr);
    static bool detectsSkewer(const ChessBoard& before, const Move& m, int* frontSq = nullptr, int* backSq = nullptr);
    static bool detectsDiscoveredAttack(const ChessBoard& before, const Move& m, int* targetSq = nullptr);
    static bool detectsSavesHangingPiece(const ChessBoard& before, const Move& m);
    static bool isPassedPawnMove(const ChessBoard& after, int toSq, Color us);

    // Classify a candidate move (pre-move or post-move) against the engine's best line
    static BlunderWarning classifyBlunder(const ChessBoard& boardBefore,
                                          const Move& candidateMove,
                                          const PVLine& bestLine,
                                          const PVLine& candidateLine,
                                          const BlunderThresholds& thresholds = BlunderThresholds{});

    // Classify a played move into a chess-broadcast quality badge (★ / ! / ?! / ? / ??)
    static MoveQualityBadge classifyMoveQuality(const Move& playedMove,
                                                const PVLine& bestLine,
                                                const PVLine& playedLine,
                                                const BlunderThresholds& thresholds = BlunderThresholds{});

    // Helper: piece name in Arabic / English
    static std::string pieceName(PieceType pt, Language lang);
};

} // namespace chessdad

#pragma once
#include "CDChessEngineCore.hpp"
#include <string>
#include <vector>

namespace chessdad {
struct MoveListEntry {
    int number = 0;
    bool black = false;
    std::string san;
};
struct MoveList {
    bool valid = false;
    bool reversed = false;
    std::vector<MoveListEntry> entries;
};
struct MoveListResolution {
    bool found = false;
    ChessBoard board;
    int matchedMoves = 0;
};

class ChessMoveList {
public:
    static MoveList parse(const std::string& text);
    static MoveList parseArray(const std::vector<std::string>& moves);
    static std::optional<Move> legalMove(const ChessBoard& b, const std::string& san);
    // Replay only histories that begin with move 1.
    static std::vector<ChessBoard> replay(const MoveList& list);
    // Find a replayed position (including earlier positions after undo) matching the visible board.
    static MoveListResolution match(const MoveList& list, const std::array<Piece,64>& observed,
                                    const ChessBoard* preferred = nullptr);
    // Follow additional visible moves from a known position, including partial histories.
    static MoveListResolution advance(const MoveList& list, const ChessBoard& current,
                                      const std::array<Piece,64>& observed);
    static bool validPosition(const ChessBoard& b);
    static std::optional<ChessBoard> strictFEN(const std::string& fen);
};
}

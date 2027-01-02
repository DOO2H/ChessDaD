#pragma once
#include "CDChessTypes.hpp"
#include <optional>

namespace chessdad {

class ChessBoard {
public:
    std::array<Piece, 64> squares{};
    Color   sideToMove   = Color::White;
    uint8_t castling     = CR_All;
    int8_t  epSquare     = -1;
    int     halfmove     = 0;
    int     fullmove     = 1;

    ChessBoard();
    static ChessBoard startPosition();
    static std::optional<ChessBoard> fromFEN(const std::string& fen);
    std::string toFEN() const;

    Piece at(int sq) const { return (sq >= 0 && sq < 64) ? squares[sq] : Piece::Empty; }
    int findKing(Color c) const;

    bool isSquareAttacked(int sq, Color byColor) const;
    std::vector<int> attackersOf(int sq, Color byColor) const;
    bool inCheck(Color c) const;
    bool isPinned(int sq, Color c) const;

    std::vector<Move> generateLegalMoves() const;
    std::optional<Move> parseUCI(const std::string& uci) const;
    ChessBoard applyMove(const Move& m) const;
    std::string moveToSAN(const Move& m) const;

    // Return intermediate squares (exclusive of from/to) for sliding pieces (B/R/Q)
    static std::vector<int> sliderPath(int fromSq, int toSq, PieceType pt);

    // Infer 1-ply (or 2-ply) legal move sequence from previous board to a newly observed 8x8 piece array.
    // Returns matched moves (1 or 2 moves) and number of exact square matches (out of 64).
    struct DiffMatch {
        std::vector<Move> moves;
        int               matchedSquares = 0;
        bool              ambiguous      = false;
    };
    DiffMatch inferMovesFromObservedGrid(const std::array<Piece, 64>& observed, int minMatchedSquares = 62) const;

    struct HangingPiece {
        int   square = -1;
        Color color  = Color::None;
        bool  undefended = false;
    };
    std::vector<HangingPiece> findHangingPieces() const;

    int materialScore(Color c) const;
};

} // namespace chessdad

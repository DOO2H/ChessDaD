#pragma once
#include <array>
#include <cstdint>
#include <string>
#include <vector>

namespace chessdad {

enum class Color : uint8_t {
    White = 0,
    Black = 1,
    None  = 2
};

inline Color opposite(Color c) {
    return c == Color::White ? Color::Black : (c == Color::Black ? Color::White : Color::None);
}

enum class PieceType : uint8_t {
    None   = 0,
    Pawn   = 1,
    Knight = 2,
    Bishop = 3,
    Rook   = 4,
    Queen  = 5,
    King   = 6
};

// Encoded piece: 0 = Empty, 1..6 = White P,N,B,R,Q,K, 7..12 = Black P,N,B,R,Q,K
enum class Piece : uint8_t {
    Empty = 0,
    WP = 1, WN = 2, WB = 3, WR = 4, WQ = 5, WK = 6,
    BP = 7, BN = 8, BB = 9, BR = 10, BQ = 11, BK = 12
};

inline bool isEmpty(Piece p) { return p == Piece::Empty; }
inline Color pieceColor(Piece p) {
    uint8_t v = static_cast<uint8_t>(p);
    if (v == 0) return Color::None;
    return v <= 6 ? Color::White : Color::Black;
}
inline PieceType pieceType(Piece p) {
    uint8_t v = static_cast<uint8_t>(p);
    if (v == 0) return PieceType::None;
    return static_cast<PieceType>(v <= 6 ? v : v - 6);
}
inline Piece makePiece(Color c, PieceType pt) {
    if (c == Color::None || pt == PieceType::None) return Piece::Empty;
    return static_cast<Piece>((c == Color::White ? 0 : 6) + static_cast<uint8_t>(pt));
}
inline int pieceValueCp(PieceType pt) {
    switch (pt) {
        case PieceType::Pawn:   return 100;
        case PieceType::Knight: return 320;
        case PieceType::Bishop: return 330;
        case PieceType::Rook:   return 500;
        case PieceType::Queen:  return 900;
        case PieceType::King:   return 20000;
        default:                return 0;
    }
}
inline char pieceToFenChar(Piece p) {
    static constexpr char kChars[] = ".PNBRQKpnbrqk";
    return kChars[static_cast<uint8_t>(p)];
}
inline Piece fenCharToPiece(char ch) {
    switch (ch) {
        case 'P': return Piece::WP; case 'N': return Piece::WN; case 'B': return Piece::WB;
        case 'R': return Piece::WR; case 'Q': return Piece::WQ; case 'K': return Piece::WK;
        case 'p': return Piece::BP; case 'n': return Piece::BN; case 'b': return Piece::BB;
        case 'r': return Piece::BR; case 'q': return Piece::BQ; case 'k': return Piece::BK;
        default:  return Piece::Empty;
    }
}

// Square: 0 = a1 .. 7 = h1, 56 = a8 .. 63 = h8
inline int makeSquare(int file, int rank) { return rank * 8 + file; }
inline int squareFile(int sq) { return sq & 7; }
inline int squareRank(int sq) { return sq >> 3; }
inline bool validSquare(int file, int rank) { return file >= 0 && file < 8 && rank >= 0 && rank < 8; }

inline std::string squareToStr(int sq) {
    if (sq < 0 || sq >= 64) return "-";
    std::string s(2, ' ');
    s[0] = static_cast<char>('a' + squareFile(sq));
    s[1] = static_cast<char>('1' + squareRank(sq));
    return s;
}
inline int strToSquare(const std::string& s) {
    if (s.size() < 2) return -1;
    int f = s[0] - 'a';
    int r = s[1] - '1';
    return validSquare(f, r) ? makeSquare(f, r) : -1;
}

struct Move {
    int8_t    from      = -1;
    int8_t    to        = -1;
    PieceType promotion = PieceType::None;
    bool      isEnPassant = false;
    bool      isCastle    = false;

    bool isValid() const { return from >= 0 && from < 64 && to >= 0 && to < 64; }
    bool operator==(const Move& o) const {
        return from == o.from && to == o.to && promotion == o.promotion;
    }
    bool operator!=(const Move& o) const { return !(*this == o); }

    std::string toUCI() const {
        if (!isValid()) return "0000";
        std::string s = squareToStr(from) + squareToStr(to);
        if (promotion != PieceType::None) {
            switch (promotion) {
                case PieceType::Queen:  s.push_back('q'); break;
                case PieceType::Rook:   s.push_back('r'); break;
                case PieceType::Bishop: s.push_back('b'); break;
                case PieceType::Knight: s.push_back('n'); break;
                default: break;
            }
        }
        return s;
    }
};

enum CastlingRights : uint8_t {
    CR_None = 0,
    CR_WK   = 1 << 0,
    CR_WQ   = 1 << 1,
    CR_BK   = 1 << 2,
    CR_BQ   = 1 << 3,
    CR_All  = 0x0F
};

struct PVLine {
    int                      multipv  = 1;
    int                      depth    = 0;
    int                      scoreCp  = 0;     // Side-to-move perspective
    bool                     isMate   = false;
    int                      mateIn   = 0;     // Positive = side-to-move mates in N; negative = gets mated in N
    std::vector<std::string> uciMoves;
    std::string              bestMove() const { return uciMoves.empty() ? "" : uciMoves[0]; }
    int                      normalizedCp() const {
        if (!isMate) return scoreCp;
        return mateIn > 0 ? (30000 - mateIn * 100) : (-30000 - mateIn * 100);
    }
};

struct AnalysisResult {
    std::string         fen;
    std::string         bestMoveUCI;
    std::string         ponderUCI;
    std::vector<PVLine> lines;     // Sorted by multipv 1..N
    int                 depth = 0;
    int64_t             elapsedMs = 0;
};

} // namespace chessdad

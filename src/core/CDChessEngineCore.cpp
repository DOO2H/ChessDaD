#include "CDChessEngineCore.hpp"
#include <algorithm>
#include <cmath>
#include <sstream>

namespace chessdad {

ChessBoard::ChessBoard() {
    squares.fill(Piece::Empty);
}

ChessBoard ChessBoard::startPosition() {
    return *fromFEN("rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1");
}

std::optional<ChessBoard> ChessBoard::fromFEN(const std::string& fen) {
    std::istringstream iss(fen);
    std::string placement, stm, cr, ep;
    if (!(iss >> placement >> stm)) return std::nullopt;
    iss >> cr >> ep;
    int hm = 0, fm = 1;
    if (!(iss >> hm)) hm = 0;
    if (!(iss >> fm)) fm = 1;

    ChessBoard b;
    int rank = 7, file = 0;
    for (char ch : placement) {
        if (ch == '/') {
            if (file != 8) return std::nullopt;
            rank--;
            file = 0;
        } else if (ch >= '1' && ch <= '8') {
            file += (ch - '0');
            if (file > 8) return std::nullopt;
        } else {
            Piece p = fenCharToPiece(ch);
            if (p == Piece::Empty || rank < 0 || file >= 8) return std::nullopt;
            b.squares[makeSquare(file, rank)] = p;
            file++;
        }
    }
    if (rank != 0 || file != 8) return std::nullopt;

    if (stm == "w") b.sideToMove = Color::White;
    else if (stm == "b") b.sideToMove = Color::Black;
    else return std::nullopt;

    b.castling = CR_None;
    if (!cr.empty() && cr != "-") {
        for (char c : cr) {
            if (c == 'K') b.castling |= CR_WK;
            else if (c == 'Q') b.castling |= CR_WQ;
            else if (c == 'k') b.castling |= CR_BK;
            else if (c == 'q') b.castling |= CR_BQ;
        }
    }

    b.epSquare = (ep.size() == 2 && ep != "-") ? static_cast<int8_t>(strToSquare(ep)) : -1;
    b.halfmove = std::max(0, hm);
    b.fullmove = std::max(1, fm);
    return b;
}

std::string ChessBoard::toFEN() const {
    std::string out;
    for (int r = 7; r >= 0; --r) {
        int empty = 0;
        for (int f = 0; f < 8; ++f) {
            Piece p = squares[makeSquare(f, r)];
            if (p == Piece::Empty) {
                empty++;
            } else {
                if (empty > 0) { out.push_back(static_cast<char>('0' + empty)); empty = 0; }
                out.push_back(pieceToFenChar(p));
            }
        }
        if (empty > 0) out.push_back(static_cast<char>('0' + empty));
        if (r > 0) out.push_back('/');
    }
    out += (sideToMove == Color::White) ? " w " : " b ";
    std::string cr;
    if (castling & CR_WK) cr.push_back('K');
    if (castling & CR_WQ) cr.push_back('Q');
    if (castling & CR_BK) cr.push_back('k');
    if (castling & CR_BQ) cr.push_back('q');
    out += cr.empty() ? "-" : cr;
    out += " ";
    out += (epSquare >= 0) ? squareToStr(epSquare) : "-";
    out += " " + std::to_string(halfmove) + " " + std::to_string(fullmove);
    return out;
}

int ChessBoard::findKing(Color c) const {
    Piece target = makePiece(c, PieceType::King);
    for (int sq = 0; sq < 64; ++sq) {
        if (squares[sq] == target) return sq;
    }
    return -1;
}

std::vector<int> ChessBoard::attackersOf(int sq, Color byColor) const {
    std::vector<int> res;
    if (sq < 0 || sq >= 64) return res;
    int f = squareFile(sq), r = squareRank(sq);

    // Pawns
    int pawnRank = (byColor == Color::White) ? (r - 1) : (r + 1);
    Piece pawn = makePiece(byColor, PieceType::Pawn);
    for (int df : {-1, 1}) {
        if (validSquare(f + df, pawnRank) && squares[makeSquare(f + df, pawnRank)] == pawn) {
            res.push_back(makeSquare(f + df, pawnRank));
        }
    }

    // Knights
    static constexpr int kKnightD[8][2] = {{1,2},{2,1},{2,-1},{1,-2},{-1,-2},{-2,-1},{-2,1},{-1,2}};
    Piece knight = makePiece(byColor, PieceType::Knight);
    for (auto& d : kKnightD) {
        int nf = f + d[0], nr = r + d[1];
        if (validSquare(nf, nr) && squares[makeSquare(nf, nr)] == knight) {
            res.push_back(makeSquare(nf, nr));
        }
    }

    // King
    Piece king = makePiece(byColor, PieceType::King);
    for (int df = -1; df <= 1; ++df) {
        for (int dr = -1; dr <= 1; ++dr) {
            if (df == 0 && dr == 0) continue;
            int nf = f + df, nr = r + dr;
            if (validSquare(nf, nr) && squares[makeSquare(nf, nr)] == king) {
                res.push_back(makeSquare(nf, nr));
            }
        }
    }

    // Orthogonal sliders (Rook, Queen)
    static constexpr int kOrtho[4][2] = {{1,0},{-1,0},{0,1},{0,-1}};
    Piece rook = makePiece(byColor, PieceType::Rook);
    Piece queen = makePiece(byColor, PieceType::Queen);
    for (auto& d : kOrtho) {
        int nf = f + d[0], nr = r + d[1];
        while (validSquare(nf, nr)) {
            Piece p = squares[makeSquare(nf, nr)];
            if (p != Piece::Empty) {
                if (p == rook || p == queen) res.push_back(makeSquare(nf, nr));
                break;
            }
            nf += d[0]; nr += d[1];
        }
    }

    // Diagonal sliders (Bishop, Queen)
    static constexpr int kDiag[4][2] = {{1,1},{1,-1},{-1,1},{-1,-1}};
    Piece bishop = makePiece(byColor, PieceType::Bishop);
    for (auto& d : kDiag) {
        int nf = f + d[0], nr = r + d[1];
        while (validSquare(nf, nr)) {
            Piece p = squares[makeSquare(nf, nr)];
            if (p != Piece::Empty) {
                if (p == bishop || p == queen) res.push_back(makeSquare(nf, nr));
                break;
            }
            nf += d[0]; nr += d[1];
        }
    }
    return res;
}

bool ChessBoard::isSquareAttacked(int sq, Color byColor) const {
    return !attackersOf(sq, byColor).empty();
}

bool ChessBoard::inCheck(Color c) const {
    int ksq = findKing(c);
    if (ksq < 0) return false;
    return isSquareAttacked(ksq, opposite(c));
}

bool ChessBoard::isPinned(int sq, Color c) const {
    if (sq < 0 || sq >= 64) return false;
    if (pieceColor(squares[sq]) != c || pieceType(squares[sq]) == PieceType::King) return false;
    ChessBoard copy = *this;
    copy.squares[sq] = Piece::Empty;
    return !inCheck(c) && copy.inCheck(c);
}

ChessBoard ChessBoard::applyMove(const Move& m) const {
    if (!m.isValid()) return *this;
    ChessBoard next = *this;
    Piece moving = next.squares[m.from];
    Piece captured = next.squares[m.to];
    Color us = pieceColor(moving);
    PieceType pt = pieceType(moving);

    next.squares[m.from] = Piece::Empty;
    next.epSquare = -1;

    // En passant capture
    if (pt == PieceType::Pawn && m.to == epSquare && captured == Piece::Empty) {
        int capSq = makeSquare(squareFile(m.to), squareRank(m.from));
        next.squares[capSq] = Piece::Empty;
        captured = makePiece(opposite(us), PieceType::Pawn);
    }

    // Promotion or normal placement
    if (m.promotion != PieceType::None) {
        next.squares[m.to] = makePiece(us, m.promotion);
    } else {
        next.squares[m.to] = moving;
    }

    // Double pawn push sets epSquare
    if (pt == PieceType::Pawn && std::abs(squareRank(m.to) - squareRank(m.from)) == 2) {
        next.epSquare = static_cast<int8_t>(makeSquare(squareFile(m.from), (squareRank(m.from) + squareRank(m.to)) / 2));
    }

    // Castling rook shift
    if (pt == PieceType::King && std::abs(squareFile(m.to) - squareFile(m.from)) == 2) {
        int r = squareRank(m.from);
        if (squareFile(m.to) == 6) { // Kingside
            next.squares[makeSquare(5, r)] = next.squares[makeSquare(7, r)];
            next.squares[makeSquare(7, r)] = Piece::Empty;
        } else if (squareFile(m.to) == 2) { // Queenside
            next.squares[makeSquare(3, r)] = next.squares[makeSquare(0, r)];
            next.squares[makeSquare(0, r)] = Piece::Empty;
        }
    }

    // Update castling rights
    auto clearRookCR = [&](int sq) {
        if (sq == makeSquare(7, 0)) next.castling &= ~CR_WK;
        if (sq == makeSquare(0, 0)) next.castling &= ~CR_WQ;
        if (sq == makeSquare(7, 7)) next.castling &= ~CR_BK;
        if (sq == makeSquare(0, 7)) next.castling &= ~CR_BQ;
    };
    if (pt == PieceType::King) {
        if (us == Color::White) next.castling &= ~(CR_WK | CR_WQ);
        else next.castling &= ~(CR_BK | CR_BQ);
    }
    clearRookCR(m.from);
    clearRookCR(m.to);

    if (pt == PieceType::Pawn || captured != Piece::Empty) next.halfmove = 0;
    else next.halfmove++;

    if (sideToMove == Color::Black) next.fullmove++;
    next.sideToMove = opposite(sideToMove);
    return next;
}

std::vector<Move> ChessBoard::generateLegalMoves() const {
    std::vector<Move> pseudo;
    pseudo.reserve(48);
    Color us = sideToMove;
    Color them = opposite(us);

    auto addPawnMove = [&](int from, int to, bool ep = false) {
        int tr = squareRank(to);
        if ((us == Color::White && tr == 7) || (us == Color::Black && tr == 0)) {
            for (PieceType promo : {PieceType::Queen, PieceType::Rook, PieceType::Bishop, PieceType::Knight}) {
                pseudo.push_back(Move{static_cast<int8_t>(from), static_cast<int8_t>(to), promo, false, false});
            }
        } else {
            pseudo.push_back(Move{static_cast<int8_t>(from), static_cast<int8_t>(to), PieceType::None, ep, false});
        }
    };

    for (int sq = 0; sq < 64; ++sq) {
        Piece p = squares[sq];
        if (pieceColor(p) != us) continue;
        PieceType pt = pieceType(p);
        int f = squareFile(sq), r = squareRank(sq);

        if (pt == PieceType::Pawn) {
            int dir = (us == Color::White) ? 1 : -1;
            int startRank = (us == Color::White) ? 1 : 6;
            if (validSquare(f, r + dir) && squares[makeSquare(f, r + dir)] == Piece::Empty) {
                addPawnMove(sq, makeSquare(f, r + dir));
                if (r == startRank && squares[makeSquare(f, r + 2 * dir)] == Piece::Empty) {
                    pseudo.push_back(Move{static_cast<int8_t>(sq), static_cast<int8_t>(makeSquare(f, r + 2 * dir)), PieceType::None, false, false});
                }
            }
            for (int df : {-1, 1}) {
                int nf = f + df, nr = r + dir;
                if (!validSquare(nf, nr)) continue;
                int tsq = makeSquare(nf, nr);
                if (pieceColor(squares[tsq]) == them) {
                    addPawnMove(sq, tsq);
                } else if (tsq == epSquare) {
                    addPawnMove(sq, tsq, true);
                }
            }
        } else if (pt == PieceType::Knight) {
            static constexpr int kKD[8][2] = {{1,2},{2,1},{2,-1},{1,-2},{-1,-2},{-2,-1},{-2,1},{-1,2}};
            for (auto& d : kKD) {
                int nf = f + d[0], nr = r + d[1];
                if (!validSquare(nf, nr)) continue;
                int tsq = makeSquare(nf, nr);
                if (pieceColor(squares[tsq]) != us) {
                    pseudo.push_back(Move{static_cast<int8_t>(sq), static_cast<int8_t>(tsq)});
                }
            }
        } else if (pt == PieceType::Bishop || pt == PieceType::Rook || pt == PieceType::Queen) {
            static constexpr int kDirs[8][2] = {{1,0},{-1,0},{0,1},{0,-1},{1,1},{1,-1},{-1,1},{-1,-1}};
            int start = (pt == PieceType::Bishop) ? 4 : 0;
            int end   = (pt == PieceType::Rook)   ? 4 : 8;
            for (int i = start; i < end; ++i) {
                int nf = f + kDirs[i][0], nr = r + kDirs[i][1];
                while (validSquare(nf, nr)) {
                    int tsq = makeSquare(nf, nr);
                    if (pieceColor(squares[tsq]) == us) break;
                    pseudo.push_back(Move{static_cast<int8_t>(sq), static_cast<int8_t>(tsq)});
                    if (squares[tsq] != Piece::Empty) break;
                    nf += kDirs[i][0]; nr += kDirs[i][1];
                }
            }
        } else if (pt == PieceType::King) {
            for (int df = -1; df <= 1; ++df) {
                for (int dr = -1; dr <= 1; ++dr) {
                    if (df == 0 && dr == 0) continue;
                    int nf = f + df, nr = r + dr;
                    if (!validSquare(nf, nr)) continue;
                    int tsq = makeSquare(nf, nr);
                    if (pieceColor(squares[tsq]) != us) {
                        pseudo.push_back(Move{static_cast<int8_t>(sq), static_cast<int8_t>(tsq)});
                    }
                }
            }
            // Castling
            int homeRank = (us == Color::White) ? 0 : 7;
            if (sq == makeSquare(4, homeRank) && !inCheck(us)) {
                uint8_t ks = (us == Color::White) ? CR_WK : CR_BK;
                uint8_t qs = (us == Color::White) ? CR_WQ : CR_BQ;
                Piece rook = makePiece(us, PieceType::Rook);
                if ((castling & ks) &&
                    squares[makeSquare(5, homeRank)] == Piece::Empty &&
                    squares[makeSquare(6, homeRank)] == Piece::Empty &&
                    squares[makeSquare(7, homeRank)] == rook &&
                    !isSquareAttacked(makeSquare(5, homeRank), them) &&
                    !isSquareAttacked(makeSquare(6, homeRank), them)) {
                    pseudo.push_back(Move{static_cast<int8_t>(sq), static_cast<int8_t>(makeSquare(6, homeRank)), PieceType::None, false, true});
                }
                if ((castling & qs) &&
                    squares[makeSquare(3, homeRank)] == Piece::Empty &&
                    squares[makeSquare(2, homeRank)] == Piece::Empty &&
                    squares[makeSquare(1, homeRank)] == Piece::Empty &&
                    squares[makeSquare(0, homeRank)] == rook &&
                    !isSquareAttacked(makeSquare(3, homeRank), them) &&
                    !isSquareAttacked(makeSquare(2, homeRank), them)) {
                    pseudo.push_back(Move{static_cast<int8_t>(sq), static_cast<int8_t>(makeSquare(2, homeRank)), PieceType::None, false, true});
                }
            }
        }
    }

    std::vector<Move> legal;
    legal.reserve(pseudo.size());
    for (const auto& m : pseudo) {
        ChessBoard next = applyMove(m);
        if (!next.inCheck(us)) legal.push_back(m);
    }
    return legal;
}

std::optional<Move> ChessBoard::parseUCI(const std::string& uci) const {
    if (uci.size() < 4) return std::nullopt;
    int from = strToSquare(uci.substr(0, 2));
    int to   = strToSquare(uci.substr(2, 2));
    PieceType promo = PieceType::None;
    if (uci.size() >= 5) {
        switch (uci[4]) {
            case 'q': case 'Q': promo = PieceType::Queen; break;
            case 'r': case 'R': promo = PieceType::Rook; break;
            case 'b': case 'B': promo = PieceType::Bishop; break;
            case 'n': case 'N': promo = PieceType::Knight; break;
            default: break;
        }
    }
    auto legal = generateLegalMoves();
    for (const auto& m : legal) {
        if (m.from == from && m.to == to && m.promotion == promo) return m;
    }
    return std::nullopt;
}

std::string ChessBoard::moveToSAN(const Move& m) const {
    if (!m.isValid()) return "?";
    Piece moving = squares[m.from];
    PieceType pt = pieceType(moving);
    bool isCap = (squares[m.to] != Piece::Empty) || m.isEnPassant;
    std::string san;

    if (pt == PieceType::King && std::abs(squareFile(m.to) - squareFile(m.from)) == 2) {
        san = (squareFile(m.to) == 6) ? "O-O" : "O-O-O";
    } else {
        if (pt != PieceType::Pawn) {
            static constexpr char kP[] = " PNBRQK";
            uint8_t ptIdx = static_cast<uint8_t>(pt);
            if (ptIdx >= 1 && ptIdx <= 6) san.push_back(kP[ptIdx]);
            auto legal = generateLegalMoves();
            bool sameFile = false, sameRank = false, ambig = false;
            for (const auto& o : legal) {
                if (o.from != m.from && o.to == m.to && squares[o.from] == moving) {
                    ambig = true;
                    if (squareFile(o.from) == squareFile(m.from)) sameFile = true;
                    if (squareRank(o.from) == squareRank(m.from)) sameRank = true;
                }
            }
            if (ambig) {
                if (!sameFile) san.push_back(static_cast<char>('a' + squareFile(m.from)));
                else if (!sameRank) san.push_back(static_cast<char>('1' + squareRank(m.from)));
                else san += squareToStr(m.from);
            }
        } else if (isCap) {
            san.push_back(static_cast<char>('a' + squareFile(m.from)));
        }
        if (isCap) san.push_back('x');
        san += squareToStr(m.to);
        if (m.promotion != PieceType::None) {
            static constexpr char kP[] = " PNBRQK";
            uint8_t prIdx = static_cast<uint8_t>(m.promotion);
            if (prIdx >= 1 && prIdx <= 6) {
                san.push_back('=');
                san.push_back(kP[prIdx]);
            }
        }
    }

    ChessBoard after = applyMove(m);
    if (after.inCheck(after.sideToMove)) {
        san.push_back(after.generateLegalMoves().empty() ? '#' : '+');
    }
    return san;
}

std::vector<int> ChessBoard::sliderPath(int fromSq, int toSq, PieceType pt) {
    std::vector<int> path;
    if (pt != PieceType::Bishop && pt != PieceType::Rook && pt != PieceType::Queen) return path;
    int f1 = squareFile(fromSq), r1 = squareRank(fromSq);
    int f2 = squareFile(toSq),   r2 = squareRank(toSq);
    int df = (f2 > f1) ? 1 : (f2 < f1 ? -1 : 0);
    int dr = (r2 > r1) ? 1 : (r2 < r1 ? -1 : 0);
    if (df == 0 && dr == 0) return path;
    if (df != 0 && dr != 0 && std::abs(f2 - f1) != std::abs(r2 - r1)) return path;
    int cf = f1 + df, cr = r1 + dr;
    while (cf != f2 || cr != r2) {
        if (!validSquare(cf, cr)) { path.clear(); break; }
        path.push_back(makeSquare(cf, cr));
        cf += df; cr += dr;
    }
    return path;
}

static int countMatches(const std::array<Piece, 64>& a, const std::array<Piece, 64>& b) {
    int m = 0;
    for (int i = 0; i < 64; ++i) if (a[i] == b[i]) m++;
    return m;
}

ChessBoard::DiffMatch ChessBoard::inferMovesFromObservedGrid(const std::array<Piece, 64>& observed, int minMatchedSquares) const {
    DiffMatch best;
    // If grid hasn't changed, return empty moves with current match count
    int sameCount = countMatches(squares, observed);
    if (sameCount == 64) {
        best.matchedSquares = 64;
        return best;
    }

    auto legal1 = generateLegalMoves();
    int best1Score = -1, second1Score = -1;
    Move best1Move{};
    for (const auto& m : legal1) {
        ChessBoard nb = applyMove(m);
        int sc = countMatches(nb.squares, observed);
        if (sc > best1Score) {
            second1Score = best1Score;
            best1Score = sc;
            best1Move = m;
        } else if (sc > second1Score) {
            second1Score = sc;
        }
    }

    if (best1Score >= minMatchedSquares && best1Score > sameCount) {
        best.moves = {best1Move};
        best.matchedSquares = best1Score;
        best.ambiguous = (best1Score == second1Score);
        return best;
    }

    // Try 2-ply (e.g., player moved + fast AI/opponent replied between snapshots).
    // For any valid 2-ply sequence (m1, m2), squares[m1.from] MUST differ from observed[m1.from]
    // (m1 vacates m1.from, and even if m2 lands on m1.from it is the opposite color).
    // Filtering by changed origin/destination squares finds 100% of 2-ply replies in microseconds.
    int best2Score = -1;
    std::vector<Move> best2Moves;
    std::vector<Move> cand1;
    cand1.reserve(legal1.size());
    for (const auto& m1 : legal1) {
        if (squares[m1.from] != observed[m1.from]) {
            cand1.push_back(m1);
        }
    }
    if (cand1.empty() && minMatchedSquares < 64) {
        cand1 = legal1;
    }

    int outer = 0;
    for (const auto& m1 : cand1) {
        if (++outer > 24) break;
        ChessBoard b1 = applyMove(m1);
        auto legal2 = b1.generateLegalMoves();
        int inner = 0;
        for (const auto& m2 : legal2) {
            // When requiring an exact 64/64 match, m2.from must be empty in observed and m2.to must hold b1.sideToMove.
            if (minMatchedSquares >= 64) {
                if (observed[m2.from] != Piece::Empty) continue;
                if (pieceColor(observed[m2.to]) != b1.sideToMove) continue;
            } else {
                if (b1.squares[m2.from] == observed[m2.from] && b1.squares[m2.to] == observed[m2.to]) continue;
            }
            if (++inner > 32) break;
            ChessBoard b2 = b1.applyMove(m2);
            int sc = countMatches(b2.squares, observed);
            if (sc > best2Score) {
                best2Score = sc;
                best2Moves = {m1, m2};
            }
            if (best2Score == 64) break;
        }
        if (best2Score == 64) break;
    }

    if (best2Score >= minMatchedSquares && best2Score > sameCount && best2Score > best1Score) {
        best.moves = best2Moves;
        best.matchedSquares = best2Score;
        return best;
    }

    best.matchedSquares = sameCount;
    return best;
}

std::vector<ChessBoard::HangingPiece> ChessBoard::findHangingPieces() const {
    std::vector<HangingPiece> out;
    for (int sq = 0; sq < 64; ++sq) {
        Piece p = squares[sq];
        if (p == Piece::Empty) continue;
        PieceType pt = pieceType(p);
        if (pt == PieceType::King) continue;
        Color owner = pieceColor(p);
        Color enemy = opposite(owner);
        auto atk = attackersOf(sq, enemy);
        if (atk.empty()) continue;
        auto def = attackersOf(sq, owner);
        int myVal = pieceValueCp(pt);
        int lowestAtkVal = 99999;
        for (int asq : atk) {
            int av = pieceValueCp(pieceType(squares[asq]));
            if (av < lowestAtkVal) lowestAtkVal = av;
        }
        bool undef = def.empty();
        bool winningTrade = (lowestAtkVal + 50 < myVal); // e.g., Queen/Rook attacked by Pawn/Minor
        if (undef || winningTrade) {
            out.push_back({sq, owner, undef});
        }
    }
    return out;
}

int ChessBoard::materialScore(Color c) const {
    int total = 0;
    for (Piece p : squares) {
        if (pieceColor(p) == c && pieceType(p) != PieceType::King) {
            total += pieceValueCp(pieceType(p));
        }
    }
    return total;
}

} // namespace chessdad

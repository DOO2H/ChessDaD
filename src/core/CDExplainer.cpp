#include "CDExplainer.hpp"
#include "CDOpeningBook.hpp"
#include <algorithm>
#include <cmath>
#include <iomanip>
#include <sstream>

namespace chessdad {

std::string MoveExplainer::pieceName(PieceType pt, Language lang) {
    if (lang == Language::Arabic) {
        switch (pt) {
            case PieceType::Pawn:   return "البيدق";
            case PieceType::Knight: return "الحصان";
            case PieceType::Bishop: return "الفيل";
            case PieceType::Rook:   return "الرخ";
            case PieceType::Queen:  return "الوزير";
            case PieceType::King:   return "الملك";
            default:                return "قطعة";
        }
    } else {
        switch (pt) {
            case PieceType::Pawn:   return "pawn";
            case PieceType::Knight: return "knight";
            case PieceType::Bishop: return "bishop";
            case PieceType::Rook:   return "rook";
            case PieceType::Queen:  return "queen";
            case PieceType::King:   return "king";
            default:                return "piece";
        }
    }
}

static std::string formatCpDelta(int cp) {
    std::ostringstream oss;
    oss << std::fixed << std::setprecision(1) << (cp / 100.0);
    return oss.str();
}

static bool isHanging(const ChessBoard& b, int sq, Color owner) {
    Piece p = b.at(sq);
    if (p == Piece::Empty || pieceColor(p) != owner || pieceType(p) == PieceType::King) return false;
    auto atks = b.attackersOf(sq, opposite(owner));
    if (atks.empty()) return false;
    auto defs = b.attackersOf(sq, owner);
    if (defs.empty()) return true;
    // Attacked by strictly lower-value piece
    int myVal = pieceValueCp(pieceType(p));
    for (int asq : atks) {
        if (pieceValueCp(pieceType(b.at(asq))) < myVal) return true;
    }
    return false;
}

bool MoveExplainer::detectsFork(const ChessBoard& before, const Move& m, std::vector<int>* forkedSquares) {
    Color us = before.sideToMove;
    Color them = opposite(us);
    ChessBoard after = before.applyMove(m);
    Piece moved = after.at(m.to);
    PieceType myPt = pieceType(moved);
    int myVal = pieceValueCp(myPt);

    std::vector<int> targets;
    for (int sq = 0; sq < 64; ++sq) {
        Piece p = after.at(sq);
        if (pieceColor(p) != them) continue;
        // Check if our moved piece at m.to directly attacks sq
        auto atks = after.attackersOf(sq, us);
        if (std::find(atks.begin(), atks.end(), m.to) == atks.end()) continue;
        PieceType tpt = pieceType(p);
        int tval = pieceValueCp(tpt);
        bool undef = after.attackersOf(sq, them).empty();
        // Meaningful fork targets: King, higher-value piece, or undefended non-pawn (or rook/queen)
        if (tpt == PieceType::King || tval > myVal || (undef && tpt != PieceType::Pawn)) {
            targets.push_back(sq);
        }
    }
    if (targets.size() >= 2) {
        if (forkedSquares) *forkedSquares = targets;
        return true;
    }
    return false;
}

bool MoveExplainer::detectsPin(const ChessBoard& before, const Move& m, int* pinnedSq) {
    Color us = before.sideToMove;
    Color them = opposite(us);
    ChessBoard after = before.applyMove(m);
    for (int sq = 0; sq < 64; ++sq) {
        Piece p = after.at(sq);
        if (pieceColor(p) != them || pieceType(p) == PieceType::King) continue;
        if (!before.isPinned(sq, them) && after.isPinned(sq, them)) {
            if (pinnedSq) *pinnedSq = sq;
            return true;
        }
    }
    return false;
}

bool MoveExplainer::detectsSkewer(const ChessBoard& before, const Move& m, int* frontSq, int* backSq) {
    Color us = before.sideToMove;
    Color them = opposite(us);
    ChessBoard after = before.applyMove(m);
    Piece moved = after.at(m.to);
    PieceType pt = pieceType(moved);
    if (pt != PieceType::Bishop && pt != PieceType::Rook && pt != PieceType::Queen) return false;

    static constexpr int kDirs[8][2] = {{1,0},{-1,0},{0,1},{0,-1},{1,1},{1,-1},{-1,1},{-1,-1}};
    int start = (pt == PieceType::Bishop) ? 4 : 0;
    int end   = (pt == PieceType::Rook)   ? 4 : 8;
    int f0 = squareFile(m.to), r0 = squareRank(m.to);

    for (int i = start; i < end; ++i) {
        int nf = f0 + kDirs[i][0], nr = r0 + kDirs[i][1];
        int firstEnemy = -1;
        while (validSquare(nf, nr)) {
            int sq = makeSquare(nf, nr);
            Piece p = after.at(sq);
            if (p != Piece::Empty) {
                if (pieceColor(p) == them) {
                    if (firstEnemy < 0) {
                        firstEnemy = sq;
                    } else {
                        int v1 = pieceValueCp(pieceType(after.at(firstEnemy)));
                        int v2 = pieceValueCp(pieceType(p));
                        // Front piece is more valuable (e.g. King/Queen/Rook) and back piece is at least a minor/rook/queen
                        if (v1 > v2 && v2 >= 300) {
                            if (frontSq) *frontSq = firstEnemy;
                            if (backSq)  *backSq  = sq;
                            return true;
                        }
                        break;
                    }
                } else {
                    break;
                }
            }
            nf += kDirs[i][0]; nr += kDirs[i][1];
        }
    }
    return false;
}

bool MoveExplainer::detectsDiscoveredAttack(const ChessBoard& before, const Move& m, int* targetSq) {
    Color us = before.sideToMove;
    Color them = opposite(us);
    ChessBoard after = before.applyMove(m);
    for (int sq = 0; sq < 64; ++sq) {
        Piece p = after.at(sq);
        if (pieceColor(p) != them) continue;
        PieceType tpt = pieceType(p);
        if (tpt == PieceType::Pawn) continue;
        auto beforeAtks = before.attackersOf(sq, us);
        auto afterAtks  = after.attackersOf(sq, us);
        for (int asq : afterAtks) {
            if (asq == m.to) continue; // direct attack by moved piece, not discovered
            if (std::find(beforeAtks.begin(), beforeAtks.end(), asq) == beforeAtks.end()) {
                // Newly uncovered slider attack!
                if (tpt == PieceType::King || pieceValueCp(tpt) >= 320) {
                    if (targetSq) *targetSq = sq;
                    return true;
                }
            }
        }
    }
    return false;
}

bool MoveExplainer::detectsSavesHangingPiece(const ChessBoard& before, const Move& m) {
    Color us = before.sideToMove;
    if (!isHanging(before, m.from, us)) return false;
    ChessBoard after = before.applyMove(m);
    return !isHanging(after, m.to, us);
}

bool MoveExplainer::isPassedPawnMove(const ChessBoard& after, int toSq, Color us) {
    if (pieceType(after.at(toSq)) != PieceType::Pawn) return false;
    Color them = opposite(us);
    Piece enemyPawn = makePiece(them, PieceType::Pawn);
    int f = squareFile(toSq), r = squareRank(toSq);
    int dir = (us == Color::White) ? 1 : -1;
    for (int nr = r + dir; nr >= 0 && nr < 8; nr += dir) {
        for (int df = -1; df <= 1; ++df) {
            if (validSquare(f + df, nr) && after.at(makeSquare(f + df, nr)) == enemyPawn) {
                return false;
            }
        }
    }
    return (us == Color::White) ? (r >= 4) : (r <= 3);
}

MoveExplanation MoveExplainer::explainMove(const ChessBoard& boardBefore,
                                           const AnalysisResult& analysis,
                                           const std::optional<ChessBoard>& boardBeforeOpponent,
                                           const std::optional<Move>& opponentLastMove) {
    MoveExplanation exp;
    exp.moveUCI = analysis.bestMoveUCI;

    // 1. Analyze opponent's last move threat (if available)
    if (boardBeforeOpponent && opponentLastMove && opponentLastMove->isValid()) {
        const ChessBoard& oppBefore = *boardBeforeOpponent;
        const Move& oppMove = *opponentLastMove;
        Color opp = oppBefore.sideToMove;
        Color us  = opposite(opp);
        std::string oppSan = oppBefore.moveToSAN(oppMove);
        if (boardBefore.inCheck(us)) {
            exp.opponentThreatAr = "آخر نقلة للخصم (" + oppSan + ") تضع ملكك تحت الكش مباشرة.";
            exp.opponentThreatEn = "Opponent's last move (" + oppSan + ") puts your king in check.";
        } else {
            // Find most valuable friendly piece newly attacked/hanging
            int bestThreatSq = -1;
            int bestVal = 0;
            for (int sq = 0; sq < 64; ++sq) {
                if (pieceColor(boardBefore.at(sq)) == us && isHanging(boardBefore, sq, us)) {
                    int v = pieceValueCp(pieceType(boardBefore.at(sq)));
                    if (v > bestVal) { bestVal = v; bestThreatSq = sq; }
                }
            }
            if (bestThreatSq >= 0) {
                PieceType tpt = pieceType(boardBefore.at(bestThreatSq));
                exp.opponentThreatAr = "تهديد الخصم (" + oppSan + "): يهدد أخذ " + pieceName(tpt, Language::Arabic) + " على " + squareToStr(bestThreatSq) + ".";
                exp.opponentThreatEn = "Opponent threat (" + oppSan + "): threatens your " + pieceName(tpt, Language::English) + " on " + squareToStr(bestThreatSq) + ".";
            } else if (detectsFork(oppBefore, oppMove)) {
                exp.opponentThreatAr = "تهديد الخصم (" + oppSan + "): يشكّل شوكة مزدوجة على قطعك.";
                exp.opponentThreatEn = "Opponent threat (" + oppSan + "): creates a double attack / fork.";
            } else {
                exp.opponentThreatAr = "آخر نقلة للخصم: " + oppSan + " (تضغط على الوضع بدون تهديد فوري مباشر).";
                exp.opponentThreatEn = "Opponent's last move: " + oppSan + " (positional pressure, no immediate material threat).";
            }
        }
    }

    auto maybeMove = boardBefore.parseUCI(analysis.bestMoveUCI);
    if (!maybeMove) {
        exp.headlineAr = "لا توجد نقلة قانونية متاحة.";
        exp.headlineEn = "No legal move available.";
        return exp;
    }

    Move m = *maybeMove;
    exp.moveSAN = boardBefore.moveToSAN(m);
    ChessBoard after = boardBefore.applyMove(m);
    Color us = boardBefore.sideToMove;
    Color them = opposite(us);
    Piece moving = boardBefore.at(m.from);
    Piece captured = boardBefore.at(m.to);
    PieceType movingPt = pieceType(moving);

    auto addReason = [&](TacticalTag tag, const std::string& ar, const std::string& en) {
        exp.tags.push_back(tag);
        exp.reasonsAr.push_back(ar);
        exp.reasonsEn.push_back(en);
    };

    // Checkmate / Check
    if (after.inCheck(them)) {
        if (after.generateLegalMoves().empty()) {
            addReason(TacticalTag::Checkmate,
                      "كش مات حاسمة تُنهي المباراة فوراً!",
                      "Delivers immediate checkmate!");
        } else {
            addReason(TacticalTag::Check,
                      "توجه كش للملك وتُجبر الخصم على الدفاع وتكسب الإيقاع.",
                      "Gives check, forcing the opponent to respond and gaining tempo.");
        }
    }

    // Promotion
    if (m.promotion != PieceType::None) {
        addReason(TacticalTag::Promotion,
                  "ترقية البيدق إلى " + pieceName(m.promotion, Language::Arabic) + " لقلب الميزان المادي.",
                  "Promotes the pawn to a " + pieceName(m.promotion, Language::English) + " for decisive material.");
    }

    // Capture / Free piece
    if (captured != Piece::Empty || m.isEnPassant) {
        PieceType capPt = m.isEnPassant ? PieceType::Pawn : pieceType(captured);
        bool wasUndefended = boardBefore.attackersOf(m.to, them).empty();
        if (wasUndefended) {
            addReason(TacticalTag::FreePiece,
                      "تلتقط " + pieceName(capPt, Language::Arabic) + " مجاناً بدون حماية على " + squareToStr(m.to) + ".",
                      "Captures an undefended " + pieceName(capPt, Language::English) + " on " + squareToStr(m.to) + " for free.");
        } else if (pieceValueCp(capPt) > pieceValueCp(movingPt)) {
            addReason(TacticalTag::Capture,
                      "تبديل رابح: تأخذ " + pieceName(capPt, Language::Arabic) + " بقطعة أقل قيمة.",
                      "Winning capture: takes the " + pieceName(capPt, Language::English) + " with a lower-value piece.");
        } else {
            addReason(TacticalTag::Capture,
                      "أخذ تكتيكي لـ" + pieceName(capPt, Language::Arabic) + " على " + squareToStr(m.to) + " لتحسين الموقف.",
                      "Tactical capture of the " + pieceName(capPt, Language::English) + " on " + squareToStr(m.to) + ".");
        }
    }

    // Fork
    std::vector<int> forked;
    if (detectsFork(boardBefore, m, &forked) && forked.size() >= 2) {
        addReason(TacticalTag::Fork,
                  "شوكة مزدوجة (Fork): تهاجم قطعتين للخصم في وقت واحد (" + squareToStr(forked[0]) + " و " + squareToStr(forked[1]) + ").",
                  "Double attack (Fork): attacks two enemy targets simultaneously (" + squareToStr(forked[0]) + " and " + squareToStr(forked[1]) + ").");
    }

    // Pin
    int pinnedSq = -1;
    if (detectsPin(boardBefore, m, &pinnedSq) && pinnedSq >= 0 && pinnedSq < 64) {
        addReason(TacticalTag::Pin,
                  "تثبيت (Pin): تثبّت " + pieceName(pieceType(after.at(pinnedSq)), Language::Arabic) + " الخصم على " + squareToStr(pinnedSq) + " أمام ملكه.",
                  "Pin: pins the enemy " + pieceName(pieceType(after.at(pinnedSq)), Language::English) + " on " + squareToStr(pinnedSq) + " to their king.");
    }

    // Skewer
    int skFront = -1, skBack = -1;
    if (detectsSkewer(boardBefore, m, &skFront, &skBack) && skFront >= 0 && skBack >= 0) {
        addReason(TacticalTag::Skewer,
                  "سيخ (Skewer): تهاجم قطعة ثمينة على " + squareToStr(skFront) + " وخلفها قطعة أخرى على " + squareToStr(skBack) + ".",
                  "Skewer: attacks a high-value piece on " + squareToStr(skFront) + " with another piece behind it on " + squareToStr(skBack) + ".");
    }

    // Discovered Attack
    int discTarget = -1;
    if (detectsDiscoveredAttack(boardBefore, m, &discTarget) && discTarget >= 0 && discTarget < 64) {
        addReason(TacticalTag::DiscoveredAttack,
                  "هجوم مكشوف (Discovered Attack): تفتح الطريق لقطعة خلفية لتهاجم " + pieceName(pieceType(after.at(discTarget)), Language::Arabic) + " على " + squareToStr(discTarget) + ".",
                  "Discovered attack: uncovers a slider attacking the enemy " + pieceName(pieceType(after.at(discTarget)), Language::English) + " on " + squareToStr(discTarget) + ".");
    }

    // Saves hanging piece
    if (detectsSavesHangingPiece(boardBefore, m)) {
        addReason(TacticalTag::SavesHangingPiece,
                  "دفاع وإنقاذ: تُبعد " + pieceName(movingPt, Language::Arabic) + " عن التهديد وتحفظ المادة.",
                  "Defensive save: rescues your hanging " + pieceName(movingPt, Language::English) + " from capture.");
    }

    // Castling
    if (movingPt == PieceType::King && std::abs(squareFile(m.to) - squareFile(m.from)) == 2) {
        addReason(TacticalTag::Castling,
                  "تبييت (أمان الملك): يحمي الملك ويدخل الرخ إلى المعركة.",
                  "Castling (King Safety): secures the king and activates the rook.");
    }

    // Center control (d4, e4, d5, e5)
    int tf = squareFile(m.to), tr = squareRank(m.to);
    if ((tf == 3 || tf == 4) && (tr == 3 || tr == 4)) {
        addReason(TacticalTag::CenterControl,
                  "السيطرة على المركز (" + squareToStr(m.to) + ") لتوسيع مساحة اللعب وتقييد الخصم.",
                  "Controls the center (" + squareToStr(m.to) + "), gaining space and restricting the opponent.");
    }

    // Opening development
    int fromRank = squareRank(m.from);
    int backRank = (us == Color::White) ? 0 : 7;
    if ((movingPt == PieceType::Knight || movingPt == PieceType::Bishop) && fromRank == backRank && boardBefore.fullmove <= 12) {
        addReason(TacticalTag::Development,
                  "نشر وتطوير " + pieceName(movingPt, Language::Arabic) + " إلى مربع فعّال في الافتتاح.",
                  "Develops the " + pieceName(movingPt, Language::English) + " to an active square in the opening.");
    }

    // Passed pawn
    if (isPassedPawnMove(after, m.to, us)) {
        addReason(TacticalTag::PassedPawn,
                  "دفع بيدق سالك نحو الترقية مما يخلق تهديداً استراتيجياً مستمراً.",
                  "Pushes a passed pawn toward promotion, creating a lasting strategic threat.");
    }

    // Fallback strategic explanation if purely quiet positional move
    if (exp.reasonsAr.empty()) {
        if (!analysis.lines.empty() && analysis.lines[0].normalizedCp() >= 80) {
            addReason(TacticalTag::AttackPlan,
                      "نقلة هجومية تحسّن تنسيق القطع وتزيد الضغط على جناح الخصم.",
                      "Proactive move that improves piece coordination and increases attacking pressure.");
        } else {
            addReason(TacticalTag::DefensePlan,
                      "نقلة استراتيجية متماسكة تحسّن هيكل البيادق وتمنع خطط الخصم.",
                      "Solid positional move that strengthens pawn structure and neutralizes opponent plans.");
        }
    }

    // Headline
    exp.headlineAr = "أفضل نقلة: " + exp.moveSAN + " — " + exp.reasonsAr[0];
    exp.headlineEn = "Best move: " + exp.moveSAN + " — " + exp.reasonsEn[0];

    // Opening Book lookup (0ms ECO recognition)
    if (auto op = OpeningBook::lookup(boardBefore.toFEN())) {
        if (std::string(op->eco) != "A00") {
            exp.openingAr = std::string(op->nameAr) + " (" + op->eco + ")";
            exp.openingEn = std::string(op->nameEn) + " (" + op->eco + ")";
        }
    }

    // MultiPV comparison ("why not move 2")
    if (analysis.lines.size() >= 2 && !analysis.lines[1].bestMove().empty()) {
        int cp1 = analysis.lines[0].normalizedCp();
        int cp2 = analysis.lines[1].normalizedCp();
        int diff = cp1 - cp2;
        if (diff >= 35) {
            auto m2 = boardBefore.parseUCI(analysis.lines[1].bestMove());
            std::string san2 = m2 ? boardBefore.moveToSAN(*m2) : analysis.lines[1].bestMove();
            std::string deltaStr = formatCpDelta(-diff);
            exp.whyNotSecondAr = "لماذا ليس " + san2 + "؟ تفقد (" + deltaStr + ") مقارنة بأفضل نقلة.";
            exp.whyNotSecondEn = "Why not " + san2 + "? Drops (" + deltaStr + ") compared to the best move.";
        }
    }

    return exp;
}

std::string MoveExplanation::formatSummary(Language lang) const {
    std::ostringstream oss;
    if (lang == Language::Arabic) {
        if (!openingAr.empty()) oss << "📖 " << openingAr << "\n";
        if (!opponentThreatAr.empty()) oss << "• " << opponentThreatAr << "\n";
        oss << "★ " << headlineAr;
        for (size_t i = 1; i < reasonsAr.size() && i < 3; ++i) {
            oss << "\n• " << reasonsAr[i];
        }
        if (!whyNotSecondAr.empty()) oss << "\n↳ " << whyNotSecondAr;
    } else {
        if (!openingEn.empty()) oss << "📖 " << openingEn << "\n";
        if (!opponentThreatEn.empty()) oss << "• " << opponentThreatEn << "\n";
        oss << "★ " << headlineEn;
        for (size_t i = 1; i < reasonsEn.size() && i < 3; ++i) {
            oss << "\n• " << reasonsEn[i];
        }
        if (!whyNotSecondEn.empty()) oss << "\n↳ " << whyNotSecondEn;
    }
    return oss.str();
}

BlunderWarning MoveExplainer::classifyBlunder(const ChessBoard& boardBefore,
                                              const Move& candidateMove,
                                              const PVLine& bestLine,
                                              const PVLine& candidateLine,
                                              const BlunderThresholds& thresholds) {
    BlunderWarning w;
    w.candidateUCI = candidateMove.toUCI();
    w.bestMoveUCI  = bestLine.bestMove();

    int bestCp = bestLine.normalizedCp();
    int candCp = candidateLine.normalizedCp();
    int drop   = std::max(0, bestCp - candCp);
    w.evalDropCp = drop;

    // Check if candidate allows opponent forced mate when best move didn't
    if (candidateLine.isMate && candidateLine.mateIn < 0 && !(bestLine.isMate && bestLine.mateIn < 0)) {
        w.allowsMate = true;
        w.mateIn = -candidateLine.mateIn;
        w.severity = BlunderSeverity::Blunder;
        w.reasonAr = "خطأ فادح! هذه النقلة تسمح بكش مات في " + std::to_string(w.mateIn) + ".";
        w.reasonEn = "Blunder! This move allows forced mate in " + std::to_string(w.mateIn) + ".";
        return w;
    }

    if (drop >= thresholds.blunderCp) {
        w.severity = BlunderSeverity::Blunder;
    } else if (drop >= thresholds.mistakeCp) {
        w.severity = BlunderSeverity::Mistake;
    } else if (drop >= thresholds.inaccuracyCp) {
        w.severity = BlunderSeverity::Inaccuracy;
    } else {
        w.severity = BlunderSeverity::None;
        return w;
    }

    // Diagnose WHY it's a blunder/mistake
    ChessBoard after = boardBefore.applyMove(candidateMove);
    Color us = boardBefore.sideToMove;
    std::string specificAr, specificEn;

    // Check if the moved piece or another valuable piece is now hanging
    int hungVal = 0;
    PieceType hungPt = PieceType::None;
    for (int sq = 0; sq < 64; ++sq) {
        if (pieceColor(after.at(sq)) == us && isHanging(after, sq, us)) {
            int v = pieceValueCp(pieceType(after.at(sq)));
            if (v > hungVal) { hungVal = v; hungPt = pieceType(after.at(sq)); }
        }
    }

    if (hungPt != PieceType::None && hungVal >= 300) {
        specificAr = "تترك " + pieceName(hungPt, Language::Arabic) + " بلا حماية";
        specificEn = "hangs the " + pieceName(hungPt, Language::English);
    } else if (bestLine.isMate && bestLine.mateIn > 0) {
        specificAr = "تفوّت كش مات إجبارية في " + std::to_string(bestLine.mateIn);
        specificEn = "misses forced mate in " + std::to_string(bestLine.mateIn);
    } else {
        specificAr = "تفقد أفضلية قدرها −" + formatCpDelta(drop);
        specificEn = "drops −" + formatCpDelta(drop) + " evaluation";
    }

    std::string labelAr = (w.severity == BlunderSeverity::Blunder) ? "تحذير خطأ فادح" :
                          (w.severity == BlunderSeverity::Mistake) ? "تحذير خطأ" : "عدم دقة";
    std::string labelEn = (w.severity == BlunderSeverity::Blunder) ? "Blunder Warning" :
                          (w.severity == BlunderSeverity::Mistake) ? "Mistake Warning" : "Inaccuracy";

    w.reasonAr = labelAr + ": " + specificAr + " (الأفضل: " + bestLine.bestMove() + ").";
    w.reasonEn = labelEn + ": " + specificEn + " (Best: " + bestLine.bestMove() + ").";
    return w;
}

MoveQualityBadge MoveExplainer::classifyMoveQuality(const Move& playedMove,
                                                    const PVLine& bestLine,
                                                    const PVLine& playedLine,
                                                    const BlunderThresholds& thresholds) {
    MoveQualityBadge b;
    b.toSquare = playedMove.to;
    int bestCp = bestLine.normalizedCp();
    int candCp = playedLine.normalizedCp();
    int loss = std::max(0, bestCp - candCp);
    b.cpLoss = loss;

    if (playedMove.toUCI() == bestLine.bestMove() || loss <= 10) {
        b.quality = MoveQuality::Best;
        b.symbol  = "★";
        b.labelAr = "أفضل نقلة";
        b.labelEn = "Best";
    } else if ((playedLine.isMate && playedLine.mateIn < 0) || loss >= thresholds.blunderCp) {
        b.quality = MoveQuality::Blunder;
        b.symbol  = "??";
        b.labelAr = "خطأ فادح";
        b.labelEn = "Blunder";
    } else if (loss >= thresholds.mistakeCp) {
        b.quality = MoveQuality::Mistake;
        b.symbol  = "?";
        b.labelAr = "خطأ";
        b.labelEn = "Mistake";
    } else if (loss >= thresholds.inaccuracyCp) {
        b.quality = MoveQuality::Inaccuracy;
        b.symbol  = "?!";
        b.labelAr = "غير دقيقة";
        b.labelEn = "Inaccuracy";
    } else {
        b.quality = MoveQuality::Great;
        b.symbol  = "!";
        b.labelAr = "نقلة ممتازة";
        b.labelEn = "Great";
    }
    return b;
}

} // namespace chessdad

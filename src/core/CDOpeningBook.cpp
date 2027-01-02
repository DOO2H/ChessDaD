#include "CDOpeningBook.hpp"
#include <cstring>

namespace chessdad {
namespace {

struct BookEntry {
    const char* fenPrefix; // "<placement> <w|b>"
    const char* eco;
    const char* nameEn;
    const char* nameAr;
    const char* bookMoveUCI;
};

// Curated ECO table of major openings & defenses (piece placement + turn).
// Zero runtime allocations, stack-safe, transposition-independent.
static constexpr BookEntry kBook[] = {
    // Starting & First Moves
    {"rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w", "A00", "Starting Position", "بداية المباراة", "e2e4"},
    {"rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b", "B00", "King's Pawn Opening", "افتتاح بيدق الملك", "e7e5"},
    {"rnbqkbnr/pppppppp/8/8/3P4/8/PPP1PPPP/RNBQKBNR b", "A40", "Queen's Pawn Opening", "افتتاح بيدق الوزير", "d7d5"},
    {"rnbqkbnr/pppppppp/8/8/2P5/8/PP1PPPPP/RNBQKBNR b", "A10", "English Opening", "الافتتاح الإنجليزي", "e7e5"},
    {"rnbqkbnr/pppppppp/8/8/8/5N2/PPPPPPPP/RNBQKB1R b", "A04", "Reti Opening", "افتتاح ريتي", "d7d5"},
    {"rnbqkbnr/pppppppp/8/8/5P2/8/PPPPP1PP/RNBQKBNR b", "A02", "Bird's Opening", "افتتاح بيرد", "d7d5"},
    {"rnbqkbnr/pppppppp/8/8/8/1P6/P1PPPPPP/RNBQKBNR b", "A01", "Nimzo-Larsen Attack", "هجوم نيمزو-لارسن", "e7e5"},

    // Open Games (1.e4 e5)
    {"rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w", "C20", "Open Game (1.e4 e5)", "اللعبة المفتوحة", "g1f3"},
    {"rnbqkbnr/pppp1ppp/8/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R b", "C40", "King's Knight Opening", "افتتاح حصان الملك", "b8c6"},
    {"r1bqkbnr/pppp1ppp/2n5/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R w", "C44", "King's Knight (2...Nc6)", "دفاع الحصان الكلاسيكي", "f1b5"},
    {"r1bqkbnr/pppp1ppp/2n5/1B2p3/4P3/5N2/PPPP1PPP/RNBQK2R b", "C60", "Ruy Lopez (Spanish)", "الافتتاح الإسباني (روي لوبيز)", "a7a6"},
    {"r1bqkbnr/1ppp1ppp/p1n5/1B2p3/4P3/5N2/PPPP1PPP/RNBQK2R w", "C70", "Ruy Lopez: Morphy Defense", "الإسباني — دفاع مورفي", "b5a4"},
    {"r1bqkb1r/1ppp1ppp/p1n2n2/4p3/B3P3/5N2/PPPP1PPP/RNBQK2R w", "C78", "Ruy Lopez: Closed", "الافتتاح الإسباني المغلق", "e1g1"},
    {"r1bqkb1r/pppp1ppp/2n2n2/1B2p3/4P3/5N2/PPPP1PPP/RNBQK2R w", "C65", "Ruy Lopez: Berlin Defense", "الإسباني — دفاع برلين", "e1g1"},
    {"r1bqkbnr/pppp1ppp/2n5/4p3/2B1P3/5N2/PPPP1PPP/RNBQK2R b", "C50", "Italian Game", "الافتتاح الإيطالي", "f8c5"},
    {"r1bqk1nr/pppp1ppp/2n5/2b1p3/2B1P3/5N2/PPPP1PPP/RNBQK2R w", "C50", "Giuoco Piano", "الإيطالي الكلاسيكي (جوكو بيانو)", "c2c3"},
    {"r1bqk1nr/pppp1ppp/2n5/2b1p3/1PB1P3/5N2/P1PP1PPP/RNBQK2R b", "C51", "Evans Gambit", "غامبت إيفانز", "c5b4"},
    {"r1bqkb1r/pppp1ppp/2n2n2/4p3/2B1P3/5N2/PPPP1PPP/RNBQK2R w", "C55", "Two Knights Defense", "دفاع الحصانين", "d2d3"},
    {"r1bqkb1r/pppp1ppp/2n2n2/4p1N1/2B1P3/8/PPPP1PPP/RNBQK2R b", "C57", "Knight Attack (Fried Liver)", "هجوم الكبد المقلي (Two Knights)", "d7d5"},
    {"r1bqkbnr/pppp1ppp/2n5/4p3/3PP3/5N2/PPP2PPP/RNBQKB1R b", "C45", "Scotch Game", "الافتتاح الإسكتلندي", "e5d4"},
    {"r1bqkb1r/pppp1ppp/2n2n2/4p3/4P3/2N2N2/PPPP1PPP/R1BQKB1R w", "C47", "Four Knights Game", "لعبة الأحصنة الأربعة", "f1b5"},
    {"rnbqkb1r/pppp1ppp/5n2/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R w", "C42", "Petrov's Defense", "دفاع بتروف (الروسي)", "f3e5"},
    {"rnbqkbnr/ppp2ppp/3p4/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R w", "C41", "Philidor Defense", "دفاع فيليدور", "d2d4"},
    {"rnbqkbnr/pppp1ppp/8/4p3/4PP2/8/PPPP2PP/RNBQKBNR b", "C30", "King's Gambit", "غامبت الملك", "e5f4"},
    {"rnbqkbnr/pppp1ppp/8/4p3/4P3/2N5/PPPP1PPP/R1BQKBNR b", "C25", "Vienna Game", "افتتاح فيينا", "g8f6"},
    {"rnbqkbnr/pppp1ppp/8/4p3/2B1P3/8/PPPP1PPP/RNBQK1NR b", "C23", "Bishop's Opening", "افتتاح الفيل", "g8f6"},
    {"r1bqkbnr/pppp1ppp/2n5/4p3/4P3/2P2N2/PP1P1PPP/RNBQKB1R b", "C44", "Ponziani Opening", "افتتاح بونزياني", "g8f6"},
    {"rnbqkbnr/pppp1ppp/8/4p3/4P2Q/8/PPPP1PPP/RNB1KBNR b", "C20", "Wayward Queen Attack", "هجوم الوزير المبكر (كش الراعي)", "b8c6"},

    // Sicilian Defense (1.e4 c5)
    {"rnbqkbnr/pp1ppppp/8/2p5/4P3/8/PPPP1PPP/RNBQKBNR w", "B20", "Sicilian Defense", "الدفاع الصقلي", "g1f3"},
    {"rnbqkbnr/pp1ppppp/8/2p5/4P3/5N2/PPPP1PPP/RNBQKB1R b", "B27", "Sicilian: Open", "الدفاع الصقلي المفتوح", "d7d6"},
    {"rnbqkbnr/pp2pppp/3p4/2p5/4P3/5N2/PPPP1PPP/RNBQKB1R w", "B50", "Sicilian: 2...d6", "الدفاع الصقلي (2...d6)", "d2d4"},
    {"rnbqkb1r/pp2pppp/3p1n2/8/3NP3/2N5/PPP2PPP/R1BQKB1R b", "B56", "Sicilian: Classical", "الدفاع الصقلي الكلاسيكي", "a7a6"},
    {"rnbqkb1r/1p2pppp/p2p1n2/8/3NP3/2N5/PPP2PPP/R1BQKB1R w", "B90", "Sicilian: Najdorf", "الصقلي — تفريع نايدورف", "f1e3"},
    {"rnbqkb1r/pp2pp1p/3p1np1/8/3NP3/2N5/PPP2PPP/R1BQKB1R w", "B70", "Sicilian: Dragon", "الصقلي — تفريع التنين", "c1e3"},
    {"r1bqkbnr/pp1ppppp/2n5/2p5/4P3/5N2/PPPP1PPP/RNBQKB1R w", "B30", "Sicilian: 2...Nc6", "الدفاع الصقلي (2...Nc6)", "d2d4"},
    {"rnbqkbnr/pp1p1ppp/4p3/2p5/4P3/5N2/PPPP1PPP/RNBQKB1R w", "B40", "Sicilian: 2...e6 (Kan/Taimanov)", "الصقلي — كان / تايمانوف", "d2d4"},
    {"rnbqkbnr/pp1ppppp/8/2p5/4P3/2P5/PP1P1PPP/RNBQKBNR b", "B22", "Sicilian: Alapin", "الصقلي — تفريع ألابين", "g8f6"},
    {"rnbqkbnr/pp1ppppp/8/2p5/4P3/2N5/PPPP1PPP/R1BQKBNR b", "B23", "Sicilian: Closed", "الدفاع الصقلي المغلق", "b8c6"},
    {"r1bqkbnr/pp1ppppp/2n5/1Bp5/4P3/5N2/PPPP1PPP/RNBQK2R b", "B30", "Sicilian: Rossolimo", "الصقلي — روسوليمو", "g7g6"},

    // French, Caro-Kann, Scandinavian, Pirc, Alekhine
    {"rnbqkbnr/pppp1ppp/4p3/8/4P3/8/PPPP1PPP/RNBQKBNR w", "C00", "French Defense", "الدفاع الفرنسي", "d2d4"},
    {"rnbqkbnr/ppp2ppp/4p3/3p4/3PP3/8/PPP2PPP/RNBQKBNR w", "C01", "French Defense: Main Line", "الدفاع الفرنسي — الخط الرئيسي", "b1c3"},
    {"rnbqkbnr/ppp2ppp/4p3/3pP3/3P4/8/PPP2PPP/RNBQKBNR b", "C02", "French: Advance Variation", "الفرنسي — تفريع التقدم", "c7c5"},
    {"rnbqkbnr/pp1ppppp/2p5/8/4P3/8/PPPP1PPP/RNBQKBNR w", "B10", "Caro-Kann Defense", "دفاع كارو-كان", "d2d4"},
    {"rnbqkbnr/pp2pppp/2p5/3p4/3PP3/8/PPP2PPP/RNBQKBNR w", "B12", "Caro-Kann: Main Line", "كارو-كان — الخط الرئيسي", "b1c3"},
    {"rnbqkbnr/pp2pppp/2p5/3pP3/3P4/8/PPP2PPP/RNBQKBNR b", "B12", "Caro-Kann: Advance", "كارو-كان — تفريع التقدم", "c8f5"},
    {"rnbqkbnr/ppp1pppp/8/3p4/4P3/8/PPPP1PPP/RNBQKBNR w", "B01", "Scandinavian Defense", "الدفاع الإسكندنافي", "e4d5"},
    {"rnbqkbnr/ppp1pppp/3p4/8/4P3/8/PPPP1PPP/RNBQKBNR w", "B07", "Pirc Defense", "دفاع بيرك", "d2d4"},
    {"rnbqkb1r/pppppppp/5n2/8/4P3/8/PPPP1PPP/RNBQKBNR w", "B02", "Alekhine's Defense", "دفاع أليخين", "e4e5"},
    {"rnbqkbnr/pppppp1p/6p1/8/4P3/8/PPPP1PPP/RNBQKBNR w", "B06", "Modern Defense", "الدفاع الحديث", "d2d4"},

    // Queen's Pawn, Queen's Gambit, London, Slav
    {"rnbqkbnr/ppp1pppp/8/3p4/3P4/8/PPP1PPPP/RNBQKBNR w", "D00", "Closed Game (1.d4 d5)", "اللعبة المغلقة (1.d4 d5)", "c2c4"},
    {"rnbqkbnr/ppp1pppp/8/3p4/2PP4/8/PP2PPPP/RNBQKBNR b", "D06", "Queen's Gambit", "غامبت الوزير", "e7e6"},
    {"rnbqkbnr/ppp2ppp/4p3/3p4/2PP4/8/PP2PPPP/RNBQKBNR w", "D30", "Queen's Gambit Declined", "غامبت الوزير المرفوض", "b1c3"},
    {"rnbqkbnr/ppp1pppp/8/8/2pP4/8/PP2PPPP/RNBQKBNR w", "D20", "Queen's Gambit Accepted", "غامبت الوزير المقبول", "g1f3"},
    {"rnbqkbnr/pp2pppp/2p5/3p4/2PP4/8/PP2PPPP/RNBQKBNR w", "D10", "Slav Defense", "الدفاع السلافي", "g1f3"},
    {"rnbqkbnr/ppp1pppp/8/3p4/3P1B2/8/PPP1PPPP/RN1QKBNR b", "D00", "London System", "نظام لندن", "g8f6"},
    {"rnbqkb1r/ppp1pppp/5n2/3p4/3P1B2/5N2/PPP1PPPP/RN1QKB1R b", "D02", "London System (Main)", "نظام لندن الكلاسيكي", "c7c5"},
    {"rnbqkb1r/ppp1pppp/5n2/3p4/3P4/5N2/PPP1PPPP/RNBQKB1R w", "D02", "Queen's Pawn: 2.Nf3", "بيدق الوزير (2.Nf3)", "c1f4"},

    // Indian Defenses (1.d4 Nf6)
    {"rnbqkb1r/pppppppp/5n2/8/3P4/8/PPP1PPPP/RNBQKBNR w", "A45", "Indian Defense (1.d4 Nf6)", "الدفاع الهندي", "c2c4"},
    {"rnbqkb1r/pppppppp/5n2/8/2PP4/8/PP2PPPP/RNBQKBNR b", "A50", "Indian Game (2.c4)", "الهندي (2.c4)", "e7e6"},
    {"rnbqkb1r/pppppp1p/5np1/8/2PP4/2N5/PP2PPPP/R1BQKBNR b", "E60", "King's Indian Defense", "الدفاع الهندي للملك", "f8g7"},
    {"rnbqk2r/ppppppbp/5np1/8/2PPP3/2N5/PP3PPP/R1BQKBNR b", "E70", "King's Indian: Classical", "الهندي للملك — الكلاسيكي", "d7d6"},
    {"rnbqkb1r/ppp1pp1p/5np1/3p4/2PP4/2N5/PP2PPPP/R1BQKBNR w", "D80", "Grunfeld Defense", "دفاع غرونفيلد", "c4d5"},
    {"rnbqk2r/pppp1ppp/4pn2/8/1bPP4/2N5/PP2PPPP/R1BQKBNR w", "E20", "Nimzo-Indian Defense", "الدفاع النيمزو-هندي", "e2e3"},
    {"rnbqkb1r/p1pp1ppp/1p2pn2/8/2PP4/5N2/PP2PPPP/RNBQKB1R w", "E12", "Queen's Indian Defense", "الدفاع الهندي للوزير", "g2g3"},
    {"rnbqkb1r/pppp1ppp/4pn2/8/2PP4/6P1/PP2PP1P/RNBQKBNR b", "E00", "Catalan Opening", "الافتتاح الكتالوني", "d7d5"},
    {"rnbqkb1r/pp1ppppp/5n2/2pP4/2P5/8/PP2PPPP/RNBQKBNR b", "A60", "Benoni Defense", "دفاع بينوني", "e7e6"},
    {"rnbqkb1r/p2ppppp/5n2/1ppP4/2P5/8/PP2PPPP/RNBQKBNR w", "A57", "Benko Gambit", "غامبت بينكو", "c4b5"},
    {"rnbqkbnr/ppppp1pp/8/5p2/3P4/8/PPP1PPPP/RNBQKBNR w", "A80", "Dutch Defense", "الدفاع الهولندي", "g2g3"},
    {"rnbqkb1r/pppppppp/5n2/6B1/3P4/8/PPP1PPPP/RN1QKBNR b", "A45", "Trompowsky Attack", "هجوم ترومبوسكي", "f6e4"},
};

} // namespace

std::optional<OpeningInfo> OpeningBook::lookup(std::string_view fen) {
    if (fen.empty()) return std::nullopt;
    // Extract "<piece_placement> <side_to_move>" (up to the second space).
    size_t sp1 = fen.find(' ');
    if (sp1 == std::string_view::npos) return std::nullopt;
    size_t sp2 = fen.find(' ', sp1 + 1);
    std::string_view prefix = (sp2 == std::string_view::npos) ? fen : fen.substr(0, sp2);

    for (const auto& e : kBook) {
        if (prefix == e.fenPrefix) {
            return OpeningInfo{e.eco, e.nameEn, e.nameAr, e.bookMoveUCI};
        }
    }
    return std::nullopt;
}

} // namespace chessdad

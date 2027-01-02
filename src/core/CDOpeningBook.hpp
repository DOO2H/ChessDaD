#pragma once
#include <optional>
#include <string>
#include <string_view>

namespace chessdad {

struct OpeningInfo {
    const char* eco;
    const char* nameEn;
    const char* nameAr;
    const char* bookMoveUCI; // optional principal continuation (may be empty)
};

class OpeningBook {
public:
    // Matches by FEN board placement + side-to-move prefix (first two FEN fields),
    // so transpositions are recognized in O(N) with zero heap allocations.
    static std::optional<OpeningInfo> lookup(std::string_view fen);
};

} // namespace chessdad

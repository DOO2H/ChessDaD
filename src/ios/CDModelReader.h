#pragma once
#import <Foundation/Foundation.h>
#include "../core/CDMoveList.hpp"
#include <vector>

namespace chessdad {
struct ModelCandidate {
    ChessBoard board;
    std::array<Piece,64> alternateSquares{};
    bool hasAlternate = false;
    bool fullFEN = false;
    int priority = 0;
    std::string source;
};
struct ModelReadResult {
    std::vector<ModelCandidate> candidates;
    std::vector<MoveList> moveLists;
    bool hasOrientation = false;
    bool whiteAtBottom = true;
};
}

@interface CDModelReader : NSObject
- (NSArray<NSString *> *)discovered;
// Production entry point. Returns an empty result outside ChessAIRumble.
- (chessdad::ModelReadResult)readFromRoots:(NSArray *)roots;
- (NSString *)discoveryReport;
+ (BOOL)isTargetApplication;
#ifdef CHESSDAD_TESTING
// Test-only entry point compiled exclusively into the local mock test.
- (chessdad::ModelReadResult)readFromRootsForTesting:(NSArray *)roots;
#endif
@end

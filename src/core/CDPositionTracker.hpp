#pragma once
#include "CDAdaptiveVision.hpp"
#include "CDMoveList.hpp"

namespace chessdad {
struct TrackerInput {
    struct Item {
        ChessBoard board;
        std::array<Piece,64> alternate{};
        bool hasAlternate=false;
        bool fullFEN=false;
        int priority=0;
    };
    std::vector<Item> items;
    std::vector<MoveList> moves;
    bool hasOrientation=false;
    bool whiteAtBottom=true;
};
struct TrackerResult {
    bool accepted=false;
    bool changed=false;
    bool newGame=false;
    bool recalibrated=false;
    bool orientationChanged=false;
    bool whiteAtBottom=true;
    BoardRect rect;
    ChessBoard previous;
    std::vector<Move> moves;
    std::string source;
    std::string reason;
};

class PositionTracker {
public:
    CalibrationData calibration;
    ChessBoard board=ChessBoard::startPosition();
    BoardRect lastRect;

    TrackerResult process(const RGBImage& image,BoardRect hint,const TrackerInput& input={},bool forceCalibration=false);
    void requestResync(){tracked_=false;history_.clear();}
    bool hasTrackedPosition() const{return tracked_;}

private:
    bool tracked_=false;
    bool atStart_=false;
    bool displayed_=false;
    std::vector<ChessBoard> history_;
    std::optional<ChessBoard> resolve(const RGBImage& image,const std::array<Piece,64>& squares,
                                      const TrackerInput& input,TrackerResult& result);
};
}

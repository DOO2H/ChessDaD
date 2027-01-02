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
    bool uiHintsReview=false;
};
struct TrackerResult {
    bool accepted=false;
    bool changed=false;
    bool newGame=false;
    bool recalibrated=false;
    bool orientationChanged=false;
    bool whiteAtBottom=true;
    bool isReviewMode=false;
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
    void requestResync(){tracked_=false;displayed_=false;haveSig_=false;haveFrame_=false;badReads_=0;reviewMode_=false;liveForwardMoves_=0;matchedHistory_=false;history_.clear();}
    bool hasTrackedPosition() const{return tracked_;}

private:
    bool tracked_=false;
    bool atStart_=false;
    bool displayed_=false;
    bool haveSig_=false;
    bool haveFrame_=false;
    bool reviewMode_=false;
    bool matchedHistory_=false;
    int liveForwardMoves_=0;
    int badReads_=0;
    std::array<uint8_t,64> sigMean_{}, sigContrast_{};
    std::array<uint8_t,64> frameMean_{}, frameContrast_{};
    std::vector<ChessBoard> history_;
    std::optional<ChessBoard> resolve(const RGBImage& image,const std::array<Piece,64>& squares,
                                      const TrackerInput& input,TrackerResult& result);
};
}

#pragma once
#include "CDBoardRecognizer.hpp"

namespace chessdad {

struct AutoCalibration {
    BoardRect rect;
    CalibrationData calibration;
    bool detectedBoard = false;
    bool isStart = false;
    float boardConfidence = 0.0f;
    float startConfidence = 0.0f;
};

class AdaptiveVision {
public:
    // Fraction of internal grid intersections and square interiors consistent with an 8x8 board.
    static float boardScore(const RGBImage& img, const BoardRect& rect);
    // Detect four corners from the live image. A view-hierarchy rectangle is only a candidate.
    static BoardRect detect(const RGBImage& img, BoardRect viewHint = BoardRect{});
    // Learn templates only when the image really shows a starting position; infer orientation.
    static AutoCalibration autoCalibrate(const RGBImage& img, BoardRect viewHint = BoardRect{},
                                         const CalibrationData* previous = nullptr);
    static bool looksLikeStart(const RGBImage& img, const BoardRect& rect, bool* whiteAtBottom,
                               float* confidence = nullptr, const CalibrationData* previous = nullptr);
    static bool plausible(const std::array<Piece,64>& squares);
    static bool reliable(const RecognitionOutput& out);
};
}

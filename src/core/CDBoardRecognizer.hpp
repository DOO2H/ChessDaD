#pragma once
#include "CDChessTypes.hpp"
#include <array>
#include <cstdint>
#include <string>
#include <vector>

namespace chessdad {

struct BoardRect {
    int x = 0;
    int y = 0;
    int size = 0; // width == height for square 8x8 board
    bool valid() const { return size >= 64; }
};

struct RGBImage {
    int width  = 0;
    int height = 0;
    // Tightly packed RGB (3 bytes per pixel) or RGBA (4 bytes per pixel)
    int channels = 3;
    std::vector<uint8_t> data;

    bool valid() const {
        return width > 0 && height > 0 && (channels == 3 || channels == 4) &&
               data.size() >= static_cast<size_t>(width) * height * channels;
    }
};

struct SquarePatch {
    static constexpr int kDim = 20;
    static constexpr int kPixels = kDim * kDim;
    // RGB normalized 0..1
    std::array<float, kPixels * 3> rgb{};
    // Gradient magnitude normalized (highlight/tint invariant)
    std::array<float, kPixels> grad{};
    float meanLuma = 0.0f;
    float gradEnergy = 0.0f;
};

struct CalibrationData {
    // 13 piece classes (0 = Empty, 1..12 = WP..BK) x 2 square colors (0 = dark, 1 = light)
    std::array<std::array<SquarePatch, 2>, 13> templates{};
    std::array<std::array<bool, 2>, 13>        hasTemplate{};
    bool whiteAtBottom = true;
    bool calibrated    = false;

    std::string serialize() const;
    bool deserialize(const std::string& blob);
};

struct RecognitionOutput {
    std::array<Piece, 64> squares{};
    float                 avgConfidence = 0.0f;
    int                   lowConfidenceCount = 0;
    std::array<float, 64> squareScores{};
    std::array<float, 64> squareMargins{};
    bool                  ok = false;
};

class BoardRecognizer {
public:
    // CV-based automatic 8x8 chessboard rectangle detection inside a screenshot
    static BoardRect detectBoardRect(const RGBImage& img);

    // Extract normalized 20x20 RGB + gradient patch from square (file 0..7, rank 0..7)
    static SquarePatch extractSquarePatch(const RGBImage& img, const BoardRect& rect,
                                          int file, int rank, bool whiteAtBottom);

    // Calibrate all 13 piece classes x 2 square colors from a screenshot of the standard starting position.
    // Synthesizes opposite-color square templates via background-subtraction compositing for K/Q/single-color pieces.
    static CalibrationData calibrateFromStartPosition(const RGBImage& img, const BoardRect& rect, bool whiteAtBottom);
    // Same result written straight into caller-owned (heap) storage, so no ~167 KB CalibrationData temporary sits on the stack.
    static void calibrateFromStartPositionInto(CalibrationData& out, const RGBImage& img, const BoardRect& rect, bool whiteAtBottom);

    // Recognize all 64 squares using calibrated templates (hybrid RGB + tint-invariant gradient ZNCC)
    static RecognitionOutput recognizeBoard(const RGBImage& img, const BoardRect& rect, const CalibrationData& cal);

    // Fast perceptual hash / diff score between two board screenshots (0.0 = identical, >0.015 = likely moved)
    static float boardDiffScore(const RGBImage& a, const RGBImage& b, const BoardRect& rect);
};

} // namespace chessdad

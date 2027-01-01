// Device-like inputs: full iPhone screenshot sizes, RGBA with padded rows,
// 16-bit-per-channel sources converted to 8-bit, and browser chess pages.
#include "../src/core/CDPositionTracker.hpp"
#include <cstdint>
#include <cstdlib>
#include <fstream>
#include <iostream>
#include <string>
#include <vector>

using namespace chessdad;

static RGBImage loadPPM(const std::string& p) {
    RGBImage im; std::ifstream f(p, std::ios::binary);
    std::string m; int q = 0; f >> m >> im.width >> im.height >> q; f.get();
    im.channels = 3;
    if (!f || m != "P6") return {};
    im.data.resize((size_t)im.width * im.height * 3);
    f.read((char*)im.data.data(), im.data.size());
    return im;
}

struct PaddedRGBA {
    int width = 0, height = 0;
    size_t bytesPerRow = 0;
    std::vector<uint8_t> bytes;
};

static PaddedRGBA toPaddedRGBA(const RGBImage& im, size_t pad) {
    PaddedRGBA p;
    p.width = im.width; p.height = im.height;
    p.bytesPerRow = (size_t)im.width * 4 + pad;
    p.bytes.assign(p.bytesPerRow * (size_t)im.height, 0);
    for (int y = 0; y < im.height; ++y) {
        for (int x = 0; x < im.width; ++x) {
            size_t s = ((size_t)y * im.width + x) * im.channels;
            size_t d = (size_t)y * p.bytesPerRow + (size_t)x * 4;
            p.bytes[d] = im.data[s];
            p.bytes[d+1] = im.data[s+1];
            p.bytes[d+2] = im.data[s+2];
            p.bytes[d+3] = 255;
        }
    }
    return p;
}

static RGBImage tightRGBA(const PaddedRGBA& p) {
    RGBImage out;
    out.width = p.width; out.height = p.height; out.channels = 4;
    out.data.resize((size_t)p.width * p.height * 4);
    for (int y = 0; y < p.height; ++y) {
        const uint8_t* row = p.bytes.data() + (size_t)y * p.bytesPerRow;
        uint8_t* dst = out.data.data() + (size_t)y * p.width * 4;
        for (int x = 0; x < p.width; ++x) {
            dst[x*4] = row[x*4];
            dst[x*4+1] = row[x*4+1];
            dst[x*4+2] = row[x*4+2];
            dst[x*4+3] = row[x*4+3];
        }
    }
    return out;
}

static RGBImage from16Bit(const RGBImage& im) {
    RGBImage out = im;
    for (auto& b : out.data) {
        uint16_t wide = (uint16_t)b * 257;
        b = (uint8_t)((wide + 128) / 257);
    }
    return out;
}

static std::string placement(const ChessBoard& b) {
    std::string fen = b.toFEN();
    return fen.substr(0, fen.find(' '));
}

int main() {
    const char* env = std::getenv("CHESSDAD_ROOT");
    std::string root = env ? env : "/workspace/ChessDaD";
    int checks = 0, passed = 0;
    auto check = [&](bool ok, const std::string& name) {
        ++checks; passed += ok;
        std::cout << (ok ? "PASS " : "FAIL ") << name << "\n";
    };
    const std::string startFen = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR";
    const std::string midFen = "r1b2b1r/pppkpppp/n2q1n2/3p4/1P1P1PP1/2P5/P3P2P/RNBQKBNR";

    auto runPair = [&](const std::string& name, RGBImage start, RGBImage mid) {
        check(start.valid() && start.width > 0, name + " loaded " + std::to_string(start.width) + "x" + std::to_string(start.height) + " ch=" + std::to_string(start.channels));
        PositionTracker tracker;
        TrackerResult a = tracker.process(start, BoardRect{});
        std::string fa = a.accepted ? placement(tracker.board) : a.reason;
        check(a.accepted && fa == startFen, name + " start accepted=" + std::to_string(a.accepted) + " " + fa);
        if (!mid.valid()) return;
        TrackerResult b = tracker.process(mid, BoardRect{});
        std::string fb = b.accepted ? placement(tracker.board) : b.reason;
        check(b.accepted && fb == midFen, name + " mid accepted=" + std::to_string(b.accepted) + " " + fb);
    };

    for (const char* label : {"promax", "std"}) {
        RGBImage start = loadPPM(root + "/tests/rendered/device110/phone_" + label + "_start.ppm");
        RGBImage mid = loadPPM(root + "/tests/rendered/device110/phone_" + label + "_pos.ppm");
        runPair(std::string("phone ") + label + " RGB", start, mid);

        PaddedRGBA ps = toPaddedRGBA(start, 64);
        PaddedRGBA pm = toPaddedRGBA(mid, 64);
        check(ps.bytesPerRow == (size_t)start.width * 4 + 64, std::string("padded bytesPerRow ") + label);
        runPair(std::string("phone ") + label + " padded RGBA", tightRGBA(ps), tightRGBA(pm));

        runPair(std::string("phone ") + label + " 16-bit converted", from16Bit(tightRGBA(toPaddedRGBA(start, 32))), from16Bit(tightRGBA(toPaddedRGBA(mid, 32))));
    }

    for (const char* name : {"lichess_promax", "lichess_std", "chesscom_promax", "chesscom_std"}) {
        RGBImage page = loadPPM(root + "/tests/rendered/device110/" + name + ".ppm");
        runPair(std::string("browser ") + name, page, {});
        runPair(std::string("browser padded ") + name, tightRGBA(toPaddedRGBA(page, 96)), {});
    }

    std::cout << "DEVICE INPUT CHECKS: " << passed << "/" << checks << "\n";
    return passed == checks ? 0 : 1;
}

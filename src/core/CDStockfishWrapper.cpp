#include "CDStockfishWrapper.hpp"
#include "CDChessEngineCore.hpp"
#include <algorithm>
#include <atomic>
#include <chrono>
#include <cerrno>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <map>
#include <mutex>
#include <sstream>
#ifdef __APPLE__
#include <os/proc.h>
#endif

// Stockfish 19 headers
#include "attacks.h"
#include "engine.h"
#include "misc.h"
#include "position.h"
#include "score.h"
#include "search.h"
#include "uci.h"
#include "ucioption.h"

namespace chessdad {

namespace {
std::once_flag gSFGlobalInitOnce;
void ensureSFGlobals() {
    std::call_once(gSFGlobalInitOnce, []() {
        Stockfish::Attacks::init();
        Stockfish::Position::init();
    });
}

bool isSafeEngineFEN(const std::string& fen) {
    if (fen.empty() || fen.size() > 160) return false;
    auto b = ChessBoard::fromFEN(fen);
    if (!b) return false;
    int wk = 0, bk = 0, total = 0;
    for (int sq = 0; sq < 64; ++sq) {
        Piece p = b->squares[sq];
        if (p == Piece::Empty) continue;
        ++total;
        if (p == Piece::WK) ++wk;
        else if (p == Piece::BK) ++bk;
        else if (p == Piece::WP || p == Piece::BP) {
            int r = sq >> 3;
            if (r == 0 || r == 7) return false;
        }
    }
    if (wk != 1 || bk != 1 || total > 32) return false;
    // Opponent's king must not already be capturable
    if (b->inCheck(opposite(b->sideToMove))) return false;
    return true;
}

bool validateNNUEFile(const std::string& path, uint64_t& sizeOut, std::string& errOut) {
    sizeOut = 0;
    if (path.empty()) {
        errOut = "NNUE path is empty";
        return false;
    }
    std::error_code ec;
    std::filesystem::path p(path);
    if (!std::filesystem::exists(p, ec) || ec) {
        errOut = "NNUE file not found: " + path;
        return false;
    }
    if (!std::filesystem::is_regular_file(p, ec) || ec) {
        errOut = "NNUE path is not a regular file: " + path;
        return false;
    }
    auto sz = std::filesystem::file_size(p, ec);
    if (ec || sz < 1024 * 1024) {
        errOut = "NNUE file is unreadable or truncated (" + std::to_string(sz) + " bytes): " + path;
        return false;
    }
    sizeOut = static_cast<uint64_t>(sz);
    std::ifstream in(p, std::ios::binary);
    if (!in.is_open() || !in.good()) {
        errOut = "Cannot open NNUE file (" + std::string(std::strerror(errno)) + "): " + path;
        return false;
    }
    unsigned char hdr[16] = {};
    in.read(reinterpret_cast<char*>(hdr), sizeof(hdr));
    if (in.gcount() < (std::streamsize)sizeof(hdr)) {
        errOut = "Failed to read NNUE header: " + path;
        return false;
    }
    uint32_t ver = (uint32_t)hdr[0] | ((uint32_t)hdr[1] << 8) | ((uint32_t)hdr[2] << 16) | ((uint32_t)hdr[3] << 24);
    constexpr uint32_t kStockfish19NNUEVersion = 0x6A448AFAu;
    if (ver != kStockfish19NNUEVersion) {
        std::ostringstream oss;
        oss << "Incompatible or corrupt NNUE header (got 0x" << std::hex << ver
            << ", expected 0x" << kStockfish19NNUEVersion << "): " << path;
        errOut = oss.str();
        return false;
    }
    return true;
}

void parseFormattedScore(const std::string& formatted, PVLine& line) {
    std::istringstream iss(formatted);
    std::string kind;
    int val = 0;
    if (iss >> kind >> val) {
        if (kind == "mate") {
            line.isMate = true;
            line.mateIn = val;
            line.scoreCp = (val > 0) ? (30000 - val * 100) : (-30000 - val * 100);
        } else {
            line.isMate = false;
            line.mateIn = 0;
            line.scoreCp = val;
        }
    }
}
} // namespace

struct StockfishWrapper::Impl {
    mutable std::mutex                 mtx;
    mutable std::mutex                 stopMtx; // Protects engine pointer during stop() vs init/teardown
    mutable std::mutex                 errMtx;  // Dedicated lock for lastError so readers never stall on search
    std::unique_ptr<Stockfish::Engine> engine;
    // True only between go() and wait_for_search_finished(). stop() from the
    // capture thread must not touch the engine while callbacks are being installed.
    std::atomic<bool>                  searching{false};
    std::atomic<bool>                  stopRequested{false};
    std::atomic<bool>                  initialized{false};
    std::atomic<bool>                  networkVerified{false};
    EngineConfig                       lastCfg{};
    int                                maxSafeHashMB = 16;
    int                                maxSafeThreads = 2;
    int                                appliedThreads = -1;
    int                                appliedHashMB = -1;
    int                                appliedMultiPV = -1;
    int                                appliedLimitStrength = -1;
    int                                appliedElo = -1;
    int                                appliedSkill = -1;
    std::string                        nnuePath;
    std::string                        lastError;

    void setError(const std::string& msg) {
        std::lock_guard<std::mutex> lk(errMtx);
        lastError = msg;
    }

    void setOption(const std::string& name, const std::string& value) {
        if (!engine) return;
        std::istringstream is("name " + name + " value " + value);
        engine->get_options().setoption(is);
    }

    void applyConfigLocked(const EngineConfig& cfg);
};

StockfishWrapper::StockfishWrapper() : impl_(std::make_unique<Impl>()) {}
StockfishWrapper::~StockfishWrapper() {
    if (!impl_) return;
    stop();
    std::lock_guard<std::mutex> lock(impl_->mtx);
    if (impl_->engine) {
        impl_->engine->stop();
        impl_->engine->wait_for_search_finished();
        impl_->engine->set_on_update_full([](const auto&) {});
        impl_->engine->set_on_bestmove([](std::string_view, std::string_view) {});
    }
    std::lock_guard<std::mutex> slock(impl_->stopMtx);
    impl_->searching.store(false, std::memory_order_release);
    impl_->initialized.store(false, std::memory_order_release);
    impl_->networkVerified.store(false, std::memory_order_release);
    impl_->engine.reset();
}

bool StockfishWrapper::checkMemoryBudget(uint64_t nnueBytes, int requestedHashMB, int requestedThreads,
                                         uint64_t availableBytes, int& safeHashMB, int& safeThreads,
                                         std::string& errOut) {
    // 0 means platform did not report a limit (e.g., Linux test host) -> allow conservative defaults.
    safeHashMB = std::clamp(requestedHashMB, 4, 32);
    safeThreads = std::clamp(requestedThreads, 1, 2);
    if (availableBytes == 0) return true;

    constexpr uint64_t kMB = 1024ULL * 1024ULL;
    constexpr uint64_t kHeadroomBytes = 28ULL * kMB; // Stockfish runtime + UIKit headroom
    uint64_t minRequired = nnueBytes + 8ULL * kMB + kHeadroomBytes;
    if (availableBytes < minRequired) {
        std::ostringstream oss;
        oss << "Insufficient process memory for Stockfish NNUE ("
            << (availableBytes / kMB) << " MB free, need >= "
            << (minRequired / kMB) << " MB)";
        errOut = oss.str();
        return false;
    }
    uint64_t slack = availableBytes - nnueBytes - kHeadroomBytes;
    int maxHash = static_cast<int>(slack / kMB);
    if (maxHash < safeHashMB) safeHashMB = std::max(4, maxHash);
    if (availableBytes < nnueBytes + 80ULL * kMB) safeThreads = 1;
    if (safeHashMB > 64) safeHashMB = 64;
    return true;
}

bool StockfishWrapper::initialize(const std::string& nnuePath) {
    std::lock_guard<std::mutex> lock(impl_->mtx);
    impl_->initialized = false;
    impl_->networkVerified = false;
    impl_->setError("");

    // Validate NNUE file BEFORE starting Stockfish so Engine::go() -> verify_network()
    // can NEVER call exit(EXIT_FAILURE) and kill the host game process.
    std::string err;
    uint64_t nnueBytes = 0;
    if (!validateNNUEFile(nnuePath, nnueBytes, err)) {
        impl_->setError(err);
        return false;
    }

    // Jetsam guard: check available process memory on iOS before loading ~94 MB NNUE + Hash.
    uint64_t availBytes = 0;
#ifdef __APPLE__
    availBytes = static_cast<uint64_t>(os_proc_available_memory());
#endif
    int safeHash = 16;
    int safeThreads = 2;
    if (!checkMemoryBudget(nnueBytes, 16, 2, availBytes, safeHash, safeThreads, err)) {
        impl_->setError(err);
        return false;
    }
    // Scale Hash headroom to device RAM (up to 128 MB on 6 GB devices like iPhone 13 Pro Max,
    // while keeping strict 16-32 MB Jetsam caps on tighter memory budgets).
    if (availBytes == 0) {
        impl_->maxSafeHashMB = 128;
        impl_->maxSafeThreads = 3;
    } else {
        constexpr uint64_t kMB = 1024ULL * 1024ULL;
        uint64_t headroom = nnueBytes + 48ULL * kMB;
        int maxH = (availBytes > headroom) ? static_cast<int>((availBytes - headroom) / kMB) : safeHash;
        if (availBytes < nnueBytes + 64ULL * kMB) maxH = std::min(maxH, 16);
        else if (availBytes < nnueBytes + 112ULL * kMB) maxH = std::min(maxH, 32);
        else if (availBytes < nnueBytes + 192ULL * kMB) maxH = std::min(maxH, 64);
        else if (availBytes < nnueBytes + 280ULL * kMB) maxH = std::min(maxH, 96);
        else maxH = std::min(maxH, 128);
        impl_->maxSafeHashMB = std::clamp(maxH, 16, 128);
        if (availBytes < nnueBytes + 80ULL * kMB) impl_->maxSafeThreads = 1;
        else if (availBytes < nnueBytes + 140ULL * kMB) impl_->maxSafeThreads = 2;
        else impl_->maxSafeThreads = 3;
    }

    ensureSFGlobals();

    try {
        std::filesystem::path filePath(nnuePath);
        auto freshEngine = std::make_unique<Stockfish::Engine>(std::optional<std::filesystem::path>(filePath.parent_path()));
        freshEngine->set_on_iter([](const auto&) {});
        freshEngine->set_on_update_no_moves([](const auto&) {});
        freshEngine->set_on_start([]() {});
        freshEngine->set_on_verify_network([](std::string_view) {});

        {
            std::lock_guard<std::mutex> slock(impl_->stopMtx);
            impl_->engine = std::move(freshEngine);
        }

        impl_->setOption("EvalFile", nnuePath);
        impl_->nnuePath = nnuePath;

        // Apply Jetsam-safe mobile defaults
        impl_->setOption("Threads", std::to_string(safeThreads));
        impl_->setOption("Hash", std::to_string(safeHash));
        impl_->setOption("MultiPV", "3");
        impl_->appliedThreads = safeThreads;
        impl_->appliedHashMB  = safeHash;
        impl_->appliedMultiPV = 3;
        impl_->appliedLimitStrength = 0;
        impl_->appliedElo = -1;
        impl_->appliedSkill = 20;

        impl_->networkVerified.store(true, std::memory_order_release);
        impl_->initialized.store(true, std::memory_order_release);
        return true;
    } catch (const std::exception& e) {
        impl_->setError(std::string("Stockfish init exception: ") + e.what());
        {
            std::lock_guard<std::mutex> slock(impl_->stopMtx);
            impl_->engine.reset();
        }
        impl_->initialized.store(false, std::memory_order_release);
        impl_->networkVerified.store(false, std::memory_order_release);
        return false;
    } catch (...) {
        impl_->setError("Stockfish init failed with unknown exception");
        {
            std::lock_guard<std::mutex> slock(impl_->stopMtx);
            impl_->engine.reset();
        }
        impl_->initialized.store(false, std::memory_order_release);
        impl_->networkVerified.store(false, std::memory_order_release);
        return false;
    }
}

bool StockfishWrapper::isInitialized() const {
    return impl_ && impl_->initialized.load(std::memory_order_acquire) &&
           impl_->networkVerified.load(std::memory_order_acquire);
}

bool StockfishWrapper::hasValidNetwork() const {
    return impl_ && impl_->networkVerified.load(std::memory_order_acquire);
}

std::string StockfishWrapper::lastError() const {
    if (!impl_) return "Engine not allocated";
    std::lock_guard<std::mutex> lock(impl_->errMtx);
    return impl_->lastError;
}

void StockfishWrapper::Impl::applyConfigLocked(const EngineConfig& cfg) {
    if (!engine) return;

    int maxT    = std::clamp(maxSafeThreads, 1, 4);
    int maxH    = std::clamp(maxSafeHashMB, 4, 128);
    int threads = std::clamp(cfg.threads, 1, maxT);
    int hash    = std::clamp(cfg.hashMB, 4, maxH);
    int mpv     = std::clamp(cfg.multiPV, 1, 5);
    int elo     = std::clamp(cfg.elo, 1320, 3190);
    int skill   = std::clamp(cfg.skillLevel, 0, 20);
    int lim     = cfg.limitStrength ? 1 : 0;

    // Avoid reallocating Hash / restarting Threads unless the value actually changed
    if (appliedThreads != threads) {
        setOption("Threads", std::to_string(threads));
        appliedThreads = threads;
    }
    if (appliedHashMB != hash) {
        setOption("Hash", std::to_string(hash));
        appliedHashMB = hash;
    }
    if (appliedMultiPV != mpv) {
        setOption("MultiPV", std::to_string(mpv));
        appliedMultiPV = mpv;
    }
    if (appliedLimitStrength != lim) {
        setOption("UCI_LimitStrength", cfg.limitStrength ? "true" : "false");
        appliedLimitStrength = lim;
    }
    if (cfg.limitStrength) {
        if (appliedElo != elo) {
            setOption("UCI_Elo", std::to_string(elo));
            appliedElo = elo;
        }
    } else {
        if (appliedSkill != skill) {
            setOption("Skill Level", std::to_string(skill));
            appliedSkill = skill;
        }
    }
    lastCfg = cfg;
}

void StockfishWrapper::applyConfig(const EngineConfig& cfg) {
    std::lock_guard<std::mutex> lock(impl_->mtx);
    impl_->applyConfigLocked(cfg);
}

void StockfishWrapper::stop() {
    if (!impl_) return;
    impl_->stopRequested.store(true, std::memory_order_release);
    if (!impl_->searching.load(std::memory_order_acquire)) return;
    std::lock_guard<std::mutex> slock(impl_->stopMtx);
    if (impl_->engine && impl_->searching.load(std::memory_order_acquire)) {
        impl_->engine->stop();
    }
}

void StockfishWrapper::newGame() {
    if (!impl_) return;
    impl_->stopRequested.store(true, std::memory_order_release);
    std::lock_guard<std::mutex> lock(impl_->mtx);
    if (impl_->engine) {
        impl_->engine->stop();
        impl_->engine->wait_for_search_finished();
        impl_->engine->search_clear();
    }
}

AnalysisResult StockfishWrapper::analyzePosition(const std::string& fen,
                                                 const EngineConfig& cfg,
                                                 std::function<void(const AnalysisResult&)> onProgressiveUpdate) {
    AnalysisResult result;
    result.fen = fen;
    if (!isSafeEngineFEN(fen) || !isInitialized() || !hasValidNetwork()) return result;

    try {
        impl_->stopRequested.store(false, std::memory_order_release);
        auto t0 = std::chrono::steady_clock::now();

        // Hold mtx across the entire search so NO other operation (applyConfig, newGame,
        // candidate/threat/ponder) can ever touch Stockfish::Engine concurrently.
        // stop() uses stopMtx (atomic threads.stop) and lastError() uses errMtx, so neither blocks.
        std::lock_guard<std::mutex> lock(impl_->mtx);
        if (!impl_->engine || !impl_->networkVerified.load(std::memory_order_acquire)) return result;
        if (impl_->stopRequested.load(std::memory_order_acquire)) return result;

        Stockfish::Engine* enginePtr = impl_->engine.get();
        enginePtr->stop();
        enginePtr->wait_for_search_finished();

        impl_->applyConfigLocked(cfg);
        if (impl_->stopRequested.load(std::memory_order_acquire)) return result;

        std::mutex cbMtx;
        std::map<int, PVLine> pvMap;
        int maxDepthSeen = 0;
        const int targetMultiPV = std::clamp(cfg.multiPV, 1, 5);
        auto lastEmitTime = std::chrono::steady_clock::time_point::min();
        int lastEmitDepth = 0;
        std::string lastEmitMove;
        Stockfish::Search::LimitsType limits;
        limits.startTime = Stockfish::now();
        if (cfg.maxDepth > 0) limits.depth = cfg.maxDepth;
        if (cfg.moveTimeMs > 0) limits.movetime = cfg.moveTimeMs;
        if (limits.depth == 0 && limits.movetime == 0) limits.movetime = 1000;

        auto sortLines = [](std::vector<PVLine>& lines) {
            std::stable_sort(lines.begin(), lines.end(), [](const PVLine& a, const PVLine& b) {
                return a.normalizedCp() > b.normalizedCp();
            });
            for (size_t i = 0; i < lines.size(); ++i) lines[i].multipv = static_cast<int>(i + 1);
        };

        struct SearchGuard {
            Impl* impl;
            bool armed = false;
            ~SearchGuard() {
                if (!armed || !impl) return;
                impl->searching.store(false, std::memory_order_release);
                if (impl->engine) {
                    impl->engine->stop();
                    impl->engine->wait_for_search_finished();
                    impl->engine->set_on_update_full([](const auto&) {});
                    impl->engine->set_on_bestmove([](std::string_view, std::string_view) {});
                }
            }
        } guard{impl_.get(), false};

        auto err = enginePtr->set_position(fen, {});
        if (err.has_value()) return result;

        guard.armed = true;
        enginePtr->set_on_update_full([&](const Stockfish::Engine::InfoFull& info) {
            try {
                if (impl_->stopRequested.load(std::memory_order_acquire)) return;
                PVLine line;
                line.multipv = static_cast<int>(info.multiPV);
                line.depth   = info.depth;
                parseFormattedScore(Stockfish::UCIEngine::format_score(info.score), line);

                std::istringstream pvs(std::string(info.pv));
                std::string mv;
                while (pvs >> mv) line.uciMoves.push_back(mv);

                AnalysisResult snap;
                bool shouldEmit = false;
                {
                    std::lock_guard<std::mutex> lk(cbMtx);
                    pvMap[line.multipv] = line;
                    if (info.depth > maxDepthSeen) maxDepthSeen = info.depth;

                    // Paint the best move on the first ply, then replace it when the move changes.
                    if (onProgressiveUpdate && info.depth >= 1 && !pvMap.empty() && pvMap.count(1)) {
                        auto now = std::chrono::steady_clock::now();
                        bool fullBatch = ((int)pvMap.size() >= targetMultiPV && line.multipv == targetMultiPV);
                        std::string nowMove = pvMap[1].bestMove();
                        bool moveChanged = !lastEmitMove.empty() && nowMove != lastEmitMove;
                        bool firstReady = (lastEmitDepth == 0);
                        auto msSinceLast = (lastEmitTime == std::chrono::steady_clock::time_point::min())
                            ? 1000LL
                            : std::chrono::duration_cast<std::chrono::milliseconds>(now - lastEmitTime).count();
                        if (firstReady || moveChanged || (fullBatch && info.depth > lastEmitDepth && msSinceLast >= 90)) {
                            snap.fen = fen;
                            snap.depth = maxDepthSeen;
                            for (const auto& [k, v] : pvMap) snap.lines.push_back(v);
                            sortLines(snap.lines);
                            if (!snap.lines.empty()) snap.bestMoveUCI = snap.lines[0].bestMove();
                            lastEmitTime = now;
                            lastEmitDepth = info.depth;
                            lastEmitMove = snap.bestMoveUCI;
                            shouldEmit = true;
                        }
                    }
                }
                if (shouldEmit && !impl_->stopRequested.load(std::memory_order_acquire)) {
                    onProgressiveUpdate(snap);
                }
            } catch (...) {
                // Never allow an exception to escape into Stockfish's thread (calls std::terminate -> SIGABRT).
            }
        });

        enginePtr->set_on_bestmove([&](std::string_view bm, std::string_view ponder) {
            try {
                std::lock_guard<std::mutex> lk(cbMtx);
                result.bestMoveUCI = std::string(bm);
                if (ponder != "(none)") result.ponderUCI = std::string(ponder);
            } catch (...) {
            }
        });
        if (impl_->stopRequested.load(std::memory_order_acquire)) {
            enginePtr->set_on_update_full([](const auto&) {});
            enginePtr->set_on_bestmove([](std::string_view, std::string_view) {});
            guard.armed = false;
            return result;
        }
        impl_->searching.store(true, std::memory_order_release);
        enginePtr->go(limits);
        // Re-check stopRequested after start_thinking() resets threads.stop = false
        if (impl_->stopRequested.load(std::memory_order_acquire)) {
            enginePtr->stop();
        }
        enginePtr->wait_for_search_finished();
        impl_->searching.store(false, std::memory_order_release);
        enginePtr->set_on_update_full([](const auto&) {});
        enginePtr->set_on_bestmove([](std::string_view, std::string_view) {});
        guard.armed = false;

        auto t1 = std::chrono::steady_clock::now();
        result.elapsedMs = std::chrono::duration_cast<std::chrono::milliseconds>(t1 - t0).count();
        {
            std::lock_guard<std::mutex> lk(cbMtx);
            result.depth = maxDepthSeen;
            for (const auto& [k, v] : pvMap) result.lines.push_back(v);
            sortLines(result.lines);
            if (!result.lines.empty()) {
                result.bestMoveUCI = result.lines[0].bestMove();
            }
        }
    } catch (const std::exception& e) {
        if (impl_) {
            impl_->searching.store(false, std::memory_order_release);
            impl_->setError(std::string("analyzePosition exception: ") + e.what());
        }
    } catch (...) {
        if (impl_) {
            impl_->searching.store(false, std::memory_order_release);
            impl_->setError("analyzePosition unknown exception");
        }
    }
    return result;
}

std::optional<PVLine> StockfishWrapper::evaluateCandidateMove(const std::string& fen,
                                                              const std::string& candidateUCI,
                                                              int moveTimeMs) {
    if (!isSafeEngineFEN(fen) || !isInitialized() || !hasValidNetwork() || candidateUCI.size() < 4 || candidateUCI.size() > 5) return std::nullopt;
    auto isFile = [](char c) { return c >= 'a' && c <= 'h'; };
    auto isRank = [](char c) { return c >= '1' && c <= '8'; };
    if (!isFile(candidateUCI[0]) || !isRank(candidateUCI[1]) || !isFile(candidateUCI[2]) || !isRank(candidateUCI[3])) {
        return std::nullopt;
    }

    try {
        impl_->stopRequested.store(false, std::memory_order_release);
        std::lock_guard<std::mutex> lock(impl_->mtx);
        if (!impl_->engine || !impl_->networkVerified.load(std::memory_order_acquire)) return std::nullopt;
        if (impl_->stopRequested.load(std::memory_order_acquire)) return std::nullopt;

        impl_->engine->stop();
        impl_->engine->wait_for_search_finished();

        // Temporarily force MultiPV 1 + full strength so candidate eval is objective
        if (impl_->appliedMultiPV != 1) { impl_->setOption("MultiPV", "1"); impl_->appliedMultiPV = 1; }
        if (impl_->appliedLimitStrength != 0) { impl_->setOption("UCI_LimitStrength", "false"); impl_->appliedLimitStrength = 0; }
        if (impl_->appliedSkill != 20) { impl_->setOption("Skill Level", "20"); impl_->appliedSkill = 20; }

        auto err = impl_->engine->set_position(fen, {});
        if (err.has_value()) return std::nullopt;

        std::optional<PVLine> out;
        std::mutex cbMtx;
        struct CandGuard {
            Impl* impl;
            ~CandGuard() {
                if (!impl) return;
                impl->searching.store(false, std::memory_order_release);
                if (impl->engine) {
                    impl->engine->stop();
                    impl->engine->wait_for_search_finished();
                    impl->engine->set_on_update_full([](const auto&) {});
                    impl->engine->set_on_bestmove([](std::string_view, std::string_view) {});
                }
            }
        } guard{impl_.get()};

        impl_->engine->set_on_update_full([&](const Stockfish::Engine::InfoFull& info) {
            try {
                PVLine line;
                line.multipv = 1;
                line.depth   = info.depth;
                parseFormattedScore(Stockfish::UCIEngine::format_score(info.score), line);
                std::istringstream pvs(std::string(info.pv));
                std::string mv;
                while (pvs >> mv) line.uciMoves.push_back(mv);
                std::lock_guard<std::mutex> lk(cbMtx);
                out = line;
            } catch (...) {
            }
        });
        impl_->engine->set_on_bestmove([](std::string_view, std::string_view) {});

        Stockfish::Search::LimitsType limits;
        limits.startTime = Stockfish::now();
        limits.movetime  = std::clamp(moveTimeMs, 50, 1500);
        limits.searchmoves.push_back(candidateUCI);

        if (impl_->stopRequested.load(std::memory_order_acquire)) return std::nullopt;
        impl_->searching.store(true, std::memory_order_release);
        impl_->engine->go(limits);
        if (impl_->stopRequested.load(std::memory_order_acquire)) impl_->engine->stop();
        impl_->engine->wait_for_search_finished();
        impl_->searching.store(false, std::memory_order_release);

        return out;
    } catch (...) {
        if (impl_) impl_->searching.store(false, std::memory_order_release);
        return std::nullopt;
    }
}

std::optional<PVLine> StockfishWrapper::findBestThreatMove(const std::string& nullMoveFen, int moveTimeMs) {
    if (!isSafeEngineFEN(nullMoveFen) || !isInitialized() || !hasValidNetwork()) return std::nullopt;
    try {
        impl_->stopRequested.store(false, std::memory_order_release);
        std::lock_guard<std::mutex> lock(impl_->mtx);
        if (!impl_->engine || !impl_->networkVerified.load(std::memory_order_acquire)) return std::nullopt;
        if (impl_->stopRequested.load(std::memory_order_acquire)) return std::nullopt;

        impl_->engine->stop();
        impl_->engine->wait_for_search_finished();

        if (impl_->appliedMultiPV != 1) { impl_->setOption("MultiPV", "1"); impl_->appliedMultiPV = 1; }
        if (impl_->appliedLimitStrength != 0) { impl_->setOption("UCI_LimitStrength", "false"); impl_->appliedLimitStrength = 0; }
        if (impl_->appliedSkill != 20) { impl_->setOption("Skill Level", "20"); impl_->appliedSkill = 20; }

        auto err = impl_->engine->set_position(nullMoveFen, {});
        if (err.has_value()) return std::nullopt;

        std::optional<PVLine> out;
        std::mutex cbMtx;
        struct ThreatGuard {
            Impl* impl;
            ~ThreatGuard() {
                if (!impl) return;
                impl->searching.store(false, std::memory_order_release);
                if (impl->engine) {
                    impl->engine->stop();
                    impl->engine->wait_for_search_finished();
                    impl->engine->set_on_update_full([](const auto&) {});
                    impl->engine->set_on_bestmove([](std::string_view, std::string_view) {});
                }
            }
        } guard{impl_.get()};

        impl_->engine->set_on_update_full([&](const Stockfish::Engine::InfoFull& info) {
            try {
                PVLine line;
                line.multipv = 1;
                line.depth   = info.depth;
                parseFormattedScore(Stockfish::UCIEngine::format_score(info.score), line);
                std::istringstream pvs(std::string(info.pv));
                std::string mv;
                while (pvs >> mv) line.uciMoves.push_back(mv);
                std::lock_guard<std::mutex> lk(cbMtx);
                out = line;
            } catch (...) {}
        });
        impl_->engine->set_on_bestmove([](std::string_view, std::string_view) {});

        Stockfish::Search::LimitsType limits;
        limits.startTime = Stockfish::now();
        limits.movetime  = std::clamp(moveTimeMs, 60, 400);

        if (impl_->stopRequested.load(std::memory_order_acquire)) return std::nullopt;
        impl_->searching.store(true, std::memory_order_release);
        impl_->engine->go(limits);
        if (impl_->stopRequested.load(std::memory_order_acquire)) impl_->engine->stop();
        impl_->engine->wait_for_search_finished();
        impl_->searching.store(false, std::memory_order_release);

        return out;
    } catch (...) {
        if (impl_) impl_->searching.store(false, std::memory_order_release);
        return std::nullopt;
    }
}

void StockfishWrapper::ponderWarmup(const std::string& fen, int moveTimeMs) {
    if (!isSafeEngineFEN(fen) || !isInitialized() || !hasValidNetwork()) return;
    try {
        impl_->stopRequested.store(false, std::memory_order_release);
        std::lock_guard<std::mutex> lock(impl_->mtx);
        if (!impl_->engine || !impl_->networkVerified.load(std::memory_order_acquire)) return;
        if (impl_->stopRequested.load(std::memory_order_acquire)) return;

        impl_->engine->stop();
        impl_->engine->wait_for_search_finished();

        if (impl_->appliedMultiPV != 1) { impl_->setOption("MultiPV", "1"); impl_->appliedMultiPV = 1; }

        auto err = impl_->engine->set_position(fen, {});
        if (err.has_value()) return;

        struct PonderGuard {
            Impl* impl;
            ~PonderGuard() {
                if (!impl) return;
                impl->searching.store(false, std::memory_order_release);
                if (impl->engine) {
                    impl->engine->stop();
                    impl->engine->wait_for_search_finished();
                    impl->engine->set_on_update_full([](const auto&) {});
                    impl->engine->set_on_bestmove([](std::string_view, std::string_view) {});
                }
            }
        } guard{impl_.get()};

        impl_->engine->set_on_update_full([](const auto&) {});
        impl_->engine->set_on_bestmove([](std::string_view, std::string_view) {});

        Stockfish::Search::LimitsType limits;
        limits.startTime = Stockfish::now();
        limits.movetime  = std::clamp(moveTimeMs, 100, 900);

        if (impl_->stopRequested.load(std::memory_order_acquire)) return;
        impl_->searching.store(true, std::memory_order_release);
        impl_->engine->go(limits);
        if (impl_->stopRequested.load(std::memory_order_acquire)) impl_->engine->stop();
        impl_->engine->wait_for_search_finished();
        impl_->searching.store(false, std::memory_order_release);
    } catch (...) {
        if (impl_) impl_->searching.store(false, std::memory_order_release);
    }
}

std::optional<PVLine> StockfishWrapper::parseUCIInfoLine(const std::string& line) {
    std::istringstream iss(line);
    std::string tok;
    if (!(iss >> tok) || tok != "info") return std::nullopt;

    PVLine pv;
    bool hasScore = false, hasPV = false;
    while (iss >> tok) {
        if (tok == "depth") {
            iss >> pv.depth;
        } else if (tok == "multipv") {
            iss >> pv.multipv;
        } else if (tok == "score") {
            std::string kind;
            int val = 0;
            if (iss >> kind >> val) {
                hasScore = true;
                if (kind == "mate") {
                    pv.isMate = true;
                    pv.mateIn = val;
                    pv.scoreCp = (val > 0) ? (30000 - val * 100) : (-30000 - val * 100);
                } else {
                    pv.isMate = false;
                    pv.scoreCp = val;
                }
            }
        } else if (tok == "pv") {
            hasPV = true;
            std::string mv;
            while (iss >> mv) pv.uciMoves.push_back(mv);
            break;
        }
    }
    if (!hasScore || !hasPV || pv.uciMoves.empty()) return std::nullopt;
    return pv;
}

EngineConfig StockfishWrapper::presetFast() {
    EngineConfig c;
    c.threads       = 2;
    c.hashMB        = 32;
    c.multiPV       = 3;
    c.moveTimeMs    = 400;
    c.maxDepth      = 0;
    c.limitStrength = false;
    c.skillLevel    = 20;
    return c;
}

EngineConfig StockfishWrapper::presetBalanced() {
    EngineConfig c;
    c.threads       = 2;
    c.hashMB        = 64;
    c.multiPV       = 3;
    c.moveTimeMs    = 1000;
    c.maxDepth      = 0;
    c.limitStrength = false;
    c.skillLevel    = 20;
    return c;
}

EngineConfig StockfishWrapper::presetMaxAccuracy() {
    EngineConfig c;
    c.threads       = 2;
    c.hashMB        = 64;
    c.multiPV       = 3;
    c.moveTimeMs    = 2500;
    c.maxDepth      = 22;
    c.limitStrength = false;
    c.skillLevel    = 20;
    return c;
}

EngineConfig StockfishWrapper::presetTrainingElo(int elo) {
    EngineConfig c;
    c.threads       = 2;
    c.hashMB        = 64;
    c.multiPV       = 3;
    c.moveTimeMs    = 650;
    c.maxDepth      = 0;
    c.limitStrength = true;
    c.elo           = std::clamp(elo, 1320, 3190);
    c.skillLevel    = 20;
    return c;
}

} // namespace chessdad

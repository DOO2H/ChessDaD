#include <memory>
#include "CDPositionTracker.hpp"
#include <algorithm>
#include <cmath>

namespace chessdad {
namespace {
bool sameRect(const BoardRect& a,const BoardRect& b) {
    if (!a.valid() && !b.valid()) return true;
    if (!a.valid() || !b.valid()) return false;
    return std::abs(a.x - b.x) <= 4 && std::abs(a.y - b.y) <= 4 && std::abs(a.size - b.size) <= 4;
}
uint8_t possibleCastling(const std::array<Piece,64>& s) {
    uint8_t c=CR_None;
    if(s[4]==Piece::WK) {
        if(s[7]==Piece::WR)c|=CR_WK;
        if(s[0]==Piece::WR)c|=CR_WQ;
    }
    if(s[60]==Piece::BK) {
        if(s[63]==Piece::BR)c|=CR_BK;
        if(s[56]==Piece::BR)c|=CR_BQ;
    }
    return c;
}
using Col=std::array<float,3>;
float distance(const Col& a,const Col& b) {
    return (std::fabs(a[0]-b[0])+std::fabs(a[1]-b[1])+std::fabs(a[2]-b[2]))/3.f;
}

// Last-move highlights: two squares differ from the learned background,
// one empty (origin) and one occupied by the piece that just moved.
Color turnFromVisualEvidence(const RGBImage& im,const BoardRect& rect,
                             const CalibrationData& cal,const std::array<Piece,64>& s) {
    ChessBoard b; b.squares=s;
    bool wc=b.findKing(Color::White)>=0&&b.inCheck(Color::White);
    bool bc=b.findKing(Color::Black)>=0&&b.inCheck(Color::Black);
    if(wc!=bc)return wc?Color::White:Color::Black;
    if(!cal.calibrated||!rect.valid())return Color::None;

    std::vector<int> highlighted;
    for(int sq=0;sq<64;++sq) {
        int f=squareFile(sq),r=squareRank(sq);
        int sc=(f+r)&1;
        auto p=BoardRecognizer::extractSquarePatch(im,rect,f,r,cal.whiteAtBottom);
        const auto& bg=cal.templates[0][sc];
        const auto& piece=cal.templates[(int)s[sq]][sc];
        auto get=[](const SquarePatch& q,int i)->Col{return {q.rgb[i*3],q.rgb[i*3+1],q.rgb[i*3+2]};};
        Col expected{};
        for(int c=0;c<3;++c) {
            std::array<float,SquarePatch::kPixels> vals{};
            for(int i=0;i<SquarePatch::kPixels;++i)vals[i]=bg.rgb[i*3+c];
            std::nth_element(vals.begin(),vals.begin()+vals.size()/2,vals.end());
            expected[c]=vals[vals.size()/2];
        }
        std::array<std::vector<float>,3> observed;
        for(int i=0;i<SquarePatch::kPixels;++i) {
            if(distance(get(piece,i),expected)>.045f)continue;
            for(int c=0;c<3;++c)observed[c].push_back(p.rgb[i*3+c]);
        }
        if(observed[0].size()<20)continue;
        Col actual{};
        for(int c=0;c<3;++c) {
            auto& v=observed[c];
            std::nth_element(v.begin(),v.begin()+v.size()/2,v.end());
            actual[c]=v[v.size()/2];
        }
        if(distance(actual,expected)>.065f)highlighted.push_back(sq);
    }
    if(highlighted.size()!=2)return Color::None;
    Piece a=s[highlighted[0]],c=s[highlighted[1]];
    if((a==Piece::Empty)==(c==Piece::Empty))return Color::None;
    return opposite(pieceColor(a==Piece::Empty?c:a));
}
}

std::optional<ChessBoard> PositionTracker::resolve(const RGBImage& im,const std::array<Piece,64>& squares,
                                                   const TrackerInput& in,TrackerResult& out) {
    if(squares==ChessBoard::startPosition().squares)return ChessBoard::startPosition();

    if(tracked_) {
        if(board.squares==squares)return board;
        auto d=board.inferMovesFromObservedGrid(squares,64);
        if(!d.moves.empty()&&d.matchedSquares==64&&!d.ambiguous) {
            ChessBoard next=board;
            for(const auto& m:d.moves)next=next.applyMove(m);
            if(next.squares==squares) {
                out.moves=d.moves;
                return next;
            }
        }
        for(auto it=history_.rbegin();it!=history_.rend();++it)
            if(it->squares==squares)return *it;

        for(const auto& ml:in.moves) {
            auto a=ChessMoveList::advance(ml,board,squares);
            if(a.found)return a.board;
        }
    }
    for(const auto& ml:in.moves) {
        auto m=ChessMoveList::match(ml,squares,tracked_?&board:nullptr);
        if(m.found)return m.board;
    }
    Color turn=turnFromVisualEvidence(im,out.rect,calibration,squares);
    if(turn!=Color::None) {
        ChessBoard b;
        b.squares=squares;b.sideToMove=turn;b.castling=possibleCastling(squares);
        b.fullmove=1;
        for(const auto& ml:in.moves) {
            if(!ml.entries.empty()) {
                const auto& e=ml.entries.back();
                Color next=e.black?Color::White:Color::Black;
                if(next==turn)b.fullmove=e.number+(e.black?1:0);
            }
        }
        if(ChessMoveList::validPosition(b))return b;
    }
    return std::nullopt;
}

TrackerResult PositionTracker::process(const RGBImage& im,BoardRect hint,const TrackerInput& in,bool force) {
    TrackerResult out;
    out.previous=board;
    auto refuse=[&](const char* why) {
        displayed_=false;
        out.accepted=false;
        out.reason=why;
        out.whiteAtBottom=calibration.whiteAtBottom;
        return out;
    };
    if(!im.valid())return refuse("no capture");
    BoardRect searchHint=hint.valid()?hint:lastRect;
    BoardRect rect=AdaptiveVision::detect(im,searchHint);
    out.rect=rect;
    if(!rect.valid()) {
        // Do not keep stale arrows over menus or a fully covered board.
        atStart_=false;
        return refuse("board not detected");
    }
    bool geometryChanged=!sameRect(rect,lastRect);
    if (!geometryChanged && lastRect.valid()) {
        // Lock to stable rect to prevent 1-4px detection jitter from flickering arrows/overlay
        rect = lastRect;
        out.rect = lastRect;
    } else {
        lastRect = rect;
    }

    bool oldOrientation=calibration.whiteAtBottom;
    RecognitionOutput rec;
    if(calibration.calibrated) {
        rec=BoardRecognizer::recognizeBoard(im,rect,calibration);
        if(!AdaptiveVision::reliable(rec)) {
            auto flippedBuf=std::make_unique<CalibrationData>(calibration);
            CalibrationData& flipped=*flippedBuf;
            flipped.whiteAtBottom=!flipped.whiteAtBottom;
            auto alt=BoardRecognizer::recognizeBoard(im,rect,flipped);
            if(AdaptiveVision::reliable(alt)) {
                calibration.whiteAtBottom=flipped.whiteAtBottom;
                rec=alt;
            }
        }
    }

    bool visual=AdaptiveVision::reliable(rec);
    bool start=false,white=calibration.whiteAtBottom;
    const auto initial=ChessBoard::startPosition().squares;
    if(visual) {
        start=rec.squares==initial;
        white=calibration.whiteAtBottom;
    } else {
        start=AdaptiveVision::looksLikeStart(im,rect,&white,nullptr,
                                             calibration.calibrated?&calibration:nullptr);
    }
    // If the theme changed, the old templates can still occasionally match poorly.
    // Check the starting layout on the first frame after geometry changes as well.
    if(!start&&geometryChanged&&!visual)
        start=AdaptiveVision::looksLikeStart(im,rect,&white);

    if(start&&(!atStart_||force||!calibration.calibrated)) {
        auto freshBuf=std::make_unique<CalibrationData>();
        BoardRecognizer::calibrateFromStartPositionInto(*freshBuf,im,rect,white);
        CalibrationData& fresh=*freshBuf;
        auto check=BoardRecognizer::recognizeBoard(im,rect,fresh);
        if(AdaptiveVision::reliable(check)&&check.squares==initial) {
            calibration=std::move(fresh);
            rec=check;visual=true;
            out.recalibrated=true;
            out.newGame=true;
        } else {
            start=false;
            visual=false;
        }
    } else if(force&&!start) {
        return refuse("calibration requires the starting position");
    }
    atStart_=start;

    std::optional<ChessBoard> selected;
    std::optional<std::array<Piece,64>> arraySquares;

    // Model data has priority. Reject stale data that contradicts a confident visual reading.
    for(const auto& item:in.items) {
        std::array<Piece,64> sq=item.board.squares;
        if(item.hasAlternate) {
            if(visual&&item.alternate==rec.squares)sq=item.alternate;
            else if(!visual&&tracked_&&item.alternate==board.squares)sq=item.alternate;
        }
        if(visual&&sq!=rec.squares)continue;
        if(item.fullFEN) {
            if(!ChessMoveList::validPosition(item.board))continue;
            if(out.newGame&&item.board.squares!=initial)continue;
            bool conflict=false;
            if(!visual) {
                for(const auto& other:in.items) {
                    if(other.priority<item.priority)break;
                    if(other.fullFEN&&other.priority==item.priority&&
                       (other.board.squares!=item.board.squares||other.board.sideToMove!=item.board.sideToMove))
                        conflict=true;
                }
            }
            if(conflict)return refuse("conflicting application models");
            selected=item.board;
            out.source="application model";
            break;
        }
        if(!arraySquares)arraySquares=sq;
    }

    // If the user navigates back through the game, a complete history can identify the displayed prefix.
    if(!selected&&visual) {
        for(const auto& ml:in.moves) {
            auto m=ChessMoveList::match(ml,rec.squares,tracked_?&board:nullptr);
            if(m.found) {
                selected=m.board;
                out.source="SAN move list";
                break;
            }
        }
    }

    if(!selected) {
        if(in.items.size()&&visual) {
            // A complete FEN that disagrees with the screen is ambiguous (possibly animation or stale state).
            bool fullConflict=false;
            for(const auto& item:in.items)
                if(item.fullFEN&&item.priority>=100&&item.board.squares!=rec.squares)fullConflict=true;
            if(fullConflict)return refuse("application model differs from visible board");
        }
        if(visual) {
            if(out.newGame)selected=ChessBoard::startPosition();
            else selected=resolve(im,rec.squares,in,out);
            out.source="vision";
        } else if(arraySquares) {
            selected=resolve(im,*arraySquares,in,out);
            out.source="application board array";
        } else if(tracked_ && lastRect.valid() && rect.valid() &&
                  std::abs(rect.x - lastRect.x) <= std::max(12, lastRect.size / 10) &&
                  std::abs(rect.y - lastRect.y) <= std::max(12, lastRect.size / 10) &&
                  std::abs(rect.size - lastRect.size) <= std::max(12, lastRect.size / 10)) {
            // Piece templates miss during drags, highlights, and theme shifts. Keep the
            // locked position and its arrows instead of reporting "no board".
            out.rect = lastRect;
            out.accepted = true;
            out.changed = false;
            out.whiteAtBottom = calibration.whiteAtBottom;
            out.source = "held";
            displayed_ = true;
            return out;
        } else {
            return refuse("low-confidence board reading");
        }
    }

    if(!selected||!ChessMoveList::validPosition(*selected))return refuse("position or side to move unknown");

    if(!visual&&in.hasOrientation)calibration.whiteAtBottom=in.whiteAtBottom;
    bool changed= !displayed_ || board.toFEN()!=selected->toFEN() ||
                  out.recalibrated || oldOrientation!=calibration.whiteAtBottom || geometryChanged;

    if(out.newGame) {
        history_.clear();
    } else if(tracked_&&board.squares!=selected->squares) {
        history_.push_back(board);
        if(history_.size()>256)history_.erase(history_.begin());
        if(out.moves.empty()&&selected->squares!=out.previous.squares) {
            auto d=out.previous.inferMovesFromObservedGrid(selected->squares,64);
            if(d.matchedSquares==64&&!d.ambiguous)out.moves=d.moves;
        }
    }
    board=*selected;
    tracked_=true;
    displayed_=true;
    out.accepted=true;
    out.changed=changed;
    out.orientationChanged=oldOrientation!=calibration.whiteAtBottom;
    out.whiteAtBottom=calibration.whiteAtBottom;
    return out;
}
}

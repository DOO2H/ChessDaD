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
// Weber contrast: how far the piece interior is from the square's own corners.
// A highlight shifts both by about the same amount, so the ratio barely moves.
// A piece arriving or leaving changes it a lot, on a light or a dark theme.
void squareSignature(const RGBImage& im,const BoardRect& r,
                     std::array<uint8_t,64>& mean,std::array<uint8_t,64>& contrast) {
    if(!im.valid() || im.channels < 3 || !r.valid()) {
        mean.fill(0); contrast.fill(0); return;
    }
    float sq=r.size/8.f;
    static constexpr float kIn[4][2]={{0.42f,0.42f},{0.58f,0.42f},{0.42f,0.58f},{0.58f,0.58f}};
    static constexpr float kBg[4][2]={{0.22f,0.22f},{0.78f,0.22f},{0.22f,0.78f},{0.78f,0.78f}};
    auto lumaAt=[&](int col,int row,float fx,float fy)->int {
        int ix=std::clamp((int)(r.x+(col+fx)*sq),0,im.width-1);
        int iy=std::clamp((int)(r.y+(row+fy)*sq),0,im.height-1);
        size_t i=((size_t)iy*im.width+ix)*im.channels;
        if(i+2>=im.data.size()) return 0;
        return (im.data[i]+im.data[i+1]+im.data[i+2])/3;
    };
    for(int row=0;row<8;++row) for(int col=0;col<8;++col) {
        int bg=0;
        for(auto& p:kBg) bg+=lumaAt(col,row,p[0],p[1]);
        bg/=4;
        int inn[4];
        for(int k=0;k<4;++k) inn[k]=lumaAt(col,row,kIn[k][0],kIn[k][1]);
        int interior=(inn[0]+inn[1]+inn[2]+inn[3])/4;
        int weber=std::abs(interior-bg)*64/(bg+12);
        int o=row*8+col;
        mean[o]=(uint8_t)interior;
        contrast[o]=(uint8_t)std::min(weber,255);
    }
}
int changedSquares(const std::array<uint8_t,64>& meanA,const std::array<uint8_t,64>& conA,
                   const std::array<uint8_t,64>& meanB,const std::array<uint8_t,64>& conB) {
    int n=0;
    for(int i=0;i<64;++i) {
        int dMean=std::abs((int)meanA[i]-(int)meanB[i]);
        int dContrast=std::abs((int)conA[i]-(int)conB[i]);
        if(dContrast>=18 || (dContrast>=10 && dMean>=22) || dMean>=34) ++n;
    }
    return n;
}
int samePieces(const std::array<Piece,64>& a,const std::array<Piece,64>& b) {
    int n=0;
    for(int i=0;i<64;++i) if(a[i]==b[i]) ++n;
    return n;
}
std::array<Piece,64> rotated180(const std::array<Piece,64>& s) {
    std::array<Piece,64> out{};
    for(int i=0;i<64;++i) out[63-i]=s[i];
    return out;
}
// True when pieces sit overwhelmingly on the opposite side's home ranks
// (e.g., Game 2 switched White <-> Black at bottom, or midgame joined upside-down).
bool orientationLooksInverted(const std::array<Piece,64>& s) {
    int wrong=0, right=0;
    for(int sq=0;sq<64;++sq) {
        int r=squareRank(sq);
        Piece p=s[sq];
        if(p==Piece::BP&&(r==1||r==2)) wrong+=(r==1?2:1);
        else if(p==Piece::WP&&(r==5||r==6)) wrong+=(r==6?2:1);
        else if(p==Piece::WP&&(r==1||r==2)) right+=(r==1?2:1);
        else if(p==Piece::BP&&(r==5||r==6)) right+=(r==6?2:1);
        else if(p==Piece::BK&&r==0) wrong+=3;
        else if(p==Piece::WK&&r==7) wrong+=3;
        else if(p==Piece::WK&&r==0) right+=3;
        else if(p==Piece::BK&&r==7) right+=3;
    }
    return wrong>=8 && right<=2;
}
// A highlight flips one or two labels. If no square is occluded and the confident squares
// still match the previous position or one unambiguous legal move, repair the highlighted labels.
// Returns true if an unambiguous legal move was locked.
bool repairReading(const ChessBoard& prev, RecognitionOutput& rec) {
    if(!rec.ok || rec.avgConfidence<0.55f) return false;
    for(int i=0;i<64;++i) {
        if(rec.squareScores[i]<=0.42f) return false; // Severely occluded square (dialog/cover) — never mask it
    }
    int same=samePieces(prev.squares, rec.squares);
    if(same==64 || same<56) return false;
    auto d=prev.inferMovesFromObservedGrid(rec.squares, 60);
    if(!d.moves.empty() && !d.ambiguous && d.matchedSquares>=61) {
        ChessBoard b=prev;
        for(const auto& m:d.moves) b=b.applyMove(m);
        if(AdaptiveVision::plausible(b.squares)) {
            rec.squares=b.squares;
            return true;
        }
        return false;
    }
    bool confidentDiff=false;
    int conf=0;
    for(int i=0;i<64;++i) {
        bool low=rec.squareScores[i]<0.58f || rec.squareMargins[i]<0.02f;
        if(low) continue;
        ++conf;
        if(rec.squares[i]!=prev.squares[i]) confidentDiff=true;
    }
    if(!confidentDiff && conf>=48) rec.squares=prev.squares;
    return false;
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

    Col expectedBg[2]{};
    std::array<float,SquarePatch::kPixels> vals{};
    for(int sc=0;sc<2;++sc) {
        const auto& bg=cal.templates[0][sc];
        for(int c=0;c<3;++c) {
            for(int i=0;i<SquarePatch::kPixels;++i)vals[i]=bg.rgb[i*3+c];
            std::nth_element(vals.begin(),vals.begin()+vals.size()/2,vals.end());
            expectedBg[sc][c]=vals[vals.size()/2];
        }
    }

    int highlighted[4]{};
    int hlCount=0;
    auto get=[](const SquarePatch& q,int i)->Col{return {q.rgb[i*3],q.rgb[i*3+1],q.rgb[i*3+2]};};
    std::array<float,SquarePatch::kPixels> obs0{}, obs1{}, obs2{};
    for(int sq=0;sq<64;++sq) {
        int pi=(int)s[sq];
        if(pi<0||pi>=13)continue;
        int f=squareFile(sq),r=squareRank(sq);
        int sc=(f+r)&1;
        auto p=BoardRecognizer::extractSquarePatch(im,rect,f,r,cal.whiteAtBottom);
        const auto& piece=cal.templates[pi][sc];
        const Col& expected=expectedBg[sc];
        int n=0;
        for(int i=0;i<SquarePatch::kPixels;++i) {
            if(distance(get(piece,i),expected)>.045f)continue;
            obs0[n]=p.rgb[i*3];
            obs1[n]=p.rgb[i*3+1];
            obs2[n]=p.rgb[i*3+2];
            ++n;
        }
        if(n<20)continue;
        std::nth_element(obs0.begin(),obs0.begin()+n/2,obs0.begin()+n);
        std::nth_element(obs1.begin(),obs1.begin()+n/2,obs1.begin()+n);
        std::nth_element(obs2.begin(),obs2.begin()+n/2,obs2.begin()+n);
        Col actual{obs0[n/2], obs1[n/2], obs2[n/2]};
        if(distance(actual,expected)>.065f) {
            if(hlCount<4)highlighted[hlCount]=sq;
            ++hlCount;
            if(hlCount>2)return Color::None;
        }
    }
    if(hlCount!=2)return Color::None;
    Piece a=s[highlighted[0]],c=s[highlighted[1]];
    if((a==Piece::Empty)==(c==Piece::Empty))return Color::None;
    return opposite(pieceColor(a==Piece::Empty?c:a));
}

// Who is to move in a game that has already started. Input is the 64 squares
// only, never the rest of the screen. Labels come from positions the tracker
// has already proved (a played move, the start, or a last-move highlight).
struct ContinuationNet {
    float w1[28*12]{};
    float b1[12]{};
    float w2[12]{};
    float b2=0;
    int seen=0;
    bool inited=false;
    void init() {
        if(inited)return;
        inited=true;
        for(int i=0;i<28*12;++i)w1[i]=((i*17)%11-5)*0.02f;
        for(int j=0;j<12;++j)w2[j]=0.05f;
    }
    static void feat(const std::array<Piece,64>& s,float* f) {
        int c[13]={};
        for(int i=0;i<64;++i) {
            int p=(int)s[i];
            if(p>=0&&p<13)c[p]++;
        }
        int n=0;
        for(int p=1;p<=12;++p)f[n++]=c[p]/8.f;
        int wr[6]={},br[6]={};
        for(int i=0;i<64;++i) {
            int r=i>>3;
            if(s[i]==Piece::WP&&r>=1&&r<=6)wr[r-1]++;
            if(s[i]==Piece::BP&&r>=1&&r<=6)br[r-1]++;
        }
        for(int i=0;i<6;++i)f[n++]=wr[i]/8.f;
        for(int i=0;i<6;++i)f[n++]=br[i]/8.f;
        int wDev=0,bDev=0;
        for(int i=0;i<64;++i) {
            Piece p=s[i];
            if(p==Piece::Empty)continue;
            int r=i>>3;
            if(pieceColor(p)==Color::White&&pieceType(p)!=PieceType::Pawn&&pieceType(p)!=PieceType::King&&r>0)wDev++;
            if(pieceColor(p)==Color::Black&&pieceType(p)!=PieceType::Pawn&&pieceType(p)!=PieceType::King&&r<7)bDev++;
        }
        f[n++]=wDev/8.f;
        f[n++]=bDev/8.f;
        f[n++]=(possibleCastling(s)&(CR_WK|CR_WQ))?1.f:0.f;
        f[n++]=(possibleCastling(s)&(CR_BK|CR_BQ))?1.f:0.f;
    }
    float forward(const float* f) const {
        float h[12];
        for(int j=0;j<12;++j) {
            float sum=b1[j];
            for(int i=0;i<28;++i)sum+=w1[i*12+j]*f[i];
            h[j]=sum>0.f?sum:0.f;
        }
        float z=b2;
        for(int j=0;j<12;++j)z+=w2[j]*h[j];
        if(z>8.f)return 1.f;
        if(z<-8.f)return 0.f;
        return 1.f/(1.f+std::exp(-z));
    }
    void learn(const std::array<Piece,64>& sq,float target) {
        init();
        float f[28];
        feat(sq,f);
        float h[12];
        for(int j=0;j<12;++j) {
            float sum=b1[j];
            for(int i=0;i<28;++i)sum+=w1[i*12+j]*f[i];
            h[j]=sum>0.f?sum:0.f;
        }
        float z=b2;
        for(int j=0;j<12;++j)z+=w2[j]*h[j];
        float p=z>8.f?1.f:z<-8.f?0.f:1.f/(1.f+std::exp(-z));
        float g=2.f*(p-target)*p*(1.f-p);
        const float lr=0.05f;
        for(int j=0;j<12;++j)w2[j]=std::clamp(w2[j]-lr*g*h[j],-2.f,2.f);
        b2=std::clamp(b2-lr*g,-2.f,2.f);
        if((seen&3)==0) {
            for(int j=0;j<12;++j) if(h[j]>0.f) {
                float gj=g*w2[j];
                b1[j]=std::clamp(b1[j]-lr*gj,-2.f,2.f);
                for(int i=0;i<28;++i)w1[i*12+j]=std::clamp(w1[i*12+j]-lr*gj*f[i],-2.f,2.f);
            }
        }
        ++seen;
    }
    float score(const std::array<Piece,64>& sq) {
        init();
        float f[28];
        feat(sq,f);
        return forward(f);
    }
};
ContinuationNet gCont;

void learnTurn(const std::array<Piece,64>& sq,Color side) {
    if(side==Color::White)gCont.learn(sq,1.f);
    else if(side==Color::Black)gCont.learn(sq,0.f);
}
}

std::optional<ChessBoard> PositionTracker::resolve(const RGBImage& im,const std::array<Piece,64>& squares,
                                                   const TrackerInput& in,TrackerResult& out) {
    matchedHistory_=false;
    if(squares==ChessBoard::startPosition().squares) {
        learnTurn(squares, Color::White);
        return ChessBoard::startPosition();
    }

    if(tracked_) {
        if(board.squares==squares)return board;
        auto d=board.inferMovesFromObservedGrid(squares,64);
        if(!d.moves.empty()&&d.matchedSquares==64&&!d.ambiguous) {
            ChessBoard next=board;
            for(const auto& m:d.moves)next=next.applyMove(m);
            if(next.squares==squares) {
                out.moves=d.moves;
                learnTurn(squares, next.sideToMove);
                return next;
            }
        }
        for(auto it=history_.rbegin();it!=history_.rend();++it)
            if(it->squares==squares) {
                matchedHistory_=true;
                learnTurn(squares, it->sideToMove);
                return *it;
            }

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
    auto make=[&](Color side)->std::optional<ChessBoard> {
        if(side!=Color::White&&side!=Color::Black)return std::nullopt;
        ChessBoard b;
        b.squares=squares;b.sideToMove=side;b.castling=possibleCastling(squares);
        b.fullmove=1;
        for(const auto& ml:in.moves) {
            if(!ml.entries.empty()) {
                const auto& e=ml.entries.back();
                Color next=e.black?Color::White:Color::Black;
                if(next==side)b.fullmove=e.number+(e.black?1:0);
            }
        }
        if(!ChessMoveList::validPosition(b))return std::nullopt;
        return b;
    };
    if(turn!=Color::None) {
        if(auto b=make(turn)) {
            learnTurn(squares, turn);
            return b;
        }
    }
    // A game already in progress has no start position and often no highlight.
    // Accept it immediately so the engine can hint from the current position.
    auto white=make(Color::White);
    auto black=make(Color::Black);
    if(white&&!black)return white;
    if(black&&!white)return black;
    if(white&&black) {
        float p=gCont.score(squares);
        Color guess=calibration.whiteAtBottom?Color::White:Color::Black;
        if(gCont.seen>=8 && std::fabs(p-0.5f)>=0.12f)
            guess=p>=0.5f?Color::White:Color::Black;
        out.source="resumed game";
        return guess==Color::White?*white:*black;
    }
    return std::nullopt;
}

TrackerResult PositionTracker::process(const RGBImage& im,BoardRect hint,const TrackerInput& in,bool force) {
    TrackerResult out;
    out.previous=board;
    auto refuse=[&](const char* why) {
        displayed_=false;
        if (++badReads_ >= 4) {
            lastRect = BoardRect();
            haveSig_ = false;
            badReads_ = 0;
        }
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
    if(geometryChanged) haveSig_=false;

    std::array<uint8_t,64> nowMean{}, nowContrast{};
    squareSignature(im,rect,nowMean,nowContrast);
    if(!force && tracked_ && displayed_ && haveSig_ && !geometryChanged) {
        int moved=changedSquares(sigMean_,sigContrast_,nowMean,nowContrast);
        int sinceFrame=haveFrame_ ? changedSquares(frameMean_,frameContrast_,nowMean,nowContrast) : 0;
        frameMean_=nowMean;
        frameContrast_=nowContrast;
        haveFrame_=true;
        // A move + cleared previous highlight touches up to 4 squares (and castling touches 4 squares).
        // Only defer as animating when 5+ squares changed abruptly mid-frame (page transition / heavy drag).
        bool stable = moved==0;
        bool animating = moved>=5 && sinceFrame>4;
        if(animating) {
            // Not a settled position. Keep the arrows and keep polling quickly.
            out.accepted=false;
            out.changed=false;
            out.rect=rect;
            out.reason="piece moving";
            out.whiteAtBottom=calibration.whiteAtBottom;
            out.isReviewMode=reviewMode_||in.uiHintsReview;
            return out;
        }
        if(stable && in.items.empty()) {
            badReads_=0;
            out.accepted=true;
            out.changed=false;
            out.rect=rect;
            out.whiteAtBottom=calibration.whiteAtBottom;
            out.isReviewMode=reviewMode_||in.uiHintsReview;
            out.source="no piece motion";
            return out;
        }
    } else {
        frameMean_=nowMean;
        frameContrast_=nowContrast;
        haveFrame_=true;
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

    bool repairedLegalMove=false;
    if(tracked_ && rec.ok && rec.lowConfidenceCount<=5) {
        repairedLegalMove=repairReading(board, rec);
    }
    bool visual=AdaptiveVision::reliable(rec);
    if(!visual && tracked_ && rec.ok && rec.lowConfidenceCount<=5 && rec.avgConfidence>=0.58f &&
       AdaptiveVision::plausible(rec.squares)) {
        bool occluded=false;
        for(int i=0;i<64;++i) if(rec.squareScores[i]<=0.42f){occluded=true;break;}
        if(!occluded && (repairedLegalMove || samePieces(board.squares, rec.squares)>=62)) {
            visual=true;
        }
    }
    bool start=false, white=calibration.whiteAtBottom;
    bool flippedForStart=false;
    std::optional<ChessBoard> fastNewGameBoard;
    const auto startPos=ChessBoard::startPosition();
    const auto& initial=startPos.squares;
    if(visual) {
        if(rec.squares==initial) {
            start=true;
            white=calibration.whiteAtBottom;
        } else if(rotated180(rec.squares)==initial) {
            // Game 2 / rematch switched sides (White <-> Black at bottom) while existing templates still read all 32 pieces cleanly.
            calibration.whiteAtBottom=!calibration.whiteAtBottom;
            white=calibration.whiteAtBottom;
            start=true;
            flippedForStart=true;
        } else {
            // Check if a new game already has 1-2 moves played (possibly with flipped orientation)
            // or if a midgame was joined with inverted board orientation.
            bool likelyDifferentGame = !tracked_ || samePieces(board.squares, rec.squares) < 48;
            if(likelyDifferentGame) {
                auto rot=rotated180(rec.squares);
                auto dRot=startPos.inferMovesFromObservedGrid(rot, 64);
                auto dCur=startPos.inferMovesFromObservedGrid(rec.squares, 64);
                bool rotIsOpening = !dRot.moves.empty() && dRot.matchedSquares==64 && !dRot.ambiguous;
                bool curIsOpening = !dCur.moves.empty() && dCur.matchedSquares==64 && !dCur.ambiguous;
                if(rotIsOpening && !curIsOpening) {
                    auto flippedBuf=std::make_unique<CalibrationData>(calibration);
                    CalibrationData& flipped=*flippedBuf;
                    flipped.whiteAtBottom=!flipped.whiteAtBottom;
                    auto alt=BoardRecognizer::recognizeBoard(im,rect,flipped);
                    if(AdaptiveVision::reliable(alt)) {
                        calibration.whiteAtBottom=flipped.whiteAtBottom;
                        rec=alt;
                        white=calibration.whiteAtBottom;
                        ChessBoard nb=startPos;
                        for(const auto& m:dRot.moves) nb=nb.applyMove(m);
                        if(nb.squares==rec.squares) {
                            fastNewGameBoard=nb;
                            out.newGame=true;
                        }
                    }
                } else if(curIsOpening && tracked_ && samePieces(board.squares, rec.squares) < 48) {
                    ChessBoard nb=startPos;
                    for(const auto& m:dCur.moves) nb=nb.applyMove(m);
                    if(nb.squares==rec.squares) {
                        fastNewGameBoard=nb;
                        out.newGame=true;
                    }
                } else if(orientationLooksInverted(rec.squares) && !in.hasOrientation) {
                    auto flippedBuf=std::make_unique<CalibrationData>(calibration);
                    CalibrationData& flipped=*flippedBuf;
                    flipped.whiteAtBottom=!flipped.whiteAtBottom;
                    auto alt=BoardRecognizer::recognizeBoard(im,rect,flipped);
                    if(AdaptiveVision::reliable(alt) && !orientationLooksInverted(alt.squares)) {
                        calibration.whiteAtBottom=flipped.whiteAtBottom;
                        rec=alt;
                        white=calibration.whiteAtBottom;
                    }
                }
            }
        }
    } else {
        start=AdaptiveVision::looksLikeStart(im,rect,&white,nullptr,
                                             calibration.calibrated?&calibration:nullptr);
    }
    // If the theme changed, the old templates can still occasionally match poorly.
    // Check the starting layout on the first frame after geometry changes as well.
    if(!start&&geometryChanged&&!visual)
        start=AdaptiveVision::looksLikeStart(im,rect,&white);

    if(start&&(!atStart_||force||!calibration.calibrated||flippedForStart)) {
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
    matchedHistory_=false;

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
            if(out.newGame&&rec.squares==initial&&item.board.squares!=initial)continue;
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
            if(out.newGame&&rec.squares==initial)selected=startPos;
            else if(fastNewGameBoard)selected=fastNewGameBoard;
            else selected=resolve(im,rec.squares,in,out);
            out.source="vision";
        } else if(arraySquares) {
            selected=resolve(im,*arraySquares,in,out);
            out.source="application board array";
        } else {
            // Keep tracking transiently through highlights/drags; reset after repeated misses.
            return refuse("low-confidence board reading");
        }
    }

    if(!selected||!ChessMoveList::validPosition(*selected))return refuse("position or side to move unknown");

    if(!visual&&in.hasOrientation)calibration.whiteAtBottom=in.whiteAtBottom;
    bool changed= !displayed_ || board.toFEN()!=selected->toFEN() ||
                  out.recalibrated || oldOrientation!=calibration.whiteAtBottom || geometryChanged;

    if(out.newGame) {
        history_.clear();
        reviewMode_=in.uiHintsReview;
        liveForwardMoves_=0;
    } else if(tracked_&&board.squares!=selected->squares) {
        if(out.moves.empty()&&selected->squares!=out.previous.squares) {
            auto d=out.previous.inferMovesFromObservedGrid(selected->squares,64);
            if(d.matchedSquares==64&&!d.ambiguous)out.moves=d.moves;
        }
        if(in.uiHintsReview || matchedHistory_) {
            reviewMode_=true;
            liveForwardMoves_=0;
        } else if(!out.moves.empty()) {
            if(reviewMode_ && ++liveForwardMoves_>=3) {
                reviewMode_=false;
            }
        } else {
            // Non-sequential jump to a different position mid-session indicates review/analysis/puzzle scrubbing.
            reviewMode_=true;
            liveForwardMoves_=0;
        }
        history_.push_back(board);
        if(history_.size()>256)history_.erase(history_.begin());
    } else if(in.uiHintsReview) {
        reviewMode_=true;
        liveForwardMoves_=0;
    }
    board=*selected;
    tracked_=true;
    displayed_=true;
    badReads_=0;
    squareSignature(im,rect,sigMean_,sigContrast_);
    haveSig_=true;
    out.accepted=true;
    out.changed=changed;
    out.orientationChanged=oldOrientation!=calibration.whiteAtBottom;
    out.whiteAtBottom=calibration.whiteAtBottom;
    out.isReviewMode=reviewMode_||in.uiHintsReview;
    return out;
}
}

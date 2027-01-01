#include <memory>
#include "CDAdaptiveVision.hpp"
#include "CDChessEngineCore.hpp"
#include <algorithm>
#include <cmath>
#include <numeric>

namespace chessdad {
namespace {

using RGB = std::array<float,3>;

RGB px(const RGBImage& im, float x, float y) {
    int ix = std::clamp((int)std::floor(x), 0, im.width - 1);
    int iy = std::clamp((int)std::floor(y), 0, im.height - 1);
    size_t i = ((size_t)iy * im.width + ix) * im.channels;
    return {im.data[i]/255.f, im.data[i+1]/255.f, im.data[i+2]/255.f};
}
float dist(const RGB& a, const RGB& b) {
    return (std::fabs(a[0]-b[0]) + std::fabs(a[1]-b[1]) + std::fabs(a[2]-b[2])) / 3.f;
}
float checker(const RGBImage& im, float x, float y, float d) {
    if (x-d < 0 || y-d < 0 || x+d >= im.width || y+d >= im.height) return 0;
    RGB a=px(im,x-d,y-d), b=px(im,x+d,y-d), c=px(im,x-d,y+d), e=px(im,x+d,y+d);
    float adj=(dist(a,b)+dist(c,e)+dist(a,c)+dist(b,e))*0.5f;
    float diag=dist(a,e)+dist(b,c);
    return std::max(0.f, adj-0.75f*diag);
}
RGB background(const SquarePatch& p) {
    RGB out{};
    constexpr int D=SquarePatch::kDim;
    // Median of perimeter samples resists coordinates and pieces near the centre.
    for (int c=0;c<3;++c) {
        std::array<float,24> v{}; int n=0;
        for (int k: {0,1,2,D-3,D-2,D-1}) {
            v[n++]=p.rgb[k*3+c];
            v[n++]=p.rgb[((D-1)*D+k)*3+c];
            v[n++]=p.rgb[(k*D)*3+c];
            v[n++]=p.rgb[(k*D+D-1)*3+c];
        }
        std::nth_element(v.begin(),v.begin()+n/2,v.end());
        out[c]=v[n/2];
    }
    return out;
}
struct VisualSquare {
    SquarePatch p;
    RGB bg{};
    float coverage=0;
    float pieceLuma=0;
};
VisualSquare visual(const RGBImage& im,const BoardRect& r,int col,int row) {
    VisualSquare v;
    v.p=BoardRecognizer::extractSquarePatch(im,r,col,7-row,true);
    v.bg=background(v.p);
    int n=0; float lum=0;
    for(int i=0;i<SquarePatch::kPixels;++i) {
        RGB q{v.p.rgb[i*3],v.p.rgb[i*3+1],v.p.rgb[i*3+2]};
        if(dist(q,v.bg)>0.10f) {
            ++n; lum += 0.299f*q[0]+0.587f*q[1]+0.114f*q[2];
        }
    }
    v.coverage=n/(float)SquarePatch::kPixels;
    v.pieceLuma=n?lum/n:0;
    return v;
}
}

float AdaptiveVision::boardScore(const RGBImage& im,const BoardRect& r) {
    if(!im.valid()||!r.valid()||r.x<0||r.y<0||r.x+r.size>im.width||r.y+r.size>im.height) return 0;
    float s=r.size/8.f;
    float d=std::max(1.5f,s*0.16f);
    int cross=0;
    for(int j=1;j<8;++j) for(int i=1;i<8;++i)
        if(checker(im,r.x+i*s,r.y+j*s,d)>0.055f) ++cross;

    // Check exterior continuation near the middle of each edge.
    std::array<RGB,64> corners{};
    for(int j=0;j<8;++j) for(int i=0;i<8;++i)
        corners[j*8+i]=px(im,r.x+(i+0.12f)*s,r.y+(j+0.12f)*s);
    int outerMatches=0, outerSamples=0;
    auto outside=[&](float x,float y,const RGB& inside) {
        if(x<0||y<0||x>=im.width||y>=im.height) return;
        ++outerSamples;
        if(dist(px(im,x,y),inside)<0.035f) ++outerMatches;
    };
    for(int k=0;k<8;++k) {
        float t=(k+0.12f)*s;
        outside(r.x-0.15f*s,r.y+t,px(im,r.x+0.12f*s,r.y+t));
        outside(r.x+r.size+0.15f*s,r.y+t,px(im,r.x+r.size-0.12f*s,r.y+t));
        outside(r.x+t,r.y-0.15f*s,px(im,r.x+t,r.y+0.12f*s));
        outside(r.x+t,r.y+r.size+0.15f*s,px(im,r.x+t,r.y+r.size-0.12f*s));
    }
    float base=cross/49.f;
    // Penalize a grid shifted inside a larger checker pattern only slightly:
    // a surrounding frame may legitimately match one board colour.
    float exterior=outerSamples ? (float)outerMatches/outerSamples : 0.f;
    return std::max(0.f,base-0.18f*exterior);
}

BoardRect AdaptiveVision::detect(const RGBImage& im,BoardRect hint) {
    BoardRect result;
    if(!im.valid()||im.width<64||im.height<64||im.channels<3) return result;
    if(im.data.size() < (size_t)im.width*(size_t)im.height*(size_t)im.channels) return result;
    int W=im.width,H=im.height;
    float scale=std::max(1.f,std::min(W,H)/160.f);
    int w=std::max(1,(int)std::floor(W/scale)),h=std::max(1,(int)std::floor(H/scale));
    RGBImage small; small.width=w;small.height=h;small.channels=3;small.data.resize((size_t)w*h*3);
    for(int y=0;y<h;++y) for(int x=0;x<w;++x) {
        int sx=std::min(W-1,(int)((x+0.5f)*scale)),sy=std::min(H-1,(int)((y+0.5f)*scale));
        size_t a=((size_t)sy*W+sx)*im.channels,b=((size_t)y*w+x)*3;
        for(int c=0;c<3;++c) small.data[b+c]=im.data[a+c];
    }

    std::vector<float> corner((size_t)w*h,0);
    for(int y=2;y<h-2;++y) for(int x=2;x<w-2;++x) {
        float c=checker(small,x+0.5f,y+0.5f,2.0f);
        corner[y*w+x]=std::min(1.f,c*4.f);
    }
    // Dilate so that a coarse grid still samples nearby intersections.
    std::vector<float> dil((size_t)w*h,0);
    for(int y=1;y<h-1;++y) for(int x=1;x<w-1;++x) {
        float m=0;
        for(int dy=-1;dy<=1;++dy) for(int dx=-1;dx<=1;++dx)
            m=std::max(m,corner[(y+dy)*w+x+dx]*(dx==0&&dy==0?1.f:0.85f));
        dil[y*w+x]=m;
    }
    std::vector<float> cols(w,0),rows(h,0);
    for(int y=0;y<h;++y) for(int x=0;x<w;++x) {
        float c=dil[y*w+x];
        cols[x]+=c; rows[y]+=c;
    }

    struct Cand {float score; int x,y,s;};
    std::vector<Cand> candidates;
    auto grid2d=[&](float x,float y,float s)->float {
        float sum=0;
        for(int j=1;j<8;++j) {
            int yy=(int)std::round(y+j*s/8.f);
            if(yy<0||yy>=h) return 0;
            for(int i=1;i<8;++i) {
                int xx=(int)std::round(x+i*s/8.f);
                if(xx<0||xx>=w) return 0;
                sum+=dil[yy*w+xx];
            }
        }
        return sum/49.f;
    };

    int minDim=std::min(w,h);
    for(int s=std::max(32,(int)(minDim*0.45f));s<=minDim;s+=2) {
        std::vector<std::pair<float,int>> xs,ys;
        for(int x=0;x<=w-s;++x) {
            float v=0;
            for(int k=1;k<8;++k) v+=cols[std::min(w-1,x+(k*s+4)/8)];
            xs.push_back({v,x});
        }
        for(int y=0;y<=h-s;++y) {
            float v=0;
            for(int k=1;k<8;++k) v+=rows[std::min(h-1,y+(k*s+4)/8)];
            ys.push_back({v,y});
        }
        auto select=[](std::vector<std::pair<float,int>>& a,int limit,int separation) {
            std::sort(a.begin(),a.end(),[](auto& l,auto& r){return l.first>r.first;});
            std::vector<int> out;
            for(auto& p:a) {
                if(p.first<=0) break;
                bool close=false;
                for(int q:out) if(std::abs(q-p.second)<separation){close=true;break;}
                if(!close) out.push_back(p.second);
                if((int)out.size()>=limit) break;
            }
            return out;
        };
        auto bx=select(xs,5,2),by=select(ys,6,2);
        float best=-1; Cand bc{0,0,0,s};
        for(int x:bx) for(int y:by) {
            float v=grid2d(x,y,s);
            if(v>best){best=v;bc={v,x,y,s};}
        }
        if(best>0.20f) candidates.push_back(bc);
    }
    if(hint.valid()) candidates.push_back({grid2d(hint.x/scale,hint.y/scale,hint.size/scale),
        (int)std::round(hint.x/scale),(int)std::round(hint.y/scale),(int)std::round(hint.size/scale)});

    std::sort(candidates.begin(),candidates.end(),[](const Cand& a,const Cand& b){
        return a.score*(0.85f+0.15f*std::min(1.f,a.s/160.f)) > b.score*(0.85f+0.15f*std::min(1.f,b.s/160.f));
    });

    // Edge strength between adjacent pixels identifies the exact grid boundaries.
    // Coarse checker responses span several pixels and are insufficient for final alignment.
    auto full=[&](const BoardRect& r)->float {
        if(!r.valid()||r.x<0||r.y<0||r.x+r.size>W||r.y+r.size>H) return -1;
        float s=r.size/8.f,sum=0;
        for(int k=0;k<=8;++k) {
            int x=r.x+(int)std::lround(k*s);
            int y=r.y+(int)std::lround(k*s);
            for(int j=0;j<8;++j) {
                float t=(j+0.16f)*s;
                float weight=(k==0||k==8)?0.65f:1.f;
                if(x>0&&x<W) sum+=weight*std::min(.5f,dist(px(im,x-1,r.y+t),px(im,x,r.y+t)));
                if(y>0&&y<H) sum+=weight*std::min(.5f,dist(px(im,r.x+t,y-1),px(im,r.x+t,y)));
            }
            if(k==0||k==8) {
                // A board flush with the screen is a plausible outer boundary.
                if(x==0||x==W) sum+=.8f;
                if(y==0||y==H) sum+=.8f;
            }
        }
        return sum/144.f;
    };

    float bestFinal=-1;
    std::vector<BoardRect> tried;
    int processed=0;
    if(hint.valid()) {
        // Hint is evaluated below together with image-derived candidates.
    }
    for(const auto& c:candidates) {
        BoardRect r{(int)std::round(c.x*scale),(int)std::round(c.y*scale),(int)std::round(c.s*scale)};
        bool dup=false;
        for(auto& t:tried) if(std::abs(t.x-r.x)<=4*scale && std::abs(t.y-r.y)<=4*scale && std::abs(t.size-r.size)<=4*scale){dup=true;break;}
        if(dup) continue;
        tried.push_back(r);

        float cur=full(r);
        for(int step:{3,1}) {
            for(int iter=0;iter<12;++iter) {
                BoardRect bestR=r; float bestV=cur;
                for(int ds=-1;ds<=1;++ds) for(int dy=-1;dy<=1;++dy) for(int dx=-1;dx<=1;++dx) {
                    if(!ds&&!dy&&!dx) continue;
                    BoardRect q{r.x+dx*step,r.y+dy*step,r.size+ds*step};
                    float v=full(q);
                    if(v>bestV+1e-6f){bestV=v;bestR=q;}
                }
                if(bestR.x==r.x&&bestR.y==r.y&&bestR.size==r.size) break;
                r=bestR;cur=bestV;
            }
        }
        // Escape local minima: scan every offset on each axis independently.
        int radius=std::max(8,(int)std::ceil(4.f*scale));
        for(int iter=0;iter<4;++iter) {
            bool changed=false;
            for(int axis=0;axis<3;++axis) {
                BoardRect bestR=r;
                int rad=axis==2 ? radius*2 : radius;
                for(int d=-rad;d<=rad;++d) {
                    if(!d)continue;
                    BoardRect q=r;
                    if(axis==0)q.x+=d;
                    else if(axis==1)q.y+=d;
                    else q.size+=d;
                    float v=full(q);
                    if(v>cur+1e-6f){cur=v;bestR=q;}
                }
                if(bestR.x!=r.x||bestR.y!=r.y||bestR.size!=r.size){r=bestR;changed=true;}
            }
            if(!changed)break;
        }
        float q=boardScore(im,r);
        float combined=q+0.12f*(float)r.size/std::min(W,H)+0.25f*std::max(0.f,cur);
        if(q>=0.62f && combined>bestFinal){bestFinal=combined;result=r;}
        if(++processed>=5) break;
    }
    if(hint.valid()) {
        float q=boardScore(im,hint);
        float combined=q+0.12f*(float)hint.size/std::min(W,H)+0.25f*std::max(0.f,full(hint));
        if(q>=0.62f && combined>bestFinal) result=hint;
    }
    return result;
}

bool AdaptiveVision::plausible(const std::array<Piece,64>& b) {
    int wk=0,bk=0,wp=0,bp=0;
    for(int i=0;i<64;++i) {
        if(b[i]==Piece::WK)++wk;
        if(b[i]==Piece::BK)++bk;
        if(b[i]==Piece::WP)++wp;
        if(b[i]==Piece::BP)++bp;
        if((i<8||i>=56)&&(pieceType(b[i])==PieceType::Pawn)) return false;
    }
    return wk==1&&bk==1&&wp<=8&&bp<=8;
}

bool AdaptiveVision::reliable(const RecognitionOutput& o) {
    return o.ok && o.lowConfidenceCount==0 && o.avgConfidence>=0.62f && plausible(o.squares);
}

namespace {
struct PieceMask {
    std::array<bool,SquarePatch::kPixels> mask{};
    float coverage=0, luma=0;
};
PieceMask fillMask(const VisualSquare& v) {
    PieceMask out;
    constexpr int D=SquarePatch::kDim;
    std::array<bool,SquarePatch::kPixels> bg{};
    std::array<int,SquarePatch::kPixels> queue{};
    int head=0,tail=0;
    auto col=[&](int i)->RGB{return {v.p.rgb[i*3],v.p.rgb[i*3+1],v.p.rgb[i*3+2]};};
    auto add=[&](int i) {
        if(bg[i])return;
        if(dist(col(i),v.bg)>.075f)return;
        bg[i]=true;queue[tail++]=i;
    };
    for(int k=0;k<D;++k){add(k);add((D-1)*D+k);add(k*D);add(k*D+D-1);}
    while(head<tail) {
        int i=queue[head++],x=i%D,y=i/D;
        if(x>0)add(i-1);
        if(x<D-1)add(i+1);
        if(y>0)add(i-D);
        if(y<D-1)add(i+D);
    }
    int count=0;
    float sum=0,weight=0;
    for(int y=0;y<D;++y)for(int x=0;x<D;++x) {
        int i=y*D+x;
        if(bg[i])continue;
        out.mask[i]=true;++count;
        // Interior pixels carry the piece colour; outlines have strong local gradients.
        if(x>0&&x<D-1&&y>0&&y<D-1) {
            bool interior=!bg[i-1]&&!bg[i+1]&&!bg[i-D]&&!bg[i+D];
            float w=interior ? 1.f/(1.f+8.f*v.p.grad[i]) : .08f;
            RGB q=col(i);
            sum+=w*(.299f*q[0]+.587f*q[1]+.114f*q[2]);
            weight+=w;
        }
    }
    out.coverage=count/(float)SquarePatch::kPixels;
    out.luma=weight>0?sum/weight:0;
    return out;
}
float diffMask(const PieceMask& a,const PieceMask& b) {
    int inter=0,uni=0;
    for(int i=0;i<SquarePatch::kPixels;++i){inter+=a.mask[i]&&b.mask[i];uni+=a.mask[i]||b.mask[i];}
    return uni?1.f-(float)inter/uni:0.f;
}
}

bool AdaptiveVision::looksLikeStart(const RGBImage& im,const BoardRect& r,bool* whiteAtBottom,
                                    float* confidence,const CalibrationData* previous) {
    if(confidence)*confidence=0;
    if(!im.valid()||!r.valid()||boardScore(im,r)<0.62f)return false;
    // Heap buffers: these are ~410 KB + ~26 KB and overflowed the 512 KB GCD worker stack on iOS (SIGBUS).
    auto vBuf=std::make_unique<VisualSquare[]>(64);
    auto mBuf=std::make_unique<PieceMask[]>(64);
    VisualSquare* v=vBuf.get();
    PieceMask* m=mBuf.get();
    for(int row=0;row<8;++row)for(int col=0;col<8;++col) {
        v[row*8+col]=visual(im,r,col,row);
        m[row*8+col]=fillMask(v[row*8+col]);
    }
    int good=0,centreBad=0;
    for(int row=0;row<8;++row)for(int col=0;col<8;++col) {
        int i=row*8+col;
        bool occupied=row<2||row>5;
        if(occupied) {
            if(m[i].coverage>=.08f||v[i].p.gradEnergy>=.06f)++good;
        } else {
            if(m[i].coverage<=.06f)++good;else ++centreBad;
        }
    }
    if(good<63||centreBad>0)return false;

    float pawnDiff=0;int pn=0;
    for(int row:{1,6})for(int col=2;col<8;++col) {
        pawnDiff+=diffMask(m[row*8+col],m[row*8+col-2]);++pn;
    }
    pawnDiff/=pn;
    if(pawnDiff>.30f)return false;

    float symmetry=0;
    for(int row:{0,7})for(int col=0;col<3;++col)
        symmetry+=diffMask(m[row*8+col],m[row*8+7-col]);
    symmetry/=6;
    if(symmetry>.40f)return false;

    float different=0;
    for(int row:{0,7}) {
        different+=diffMask(m[row*8],m[row*8+1]);
        different+=diffMask(m[row*8],m[row*8+2]);
        different+=diffMask(m[row*8+3],m[row*8+4]);
    }
    if(different<.25f)return false;

    // The two sides must also be distinguishable by colour or outline.
    float top=0,bottom=0;
    std::vector<float> tv,bv;
    for(int row=0;row<2;++row)for(int col=0;col<8;++col)tv.push_back(m[row*8+col].luma);
    for(int row=6;row<8;++row)for(int col=0;col<8;++col)bv.push_back(m[row*8+col].luma);
    std::sort(tv.begin(),tv.end());std::sort(bv.begin(),bv.end());
    // Trimmed mean reduces the influence of low-contrast squares.
    for(int i=3;i<13;++i){top+=tv[i]/10;bottom+=bv[i]/10;}

    bool resolved=false,white=true;
    if(previous&&previous->calibrated) {
        auto aBuf=std::make_unique<CalibrationData>(*previous);
        auto bBuf=std::make_unique<CalibrationData>(*previous);
        CalibrationData& a=*aBuf; CalibrationData& b=*bBuf;
        a.whiteAtBottom=true;b.whiteAtBottom=false;
        auto ra=BoardRecognizer::recognizeBoard(im,r,a);
        auto rb=BoardRecognizer::recognizeBoard(im,r,b);
        bool va=reliable(ra)&&ra.squares==ChessBoard::startPosition().squares;
        bool vb=reliable(rb)&&rb.squares==ChessBoard::startPosition().squares;
        if(va!=vb){white=va;resolved=true;}
    }
    if(!resolved) {
        if(std::fabs(top-bottom)<.12f)return false;
        white=bottom>top;
    }
    if(whiteAtBottom)*whiteAtBottom=white;
    if(confidence)*confidence=std::clamp((good/64.f)*(1.f-.5f*pawnDiff-.25f*symmetry),0.f,1.f);
    return true;
}

AutoCalibration AdaptiveVision::autoCalibrate(const RGBImage& im,BoardRect hint,const CalibrationData* previous) {
    auto aBuf=std::make_unique<AutoCalibration>();
    AutoCalibration& a=*aBuf;
    a.rect=detect(im,hint);
    if(!a.rect.valid()) return a;
    a.detectedBoard=true;
    a.boardConfidence=boardScore(im,a.rect);
    bool white=true;
    if(!looksLikeStart(im,a.rect,&white,&a.startConfidence,previous)) return a;

    // If the same templates still describe this board, retain them.
    auto freshBuf=std::make_unique<CalibrationData>();
    BoardRecognizer::calibrateFromStartPositionInto(*freshBuf,im,a.rect,white);
    CalibrationData& fresh=*freshBuf;
    auto rec=BoardRecognizer::recognizeBoard(im,a.rect,fresh);
    if(!reliable(rec)||rec.squares!=ChessBoard::startPosition().squares) return a;
    a.isStart=true;
    a.calibration=std::move(fresh);
    return a;
}
}

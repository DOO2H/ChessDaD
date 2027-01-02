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
// A 2x2 average. Square edges are antialiased, so one pixel often lands on the blend and the intersection scores zero.
RGB px2(const RGBImage& im, float x, float y) {
    RGB a=px(im,x,y), b=px(im,x+1.f,y), c=px(im,x,y+1.f), d=px(im,x+1.f,y+1.f);
    return {(a[0]+b[0]+c[0]+d[0])*0.25f,(a[1]+b[1]+c[1]+d[1])*0.25f,(a[2]+b[2]+c[2]+d[2])*0.25f};
}
float dist(const RGB& a, const RGB& b) {
    return (std::fabs(a[0]-b[0]) + std::fabs(a[1]-b[1]) + std::fabs(a[2]-b[2])) / 3.f;
}
// Lightness and hue apart. A yellow highlight shifts both, but two squares of the
// same theme stay closer than a square and a piece.
float toneDist(const RGB& a, const RGB& b) {
    float la=0.299f*a[0]+0.587f*a[1]+0.114f*a[2];
    float lb=0.299f*b[0]+0.587f*b[1]+0.114f*b[2];
    float ch=0.f;
    for(int c=0;c<3;++c) ch+=std::fabs((a[c]-la)-(b[c]-lb));
    return 0.55f*std::fabs(la-lb)+0.45f*(ch/3.f);
}
float checker(const RGBImage& im, float x, float y, float d) {
    if (x-d < 1 || y-d < 1 || x+d+1 >= im.width || y+d+1 >= im.height) return 0;
    RGB a=px2(im,x-d,y-d), b=px2(im,x+d,y-d), c=px2(im,x-d,y+d), e=px2(im,x+d,y+d);
    float adj=(dist(a,b)+dist(c,e)+dist(a,c)+dist(b,e))*0.5f;
    float diag=dist(a,e)+dist(b,c);
    return std::max(0.f, adj-0.75f*diag);
}
// 1 when the rectangle sits inside a larger checker: the colour continues past the edge.
// Coordinate glyphs are thin, so the sample is half a square outside the playing area.
float outsideContinuation(const RGBImage& im, const BoardRect& r) {
    float s=r.size/8.f;
    int match=0, n=0;
    auto one=[&](float x,float y,float ix,float iy) {
        if(x<1||y<1||x+1>=im.width||y+1>=im.height) return;
        if(ix<1||iy<1||ix+1>=im.width||iy+1>=im.height) return;
        ++n;
        if(dist(px2(im,x,y), px2(im,ix,iy))<0.08f) ++match;
    };
    float outd=s*0.55f;
    for(int k=0;k<8;++k) {
        float t=(k+0.5f)*s;
        one(r.x-outd, r.y+t, r.x+s*0.28f, r.y+t);
        one(r.x+r.size+outd, r.y+t, r.x+r.size-s*0.28f, r.y+t);
        one(r.x+t, r.y-outd, r.x+t, r.y+s*0.28f);
        one(r.x+t, r.y+r.size+outd, r.x+t, r.y+r.size-s*0.28f);
    }
    return n ? (float)match/n : 0.f;
}
// Fraction of squares whose corner matches its own colour and not the other one.
// Two stable colours reject menus that happen to have a few strong edges.
float twoColorFit(const RGBImage& im, const BoardRect& r) {
    if(!im.valid()||im.channels<3||!r.valid()||r.size<64||r.x<0||r.y<0||r.x+r.size>im.width||r.y+r.size>im.height) return 0;
    float s=r.size/8.f;
    std::array<RGB, 36> even{}, odd{};
    int nEven=0, nOdd=0;
    auto at=[&](float fx,float fy)->RGB { return px2(im, r.x+fx*s, r.y+fy*s); };
    for(int j=1;j<=6;++j) for(int i=1;i<=6;++i) {
        RGB c=at(i+0.20f, j+0.20f);
        if((i+j)&1) odd[nOdd++]=c; else even[nEven++]=c;
    }
    auto med=[&](const std::array<RGB, 36>& v, int n)->RGB {
        RGB o{0,0,0};
        if(n<=0) return o;
        std::array<float, 36> ch{};
        for(int c=0;c<3;++c) {
            for(int k=0;k<n;++k) ch[k]=v[k][c];
            std::nth_element(ch.begin(), ch.begin()+n/2, ch.begin()+n);
            o[c]=ch[n/2];
        }
        return o;
    };
    RGB eM=med(even, nEven), oM=med(odd, nOdd);
    if(toneDist(eM,oM)<0.036f) return 0;
    int hit=0;
    for(int j=0;j<8;++j) for(int i=0;i<8;++i) {
        RGB expect=((i+j)&1)?oM:eM;
        RGB other=((i+j)&1)?eM:oM;
        // Sample 3 corners so coordinate labels (bottom-left/top-left) or legal-move dots don't corrupt colour fit.
        RGB a=at(i+0.20f, j+0.20f);
        RGB b=at(i+0.80f, j+0.20f);
        RGB c=at(i+0.80f, j+0.80f);
        float good=std::min({toneDist(a,expect), toneDist(b,expect), toneDist(c,expect)});
        float bad=std::min({toneDist(a,other), toneDist(b,other), toneDist(c,other)});
        if(good+0.015f<bad) ++hit;
    }
    return hit/64.f;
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
    if(!im.valid()||im.channels<3||!r.valid()||r.x<0||r.y<0||r.x+r.size>im.width||r.y+r.size>im.height) return 0;
    float s=r.size/8.f;
    float d=std::max(1.5f,s*0.16f);
    int cross=0;
    for(int j=1;j<8;++j) for(int i=1;i<8;++i)
        if(checker(im,r.x+i*s,r.y+j*s,d)>0.055f) ++cross;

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

namespace {
// A 16x16 reading of one rectangle, then a 2-layer convolution.
// Every sample is inside that rectangle. The paywall and the rest of the screen are never read.
struct BoardNet {
    float k1[4][9]{};
    float b1[4]{};
    float k2[4][4][9]{};
    float b2[4]{};
    float w3[36*8]{};
    float b3[8]{};
    float w4[8]{};
    float b4=0;
    int seen=0;
    bool inited=false;

    void init() {
        if(inited) return;
        inited=true;
        const float h[9]={-0.25f,-0.25f,-0.25f, 0,0,0, 0.25f,0.25f,0.25f};
        const float v[9]={-0.25f,0,0.25f, -0.25f,0,0.25f, -0.25f,0,0.25f};
        const float c[9]={0,-0.2f,0, -0.2f,0.8f,-0.2f, 0,-0.2f,0};
        for(int i=0;i<9;++i){ k1[0][i]=h[i]; k1[1][i]=v[i]; k1[2][i]=c[i]; }
        for(int i=0;i<9;++i) k1[3][i]=((i*17)%7-3)*0.02f;
        for(int o=0;o<4;++o) for(int n=0;n<4;++n) for(int i=0;i<9;++i)
            k2[o][n][i]=((o*13+n*5+i*3)%9-4)*0.01f;
        for(int i=0;i<36*8;++i) w3[i]=((i*19)%11-5)*0.01f;
        for(int i=0;i<8;++i) w4[i]=0.05f;
    }

    static void grid(const RGBImage& im,const BoardRect& r,float* out) {
        float s=r.size/16.f;
        for(int y=0;y<16;++y) for(int x=0;x<16;++x) {
            RGB p=px2(im, r.x+(x+0.5f)*s, r.y+(y+0.5f)*s);
            out[y*16+x]=0.299f*p[0]+0.587f*p[1]+0.114f*p[2];
        }
    }

    float forward(const float* in) const {
        float h1[7*7*4];
        for(int oy=0;oy<7;++oy) for(int ox=0;ox<7;++ox) {
            int x0=ox*2, y0=oy*2;
            for(int f=0;f<4;++f) {
                float s=b1[f];
                for(int ky=0;ky<3;++ky) for(int kx=0;kx<3;++kx)
                    s+=in[(y0+ky)*16+(x0+kx)]*k1[f][ky*3+kx];
                h1[(oy*7+ox)*4+f]=s>0.f?s:0.f;
            }
        }
        float h2[36];
        for(int oy=0;oy<3;++oy) for(int ox=0;ox<3;++ox) {
            int x0=ox*2, y0=oy*2;
            for(int f=0;f<4;++f) {
                float s=b2[f];
                for(int n=0;n<4;++n) for(int ky=0;ky<3;++ky) for(int kx=0;kx<3;++kx)
                    s+=h1[((y0+ky)*7+(x0+kx))*4+n]*k2[f][n][ky*3+kx];
                h2[(oy*3+ox)*4+f]=s>0.f?s:0.f;
            }
        }
        float h3[8];
        for(int j=0;j<8;++j) {
            float s=b3[j];
            for(int i=0;i<36;++i) s+=w3[i*8+j]*h2[i];
            h3[j]=s>0.f?s:0.f;
        }
        float z=b4;
        for(int j=0;j<8;++j) z+=w4[j]*h3[j];
        if(z>8.f) return 1.f;
        if(z<-8.f) return 0.f;
        return 1.f/(1.f+std::exp(-z));
    }

    float score(const RGBImage& im,const BoardRect& r) {
        init();
        float g[256];
        grid(im,r,g);
        return forward(g);
    }

    void learn(const RGBImage& im,const BoardRect& r,float target) {
        init();
        float in[256];
        grid(im,r,in);
        float h1[7*7*4];
        for(int oy=0;oy<7;++oy) for(int ox=0;ox<7;++ox) {
            int x0=ox*2, y0=oy*2;
            for(int f=0;f<4;++f) {
                float s=b1[f];
                for(int ky=0;ky<3;++ky) for(int kx=0;kx<3;++kx)
                    s+=in[(y0+ky)*16+(x0+kx)]*k1[f][ky*3+kx];
                h1[(oy*7+ox)*4+f]=s>0.f?s:0.f;
            }
        }
        float h2[36];
        for(int oy=0;oy<3;++oy) for(int ox=0;ox<3;++ox) {
            int x0=ox*2, y0=oy*2;
            for(int f=0;f<4;++f) {
                float s=b2[f];
                for(int n=0;n<4;++n) for(int ky=0;ky<3;++ky) for(int kx=0;kx<3;++kx)
                    s+=h1[((y0+ky)*7+(x0+kx))*4+n]*k2[f][n][ky*3+kx];
                h2[(oy*3+ox)*4+f]=s>0.f?s:0.f;
            }
        }
        float h3[8];
        for(int j=0;j<8;++j) {
            float s=b3[j];
            for(int i=0;i<36;++i) s+=w3[i*8+j]*h2[i];
            h3[j]=s>0.f?s:0.f;
        }
        float z=b4;
        for(int j=0;j<8;++j) z+=w4[j]*h3[j];
        float p=z>8.f?1.f:z<-8.f?0.f:1.f/(1.f+std::exp(-z));
        float g=2.f*(p-target)*std::max(0.02f, p*(1.f-p));
        const float lr=0.05f;
        for(int j=0;j<8;++j) w4[j]=std::clamp(w4[j]-lr*g*h3[j], -1.5f, 1.5f);
        b4=std::clamp(b4-lr*g, -1.5f, 1.5f);
        if((seen&7)==0) {
            for(int j=0;j<8;++j) if(h3[j]>0.f) {
                float gj=g*w4[j];
                b3[j]=std::clamp(b3[j]-lr*gj, -1.5f, 1.5f);
                for(int i=0;i<36;++i) w3[i*8+j]=std::clamp(w3[i*8+j]-lr*gj*h2[i], -1.5f, 1.5f);
            }
        }
        if(target>0.5f) ++seen;
    }
};
BoardNet gBoardNet;
}

BoardRect AdaptiveVision::detect(const RGBImage& im,BoardRect hint) {
    BoardRect result;
    if(!im.valid()||im.width<64||im.height<64||im.channels<3) return result;
    if(im.data.size() < (size_t)im.width*(size_t)im.height*(size_t)im.channels) return result;
    int W=im.width,H=im.height;
    // The board does not move between frames. One score of the previous rectangle
    // replaces the full multi-scale search for as long as that rectangle is still a board.
    if(hint.valid() && hint.x>=0 && hint.y>=0 && hint.x+hint.size<=W && hint.y+hint.size<=H) {
        // Locked board: use hysteresis strictly lower than full-search entry (q>=0.50, col>=0.70)
        // so a board just accepted by full search cannot immediately fail on the very next frame.
        float q=boardScore(im, hint);
        float col=twoColorFit(im, hint);
        float cont=outsideContinuation(im, hint);
        bool strongGeo = q>=0.58f && cont<0.45f && col>=0.72f;
        bool holdGeo   = q>=0.46f && cont<0.50f && col>=0.64f;
        float p=gBoardNet.score(im, hint);
        if(strongGeo || (holdGeo && (gBoardNet.seen<8 || p>=0.30f))) {
            if(strongGeo && (gBoardNet.seen<24 || p<0.85f)) gBoardNet.learn(im, hint, 1.f);
            return hint;
        }
        if(q<0.30f && col<0.40f) gBoardNet.learn(im, hint, 0.f);
        // Do NOT return empty here: if the board shifted vertically (e.g. move strip/banner/Game 2),
        // fall through to the full multi-scale detector so the new board bounds are found immediately.
    }
    float scale=std::max(1.f,std::min(W,H)/160.f);
    int w=std::max(1,(int)std::floor(W/scale)),h=std::max(1,(int)std::floor(H/scale));
    RGBImage small; small.width=w;small.height=h;small.channels=3;small.data.resize((size_t)w*h*3);
    // Box filter. Nearest-neighbour sampling aliases the checker into a flat colour.
    for(int y=0;y<h;++y) for(int x=0;x<w;++x) {
        int x0=std::clamp((int)std::floor(x*scale), 0, W-1);
        int y0=std::clamp((int)std::floor(y*scale), 0, H-1);
        int x1=std::clamp((int)std::floor((x+1)*scale), x0+1, W);
        int y1=std::clamp((int)std::floor((y+1)*scale), y0+1, H);
        float acc[3]={0,0,0};
        int n=0;
        for(int sy=y0; sy<y1; ++sy) for(int sx=x0; sx<x1; ++sx) {
            size_t a=((size_t)sy*W+sx)*im.channels;
            acc[0]+=im.data[a]; acc[1]+=im.data[a+1]; acc[2]+=im.data[a+2];
            ++n;
        }
        size_t b=((size_t)y*w+x)*3;
        float inv=n?1.f/n:0.f;
        small.data[b]=(uint8_t)std::clamp(acc[0]*inv, 0.f, 255.f);
        small.data[b+1]=(uint8_t)std::clamp(acc[1]*inv, 0.f, 255.f);
        small.data[b+2]=(uint8_t)std::clamp(acc[2]*inv, 0.f, 255.f);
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
    for(int s=std::max(32,(int)(minDim*0.45f));s<=minDim;s+=4) {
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
                if(x>1&&x+1<W) sum+=weight*(0.70f*std::min(.5f,dist(px(im,x-2,r.y+t),px(im,x+1,r.y+t)))
                                          + 0.30f*std::min(.5f,dist(px(im,x-1,r.y+t),px(im,x,r.y+t))));
                if(y>1&&y+1<H) sum+=weight*(0.70f*std::min(.5f,dist(px(im,r.x+t,y-2),px(im,r.x+t,y+1)))
                                          + 0.30f*std::min(.5f,dist(px(im,r.x+t,y-1),px(im,r.x+t,y))));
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
        float col=twoColorFit(im,r);
        // The edge climb can sit on the coordinate frame. Nudge onto the two square colours.
        if(col>=0.55f) {
            for(int iter=0; iter<2; ++iter) {
                BoardRect bestR=r; float bestC=col;
                for(int axis=0; axis<3; ++axis) {
                    for(int d=-8; d<=8; d+=2) {
                        if(!d) continue;
                        BoardRect qn=r;
                        if(axis==0) qn.x+=d; else if(axis==1) qn.y+=d; else qn.size+=d;
                        if(qn.size<64||qn.x<0||qn.y<0||qn.x+qn.size>W||qn.y+qn.size>H) continue;
                        float v=twoColorFit(im,qn);
                        if(v>bestC+0.012f) { bestC=v; bestR=qn; }
                    }
                }
                if(bestR.x==r.x&&bestR.y==r.y&&bestR.size==r.size) break;
                r=bestR; col=bestC;
            }
            q=boardScore(im,r);
        }
        float combined=0.60f*col+0.40f*q+0.10f*(float)r.size/std::min(W,H)+0.12f*std::max(0.f,cur);
        if(col>=0.70f && q>=0.50f && combined>bestFinal){bestFinal=combined;result=r;}
        if(++processed>=8) break;
    }
    if(hint.valid()) {
        // Also try refining directly from the previous locked rect (handles 5-40px vertical shifts cleanly).
        BoardRect hr=hint;
        float hcur=full(hr);
        int hrad=std::max(12,(int)std::ceil(10.f*scale));
        for(int iter=0;iter<3;++iter) {
            bool changed=false;
            for(int axis=0;axis<3;++axis) {
                BoardRect bestR=hr;
                int rad=(axis==1)?hrad:std::max(8,(int)std::ceil(4.f*scale));
                for(int d=-rad;d<=rad;++d) {
                    if(!d) continue;
                    BoardRect q=hr;
                    if(axis==0)q.x+=d; else if(axis==1)q.y+=d; else q.size+=d;
                    float v=full(q);
                    if(v>hcur+1e-6f){hcur=v;bestR=q;}
                }
                if(bestR.x!=hr.x||bestR.y!=hr.y||bestR.size!=hr.size){hr=bestR;changed=true;}
            }
            if(!changed) break;
        }
        float col=twoColorFit(im,hr);
        float q=boardScore(im,hr);
        float combined=0.60f*col+0.40f*q+0.10f*(float)hr.size/std::min(W,H)+0.12f*std::max(0.f,hcur);
        if(col>=0.70f && q>=0.50f && combined>bestFinal) result=hr;
    }
    return result;
}

bool AdaptiveVision::plausible(const std::array<Piece,64>& b) {
    int wk=0,bk=0,wp=0,bp=0,wt=0,bt=0;
    int wq=0,wr=0,wb=0,wn=0,bq=0,br=0,bb=0,bn=0;
    for(int i=0;i<64;++i) {
        Piece p=b[i];
        if(p==Piece::Empty) continue;
        if(pieceColor(p)==Color::White) ++wt; else ++bt;
        switch(p) {
            case Piece::WK: ++wk; break;
            case Piece::BK: ++bk; break;
            case Piece::WP: ++wp; if(i<8||i>=56) return false; break;
            case Piece::BP: ++bp; if(i<8||i>=56) return false; break;
            case Piece::WQ: ++wq; break;
            case Piece::WR: ++wr; break;
            case Piece::WB: ++wb; break;
            case Piece::WN: ++wn; break;
            case Piece::BQ: ++bq; break;
            case Piece::BR: ++br; break;
            case Piece::BB: ++bb; break;
            case Piece::BN: ++bn; break;
            default: break;
        }
    }
    if(wk!=1||bk!=1||wp>8||bp>8||wt>16||bt>16) return false;
    int wExtra=std::max(0,wq-1)+std::max(0,wr-2)+std::max(0,wb-2)+std::max(0,wn-2);
    int bExtra=std::max(0,bq-1)+std::max(0,br-2)+std::max(0,bb-2)+std::max(0,bn-2);
    return wExtra<=(8-wp) && bExtra<=(8-bp);
}

bool AdaptiveVision::reliable(const RecognitionOutput& o) {
    if(!o.ok || !plausible(o.squares) || o.avgConfidence<0.64f) return false;
    for (int i = 0; i < 64; ++i) {
        if (o.squareScores[i] <= 0.40f) return false;
    }
    // A last-move highlight makes one or two squares uncertain. The position is still known.
    return o.lowConfidenceCount<=3;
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

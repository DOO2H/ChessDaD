#include <memory>
#include "CDBoardRecognizer.hpp"
#include "CDChessEngineCore.hpp"
#include <algorithm>
#include <cmath>
#include <sstream>
#include <vector>

namespace chessdad {

namespace {

inline bool isLightSquare(int file, int rank) {
    return ((file + rank) & 1) == 1; // a1 (0,0) is dark (0), h1 (7,0) is light (1)
}

inline void samplePixel(const RGBImage& img, float fx, float fy, float& r, float& g, float& b) {
    r = g = b = 0.f;
    if (!img.valid() || img.width < 1 || img.height < 1) return;
    int x = std::clamp(static_cast<int>(fx), 0, img.width - 1);
    int y = std::clamp(static_cast<int>(fy), 0, img.height - 1);
    size_t idx = (static_cast<size_t>(y) * static_cast<size_t>(img.width) + static_cast<size_t>(x)) * static_cast<size_t>(img.channels);
    if (idx + 2 >= img.data.size()) return;
    r = img.data[idx + 0] / 255.0f;
    g = img.data[idx + 1] / 255.0f;
    b = img.data[idx + 2] / 255.0f;
}

inline float luma(float r, float g, float b) {
    return 0.299f * r + 0.587f * g + 0.114f * b;
}

void computePatchFeatures(SquarePatch& p) {
    constexpr int D = SquarePatch::kDim;
    std::array<float, SquarePatch::kPixels> gray{};
    float sumL = 0.0f;
    for (int i = 0; i < SquarePatch::kPixels; ++i) {
        float l = luma(p.rgb[i * 3 + 0], p.rgb[i * 3 + 1], p.rgb[i * 3 + 2]);
        gray[i] = l;
        sumL += l;
    }
    p.meanLuma = sumL / SquarePatch::kPixels;

    float gEnergy = 0.0f;
    p.grad.fill(0.0f);
    for (int y = 1; y < D - 1; ++y) {
        for (int x = 1; x < D - 1; ++x) {
            float gx = -gray[(y - 1) * D + (x - 1)] + gray[(y - 1) * D + (x + 1)]
                       -2.0f * gray[y * D + (x - 1)] + 2.0f * gray[y * D + (x + 1)]
                       -gray[(y + 1) * D + (x - 1)] + gray[(y + 1) * D + (x + 1)];
            float gy = -gray[(y - 1) * D + (x - 1)] - 2.0f * gray[(y - 1) * D + x] - gray[(y - 1) * D + (x + 1)]
                       +gray[(y + 1) * D + (x - 1)] + 2.0f * gray[(y + 1) * D + x] + gray[(y + 1) * D + (x + 1)];
            float mag = std::sqrt(gx * gx + gy * gy);
            p.grad[y * D + x] = mag;
            gEnergy += mag;
        }
    }
    p.gradEnergy = gEnergy / SquarePatch::kPixels;
}

float znccFloat(const float* a, const float* b, int n) {
    float ma = 0.0f, mb = 0.0f;
    for (int i = 0; i < n; ++i) { ma += a[i]; mb += b[i]; }
    ma /= n; mb /= n;
    float num = 0.0f, da = 0.0f, db = 0.0f;
    for (int i = 0; i < n; ++i) {
        float xa = a[i] - ma;
        float xb = b[i] - mb;
        num += xa * xb;
        da  += xa * xa;
        db  += xb * xb;
    }
    if (da < 1e-6f && db < 1e-6f) return 1.0f;
    if (da < 1e-6f || db < 1e-6f) return 0.0f;
    return num / std::sqrt(da * db);
}

float l1SimilarityRGB(const SquarePatch& a, const SquarePatch& b) {
    float diff = 0.0f;
    constexpr int N = SquarePatch::kPixels * 3;
    for (int i = 0; i < N; ++i) {
        diff += std::fabs(a.rgb[i] - b.rgb[i]);
    }
    return std::max(0.0f, 1.0f - (diff / N) * 2.5f);
}

SquarePatch synthesizeOppositeBg(const SquarePatch& srcWithPiece, const SquarePatch& srcEmptyBg, const SquarePatch& dstEmptyBg) {
    SquarePatch out = dstEmptyBg;
    constexpr int D=SquarePatch::kDim;
    constexpr int N=SquarePatch::kPixels;
    std::array<float,N> delta{};
    for(int i=0;i<N;++i) {
        float d=0;
        for(int c=0;c<3;++c)d+=std::fabs(srcWithPiece.rgb[i*3+c]-srcEmptyBg.rgb[i*3+c]);
        delta[i]=d/3.f;
    }
    // Only pixels connected to the outside are background. White pieces on light
    // squares contain interior pixels very similar to the background colour.
    std::array<bool,N> outside{};
    std::array<int,N> queue{};
    int head=0,tail=0;
    auto visit=[&](int i) {
        if(!outside[i]&&delta[i]<.09f) {
            outside[i]=true;
            queue[tail++]=i;
        }
    };
    for(int k=0;k<D;++k) {
        visit(k);visit((D-1)*D+k);visit(k*D);visit(k*D+D-1);
    }
    while(head<tail) {
        int i=queue[head++],x=i%D,y=i/D;
        if(x>0)visit(i-1);
        if(x<D-1)visit(i+1);
        if(y>0)visit(i-D);
        if(y<D-1)visit(i+D);
    }
    for(int i=0;i<N;++i) {
        float alpha=std::clamp((delta[i]-.05f)/.14f,0.f,1.f);
        if(!outside[i])alpha=1.f;
        for(int c=0;c<3;++c)
            out.rgb[i*3+c]=alpha*srcWithPiece.rgb[i*3+c]+(1.f-alpha)*dstEmptyBg.rgb[i*3+c];
    }
    computePatchFeatures(out);
    return out;
}

using PatchRGB=std::array<float,3>;
PatchRGB patchCornerColour(const SquarePatch& p) {
    PatchRGB out{};
    constexpr int D=SquarePatch::kDim;
    for(int c=0;c<3;++c) {
        std::array<float,16> v{};int n=0;
        for(int y:{0,1,D-2,D-1})for(int x:{0,1,D-2,D-1})v[n++]=p.rgb[(y*D+x)*3+c];
        std::nth_element(v.begin(),v.begin()+8,v.end());
        out[c]=v[8];
    }
    return out;
}
float patchColourDistance(const PatchRGB& a,const PatchRGB& b) {
    return (std::fabs(a[0]-b[0])+std::fabs(a[1]-b[1])+std::fabs(a[2]-b[2]))/3.f;
}
// Flat empty squares must retain the learned board colour or a conventional
// translucent move/check highlight. An unrelated flat overlay is not an empty square.
bool plausibleEmptyColour(const SquarePatch& obs,const SquarePatch& expected) {
    PatchRGB o=patchCornerColour(obs), e=patchCornerColour(expected);
    float lo=luma(o[0],o[1],o[2]), le=luma(e[0],e[1],e[2]);
    float chroma=0.f;
    for(int c=0;c<3;++c) chroma+=std::fabs((o[c]-lo)-(e[c]-le));
    chroma/=3.f;
    // Same hue, only brighter or darker: a shadow or a theme shift, not a different square.
    if(chroma<=0.055f && std::fabs(lo-le)<=0.22f) return true;
    if(patchColourDistance(o,e)<=.10f)return true;
    const PatchRGB highlights[]={
        {1.f,1.f,.20f},{.96f,.96f,.41f},{.90f,.82f,.27f},{1.f,.80f,.10f},
        {.73f,.79f,.17f},{.61f,.78f,0.f},{.40f,.75f,.30f},{.20f,.80f,.35f},
        {1.f,.55f,.10f},{.95f,.42f,.28f},{1.f,.15f,.15f},{.86f,.20f,.24f},
        {.20f,.50f,1.f},{.10f,.70f,1.f},{.58f,.35f,.92f}
    };
    for(const auto& h:highlights) {
        float num=0,den=0;
        for(int c=0;c<3;++c){num+=(o[c]-e[c])*(h[c]-e[c]);den+=(h[c]-e[c])*(h[c]-e[c]);}
        if(den<1e-6f)continue;
        float alpha=num/den;
        if(alpha<0||alpha>.72f)continue;
        PatchRGB mixed{};
        for(int c=0;c<3;++c)mixed[c]=e[c]+alpha*(h[c]-e[c]);
        if(patchColourDistance(o,mixed)<.060f)return true;
    }
    return false;
}

PatchRGB patchBorderColour(const SquarePatch& p) {
    constexpr int D=SquarePatch::kDim;
    PatchRGB out{};
    std::array<float, D * 4> v{};
    for(int c=0;c<3;++c) {
        int n=0;
        for(int k=0;k<D;++k) {
            v[n++]=p.rgb[k*3+c];
            v[n++]=p.rgb[((D-1)*D+k)*3+c];
            v[n++]=p.rgb[(k*D)*3+c];
            v[n++]=p.rgb[(k*D+D-1)*3+c];
        }
        std::nth_element(v.begin(),v.begin()+n/2,v.begin()+n);
        out[c]=v[n/2];
    }
    return out;
}

PatchRGB pieceInkOf(const SquarePatch& p) {
    PatchRGB bg=patchBorderColour(p);
    float lb=luma(bg[0],bg[1],bg[2]);
    constexpr int D=SquarePatch::kDim;
    constexpr int kMaxInterior=(D-4)*(D-4);
    std::array<float, kMaxInterior> ch0{}, ch1{}, ch2{};
    int n=0;
    for(int y=2;y<D-2;++y) for(int x=2;x<D-2;++x) {
        int i=(y*D+x)*3;
        PatchRGB q{p.rgb[i],p.rgb[i+1],p.rgb[i+2]};
        float lq=luma(q[0],q[1],q[2]);
        if(patchColourDistance(q,bg)<=0.10f && std::fabs(lq-lb)<=0.12f) continue;
        ch0[n]=q[0]; ch1[n]=q[1]; ch2[n]=q[2];
        ++n;
    }
    if(n<8) return bg;
    PatchRGB o=bg;
    std::nth_element(ch0.begin(), ch0.begin()+n/2, ch0.begin()+n); o[0]=ch0[n/2];
    std::nth_element(ch1.begin(), ch1.begin()+n/2, ch1.begin()+n); o[1]=ch1[n/2];
    std::nth_element(ch2.begin(), ch2.begin()+n/2, ch2.begin()+n); o[2]=ch2[n/2];
    return o;
}

// Colour of the stone itself, with the square colour removed.
// A highlight changes the square; the piece's chroma and lightness stay.
float pieceInkSimRGB(const PatchRGB& A, const PatchRGB& B) {
    float la=luma(A[0],A[1],A[2]), lb=luma(B[0],B[1],B[2]);
    float chroma=0.f;
    for(int c=0;c<3;++c) chroma+=std::fabs((A[c]-la)-(B[c]-lb));
    chroma/=3.f;
    return std::max(0.f, 1.f-chroma*3.2f-std::fabs(la-lb)*0.85f);
}

float pieceInkSim(const SquarePatch& a, const SquarePatch& b) {
    return pieceInkSimRGB(pieceInkOf(a), pieceInkOf(b));
}

// Replace a translucent square highlight with the colour learned at calibration.
// This makes highlighted pieces, including pieces whose opposite-background template
// was synthesized from the starting position, comparable with normal templates.
SquarePatch normalizeHighlightedPatch(const SquarePatch& obs,const PatchRGB& from,const PatchRGB& to,float threshold) {
    SquarePatch out=obs;
    for(int i=0;i<SquarePatch::kPixels;++i) {
        PatchRGB q{obs.rgb[i*3],obs.rgb[i*3+1],obs.rgb[i*3+2]};
        float d=patchColourDistance(q,from);
        if(d<=threshold*.5f) {
            for(int c=0;c<3;++c)out.rgb[i*3+c]=to[c];
        } else if(d<threshold) {
            float w=(threshold-d)/(threshold*.5f);
            for(int c=0;c<3;++c)
                out.rgb[i*3+c]=std::clamp(q[c]+w*(to[c]-from[c]),0.f,1.f);
        }
    }
    computePatchFeatures(out);
    return out;
}

struct ShapeF { float v[8]; };
ShapeF shapeOf(const SquarePatch& p);
float shapeSim(const ShapeF& a,const ShapeF& b);

float patchMatchScore(const SquarePatch& obs,const SquarePatch& tmpl,int pi,
                     const ShapeF* obsShape=nullptr,const ShapeF* tmplShape=nullptr,
                     const PatchRGB* obsInk=nullptr,const PatchRGB* tmplInk=nullptr) {
    float rgbSim=l1SimilarityRGB(obs,tmpl);
    float rgbZNCC=znccFloat(obs.rgb.data(),tmpl.rgb.data(),SquarePatch::kPixels*3);
    float gradZNCC=znccFloat(obs.grad.data(),tmpl.grad.data(),SquarePatch::kPixels);
    float energyDiff=std::fabs(obs.gradEnergy-tmpl.gradEnergy);
    if(pi==0) {
        float emptyGradSim=std::max(0.0f,1.0f-energyDiff*8.0f);
        if(obs.gradEnergy<tmpl.gradEnergy+0.035f)
            return 0.20f*rgbSim+0.80f*emptyGradSim+0.15f;
        return 0.45f*rgbSim+0.55f*emptyGradSim-0.25f;
    }
    float inkS=(obsInk&&tmplInk)?pieceInkSimRGB(*obsInk,*tmplInk):pieceInkSim(obs,tmpl);
    float color=0.30f*rgbSim+0.22f*rgbZNCC+0.20f*gradZNCC+0.28f*inkS-0.12f*energyDiff;
    // The silhouette separates a bishop from a pawn when the colours are close.
    return 0.58f*color+0.42f*((obsShape&&tmplShape)?shapeSim(*obsShape,*tmplShape):shapeSim(shapeOf(obs),shapeOf(tmpl)));
}

// Silhouette, not edge direction. Direction is similar for every piece;
// the body is not: a rook is wide at the top, a pawn is a small head, a knight leans.
ShapeF shapeOf(const SquarePatch& p) {
    constexpr int D=SquarePatch::kDim;
    PatchRGB bg=patchBorderColour(p);
    float lb=luma(bg[0],bg[1],bg[2]);
    int on[SquarePatch::kPixels]={};
    int n=0, top=0, mid=0, bot=0, left=0, right=0;
    int rowN[D]={};
    int minX=D, maxX=-1, minY=D, maxY=-1;
    float cy=0.f;
    for(int y=1;y<D-1;++y) for(int x=1;x<D-1;++x) {
        int i=y*D+x;
        PatchRGB q{p.rgb[i*3],p.rgb[i*3+1],p.rgb[i*3+2]};
        float lq=luma(q[0],q[1],q[2]);
        if(patchColourDistance(q,bg)<=0.10f && std::fabs(lq-lb)<=0.12f) continue;
        on[i]=1;
        ++n;
        rowN[y]++;
        cy+=y;
        if(y<D/3) ++top;
        else if(y<2*D/3) ++mid;
        else ++bot;
        if(x<D/2) ++left; else ++right;
        minX=std::min(minX,x); maxX=std::max(maxX,x);
        minY=std::min(minY,y); maxY=std::max(maxY,y);
    }
    ShapeF f{};
    if(n<6) {
        f.v[4]=0.5f;
        f.v[6]=0.5f;
        return f;
    }
    auto band=[&](int y0,int y1){
        int m=0;
        for(int y=y0;y<=y1&&y<D;++y) m=std::max(m,rowN[y]);
        return m;
    };
    int topW=band(2,7), botW=band(12,17);
    int bbox=std::max(1,(maxX-minX+1)*(maxY-minY+1));
    f.v[0]=n/(float)SquarePatch::kPixels;
    f.v[1]=top/(float)n;
    f.v[2]=mid/(float)n;
    f.v[3]=bot/(float)n;
    f.v[4]=topW/(float)(topW+botW+1);
    f.v[5]=std::fabs(left-right)/(float)n;
    f.v[6]=cy/(n*(D-1));
    f.v[7]=n/(float)bbox;
    (void)on;
    return f;
}

float shapeSim(const ShapeF& a,const ShapeF& b) {
    float dot=0, na=0, nb=0;
    for(int i=0;i<8;++i) {
        dot+=a.v[i]*b.v[i];
        na+=a.v[i]*a.v[i];
        nb+=b.v[i]*b.v[i];
    }
    return dot/(std::sqrt(na*nb)+1e-4f);
}

// Two-layer network. The only labeled pieces we ever see are the starting
// position, so it is trained from those templates and used only to break a tie.
struct PieceNet {
    float w1[8*12]{};
    float b1[12]{};
    float w2[12*13]{};
    float b2[13]{};
    bool ok=false;

    int predict(const ShapeF& x, float& prob) const {
        float h[12];
        for(int j=0;j<12;++j) {
            float s=b1[j];
            for(int i=0;i<8;++i) s+=w1[i*12+j]*x.v[i];
            h[j]=s>0.f?s:0.f;
        }
        float o[13], m=-1e9f;
        for(int c=0;c<13;++c) {
            float s=b2[c];
            for(int j=0;j<12;++j) s+=w2[j*13+c]*h[j];
            o[c]=s;
            if(s>m) m=s;
        }
        float sum=0;
        int best=0;
        for(int c=0;c<13;++c) {
            o[c]=std::exp(o[c]-m);
            sum+=o[c];
            if(o[c]>o[best]) best=c;
        }
        prob=sum>0?o[best]/sum:0;
        return best;
    }
};

PieceNet trainPieceNet(const CalibrationData& cal) {
    PieceNet n;
    for(int i=0;i<8*12;++i) n.w1[i]=((i*37%100)-50)/800.f;
    for(int i=0;i<12*13;++i) n.w2[i]=((i*53%100)-50)/500.f;
    ShapeF xs[26];
    int ys[26];
    int N=0;
    for(int pi=0;pi<13;++pi) for(int sc=0;sc<2;++sc) {
        if(!cal.hasTemplate[pi][sc]) continue;
        xs[N]=shapeOf(cal.templates[pi][sc]);
        ys[N]=pi;
        if(++N==26) break;
    }
    if(N<8) return n;
    const float lr=0.08f;
    for(int ep=0;ep<40;++ep) {
        for(int s=0;s<N;++s) {
            float h[12], z[12];
            for(int j=0;j<12;++j) {
                float a=n.b1[j];
                for(int i=0;i<8;++i) a+=n.w1[i*12+j]*xs[s].v[i];
                z[j]=a;
                h[j]=a>0.f?a:0.f;
            }
            float o[13], m=-1e9f;
            for(int c=0;c<13;++c) {
                float a=n.b2[c];
                for(int j=0;j<12;++j) a+=n.w2[j*13+c]*h[j];
                o[c]=a;
                if(a>m) m=a;
            }
            float sum=0;
            for(int c=0;c<13;++c) { o[c]=std::exp(o[c]-m); sum+=o[c]; }
            float g[13], dh[12]={};
            for(int c=0;c<13;++c) g[c]=o[c]/sum-(c==ys[s]?1.f:0.f);
            for(int c=0;c<13;++c) for(int j=0;j<12;++j) dh[j]+=g[c]*n.w2[j*13+c];
            for(int c=0;c<13;++c) {
                n.b2[c]-=lr*g[c];
                for(int j=0;j<12;++j)
                    n.w2[j*13+c]-=lr*(g[c]*h[j]+0.001f*n.w2[j*13+c]);
            }
            for(int j=0;j<12;++j) {
                float d=z[j]>0.f?dh[j]:0.f;
                n.b1[j]-=lr*d;
                for(int i=0;i<8;++i)
                    n.w1[i*12+j]-=lr*(d*xs[s].v[i]+0.001f*n.w1[i*12+j]);
            }
        }
    }
    n.ok=true;
    return n;
}

} // namespace

BoardRect BoardRecognizer::detectBoardRect(const RGBImage& img) {
    BoardRect best;
    if (!img.valid() || img.width < 64 || img.height < 64) return best;

    // If image is already square (e.g., cropped board view), verify checkerboard periodicity first
    int W = img.width, H = img.height;

    // Compute grayscale downsampled to max 256px on longer side for fast edge projection
    int scale = std::max(1, std::max(W, H) / 256);
    int sw = W / scale, sh = H / scale;
    std::vector<float> gray(sw * sh, 0.0f);
    for (int y = 0; y < sh; ++y) {
        for (int x = 0; x < sw; ++x) {
            float r, g, b;
            samplePixel(img, x * scale + 0.5f * scale, y * scale + 0.5f * scale, r, g, b);
            gray[y * sw + x] = luma(r, g, b);
        }
    }

    // Score candidate square regions using checkerboard alternation score:
    // For a true 8x8 board, adjacent squares alternate high/low luminance consistently.
    auto scoreCandidate = [&](int x0, int y0, int sz) -> float {
        if (sz < 48 || x0 < 0 || y0 < 0 || x0 + sz > sw || y0 + sz > sh) return -1.0f;
        float sqSz = sz / 8.0f;
        float lightSum = 0.0f, darkSum = 0.0f;
        float lightSq = 0.0f, darkSq = 0.0f;
        int nL = 0, nD = 0;
        for (int r = 0; r < 8; ++r) {
            for (int f = 0; f < 8; ++f) {
                // Sample corners of each square (less occluded by pieces)
                float cx = x0 + (f + 0.16f) * sqSz;
                float cy = y0 + (r + 0.16f) * sqSz;
                int px = std::clamp(static_cast<int>(cx), 0, sw - 1);
                int py = std::clamp(static_cast<int>(cy), 0, sh - 1);
                float v = gray[py * sw + px];
                if (((r + f) & 1) == 0) { lightSum += v; lightSq += v * v; nL++; }
                else                    { darkSum  += v; darkSq  += v * v; nD++; }
            }
        }
        float mL = lightSum / nL, mD = darkSum / nD;
        float varL = std::max(0.0f, lightSq / nL - mL * mL);
        float varD = std::max(0.0f, darkSq  / nD - mD * mD);
        float contrast = std::fabs(mL - mD);
        float stdSum = std::sqrt(varL) + std::sqrt(varD) + 0.03f;
        // High contrast between alternating squares & low within-color variance
        return (contrast / stdSum) * std::sqrt(static_cast<float>(sz) / std::min(sw, sh));
    };

    float bestScore = -1.0f;
    int bx = 0, by = 0, bsz = std::min(sw, sh);

    // Check full-width square centered vertically (most mobile chess apps)
    int minDim = std::min(sw, sh);
    for (float frac : {1.0f, 0.96f, 0.92f, 0.88f, 0.84f, 0.78f}) {
        int sz = static_cast<int>(minDim * frac);
        if (sz < 48) continue;
        int xStep = std::max(2, (sw - sz) / 6);
        int yStep = std::max(2, (sh - sz) / 10);
        for (int y = 0; y <= sh - sz; y += yStep) {
            for (int x = 0; x <= sw - sz; x += xStep) {
                float sc = scoreCandidate(x, y, sz);
                if (sc > bestScore) { bestScore = sc; bx = x; by = y; bsz = sz; }
            }
        }
    }

    // Local refinement around best candidate
    int ox = bx, oy = by, osz = bsz;
    for (int dsz = -4; dsz <= 4; dsz += 2) {
        for (int dy = -4; dy <= 4; dy += 1) {
            for (int dx = -4; dx <= 4; dx += 1) {
                float sc = scoreCandidate(ox + dx, oy + dy, osz + dsz);
                if (sc > bestScore) { bestScore = sc; bx = ox + dx; by = oy + dy; bsz = osz + dsz; }
            }
        }
    }

    int rx = std::clamp(bx * scale, 0, W - 1);
    int ry = std::clamp(by * scale, 0, H - 1);
    int rsz = std::min({bsz * scale, W - rx, H - ry});

    // Full-resolution 1-pixel grid-line refinement: maximize edge energy on the 7 interior horizontal & vertical square boundaries
    int pad = std::min(20, rsz / 10);
    int xMin = std::max(1, rx - pad), xMax = std::min(W - 2, rx + rsz + pad);
    int yMin = std::max(1, ry - pad), yMax = std::min(H - 2, ry + rsz + pad);

    std::vector<float> colEdge(W, 0.0f), rowEdge(H, 0.0f);
    for (int y = yMin; y <= yMax; y += 2) {
        for (int x = xMin; x <= xMax; x += 2) {
            float rL, gL, bL, rR, gR, bR, rU, gU, bU, rD, gD, bD;
            samplePixel(img, static_cast<float>(x - 1), static_cast<float>(y), rL, gL, bL);
            samplePixel(img, static_cast<float>(x + 1), static_cast<float>(y), rR, gR, bR);
            samplePixel(img, static_cast<float>(x), static_cast<float>(y - 1), rU, gU, bU);
            samplePixel(img, static_cast<float>(x), static_cast<float>(y + 1), rD, gD, bD);
            colEdge[x] += std::fabs(luma(rR, gR, bR) - luma(rL, gL, bL));
            rowEdge[y] += std::fabs(luma(rD, gD, bD) - luma(rU, gU, bU));
        }
    }

    auto gridScore = [&](int cx, int cy, int csz) -> float {
        if (csz < 64 || cx < 0 || cy < 0 || cx + csz > W || cy + csz > H) return -1.0f;
        float s = 0.0f;
        for (int k = 1; k <= 7; ++k) {
            int gx = cx + (csz * k) / 8;
            int gy = cy + (csz * k) / 8;
            if (gx >= 1 && gx < W - 1) s += colEdge[gx] + 0.5f * (colEdge[gx - 1] + colEdge[gx + 1]);
            if (gy >= 1 && gy < H - 1) s += rowEdge[gy] + 0.5f * (rowEdge[gy - 1] + rowEdge[gy + 1]);
        }
        return s;
    };

    float bestGrid = -1.0f;
    int fx = rx, fy = ry, fsz = rsz;
    for (int dsz = -16; dsz <= 16; dsz += 2) {
        int csz = rsz + dsz;
        for (int dy = -12; dy <= 12; dy += 2) {
            for (int dx = -12; dx <= 12; dx += 2) {
                float sc = gridScore(rx + dx, ry + dy, csz);
                if (sc > bestGrid) { bestGrid = sc; fx = rx + dx; fy = ry + dy; fsz = csz; }
            }
        }
    }
    // Final 1px polish
    int px0 = fx, py0 = fy, psz0 = fsz;
    for (int dsz = -2; dsz <= 2; ++dsz) {
        for (int dy = -2; dy <= 2; ++dy) {
            for (int dx = -2; dx <= 2; ++dx) {
                float sc = gridScore(px0 + dx, py0 + dy, psz0 + dsz);
                if (sc > bestGrid) { bestGrid = sc; fx = px0 + dx; fy = py0 + dy; fsz = psz0 + dsz; }
            }
        }
    }

    best.x = std::clamp(fx, 0, W - 1);
    best.y = std::clamp(fy, 0, H - 1);
    best.size = std::min({fsz, W - best.x, H - best.y});
    return best;
}

static SquarePatch extractSquarePatchOffset(const RGBImage& img, const BoardRect& rect,
                                            int file, int rank, bool whiteAtBottom,
                                            float offsetX, float offsetY) {
    SquarePatch patch;
    if (!img.valid() || !rect.valid()) return patch;

    int col = whiteAtBottom ? file : (7 - file);
    int row = whiteAtBottom ? (7 - rank) : rank; // row 0 = top of board

    float sqSz = rect.size / 8.0f;
    // Inner 76% of square avoids borders & rank/file corner labels
    float margin = 0.12f * sqSz;
    float x0 = rect.x + col * sqSz + margin + offsetX;
    float y0 = rect.y + row * sqSz + margin + offsetY;
    float span = sqSz - 2.0f * margin;

    constexpr int D = SquarePatch::kDim;
    for (int py = 0; py < D; ++py) {
        float fy = y0 + (py + 0.5f) * (span / D);
        for (int px = 0; px < D; ++px) {
            float fx = x0 + (px + 0.5f) * (span / D);
            float r, g, b;
            samplePixel(img, fx, fy, r, g, b);
            int idx = (py * D + px) * 3;
            patch.rgb[idx + 0] = r;
            patch.rgb[idx + 1] = g;
            patch.rgb[idx + 2] = b;
        }
    }
    computePatchFeatures(patch);
    return patch;
}

SquarePatch BoardRecognizer::extractSquarePatch(const RGBImage& img, const BoardRect& rect,
                                                int file, int rank, bool whiteAtBottom) {
    return extractSquarePatchOffset(img, rect, file, rank, whiteAtBottom, 0.0f, 0.0f);
}

CalibrationData BoardRecognizer::calibrateFromStartPosition(const RGBImage& img, const BoardRect& rect, bool whiteAtBottom) {
    auto heap = std::make_unique<CalibrationData>();
    calibrateFromStartPositionInto(*heap, img, rect, whiteAtBottom);
    return std::move(*heap);
}

void BoardRecognizer::calibrateFromStartPositionInto(CalibrationData& cal, const RGBImage& img, const BoardRect& rect, bool whiteAtBottom) {
    // Clear in place. Aggregate assignment materializes a ~166 KB temporary, and
    // AddressSanitizer keeps that temporary on the stack (~187 KB frame).
    for (auto& piece : cal.templates) {
        for (auto& patch : piece) {
            patch.rgb.fill(0.f);
            patch.grad.fill(0.f);
            patch.meanLuma = 0.f;
            patch.gradEnergy = 0.f;
        }
    }
    for (auto& piece : cal.hasTemplate) piece.fill(false);
    cal.calibrated = false;
    cal.whiteAtBottom = whiteAtBottom;
    if (!img.valid() || !rect.valid()) return;

    ChessBoard start = ChessBoard::startPosition();
    std::array<std::array<int, 2>, 13> counts{};
    for (auto& arr : counts) arr.fill(0);
    for (auto& arr : cal.hasTemplate) arr.fill(false);

    // Accumulate all patches by (piece, squareColor)
    for (int r = 0; r < 8; ++r) {
        for (int f = 0; f < 8; ++f) {
            Piece p = start.squares[makeSquare(f, r)];
            int pi = static_cast<int>(p);
            int sc = isLightSquare(f, r) ? 1 : 0;
            SquarePatch sp = extractSquarePatch(img, rect, f, r, whiteAtBottom);
            if (counts[pi][sc] == 0) {
                cal.templates[pi][sc] = sp;
            } else {
                float w = static_cast<float>(counts[pi][sc]);
                for (size_t i = 0; i < sp.rgb.size(); ++i) {
                    cal.templates[pi][sc].rgb[i] = (cal.templates[pi][sc].rgb[i] * w + sp.rgb[i]) / (w + 1.0f);
                }
            }
            counts[pi][sc]++;
            cal.hasTemplate[pi][sc] = true;
        }
    }

    // Recompute gradient features for averaged templates
    for (int pi = 0; pi < 13; ++pi) {
        for (int sc = 0; sc < 2; ++sc) {
            if (cal.hasTemplate[pi][sc]) {
                computePatchFeatures(cal.templates[pi][sc]);
            }
        }
    }

    // Synthesize missing opposite-color square templates (e.g. WK on light, WQ on dark, BK on dark, BQ on light)
    for (int pi = 1; pi < 13; ++pi) {
        if (cal.hasTemplate[pi][0] && !cal.hasTemplate[pi][1] && cal.hasTemplate[0][0] && cal.hasTemplate[0][1]) {
            cal.templates[pi][1] = synthesizeOppositeBg(cal.templates[pi][0], cal.templates[0][0], cal.templates[0][1]);
            cal.hasTemplate[pi][1] = true;
        } else if (cal.hasTemplate[pi][1] && !cal.hasTemplate[pi][0] && cal.hasTemplate[0][0] && cal.hasTemplate[0][1]) {
            cal.templates[pi][0] = synthesizeOppositeBg(cal.templates[pi][1], cal.templates[0][1], cal.templates[0][0]);
            cal.hasTemplate[pi][0] = true;
        }
    }

    cal.calibrated = cal.hasTemplate[0][0] && cal.hasTemplate[0][1];
    return;
}

RecognitionOutput BoardRecognizer::recognizeBoard(const RGBImage& img, const BoardRect& rect, const CalibrationData& cal) {
    RecognitionOutput out;
    if (!img.valid() || !rect.valid() || !cal.calibrated) return out;

    float confSum = 0.0f;
    uint64_t calKey = 1469598103934665603ull;
    calKey = (calKey ^ (uint64_t)cal.whiteAtBottom) * 1099511628211ull;
    for (int pi = 0; pi < 13; ++pi) {
        for (int sc = 0; sc < 2; ++sc) {
            if (!cal.hasTemplate[pi][sc]) continue;
            const auto& tp = cal.templates[pi][sc];
            calKey = (calKey ^ (uint64_t)(tp.gradEnergy * 1000000.f)) * 1099511628211ull;
            calKey = (calKey ^ (uint64_t)(tp.meanLuma * 1000000.f)) * 1099511628211ull;
            calKey = (calKey ^ (uint64_t)(tp.rgb[0] * 1000000.f)) * 1099511628211ull;
            calKey = (calKey ^ (uint64_t)(tp.rgb[600] * 1000000.f)) * 1099511628211ull;
        }
    }
    struct NetCache {
        uint64_t key = 0;
        PieceNet net;
        ShapeF tmplShape[13][2];
        PatchRGB tmplInk[13][2];
        bool haveTmplShape[13][2] = {};
        SquarePatch obs;
        SquarePatch adjusted;
        SquarePatch normalized;
        SquarePatch shifted;
    };
    thread_local std::unique_ptr<NetCache> cachePtr;
    if (!cachePtr) cachePtr = std::make_unique<NetCache>();
    NetCache& cache = *cachePtr;
    if (cache.key != calKey || !cache.net.ok) {
        cache.net = trainPieceNet(cal);
        for (int pi = 0; pi < 13; ++pi) for (int sc = 0; sc < 2; ++sc) {
            if (!cal.hasTemplate[pi][sc]) { cache.haveTmplShape[pi][sc] = false; continue; }
            cache.tmplShape[pi][sc] = shapeOf(cal.templates[pi][sc]);
            cache.tmplInk[pi][sc]   = pieceInkOf(cal.templates[pi][sc]);
            cache.haveTmplShape[pi][sc] = true;
        }
        cache.key = calKey;
    }
    PieceNet& net = cache.net;
    const auto& tmplShape = cache.tmplShape;
    const auto& tmplInk   = cache.tmplInk;
    const auto& haveTmplShape = cache.haveTmplShape;
    for (int r = 0; r < 8; ++r) {
        for (int f = 0; f < 8; ++f) {
            int sq = makeSquare(f, r);
            int sc = isLightSquare(f, r) ? 1 : 0;
            cache.obs = extractSquarePatch(img, rect, f, r, cal.whiteAtBottom);
            SquarePatch& obs = cache.obs;
            ShapeF obsShape = shapeOf(obs);
            PatchRGB obsInk = pieceInkOf(obs);

            float bestScore = -1e9f;
            float secondScore = -1e9f;
            int bestPiece = 0;

            auto classify = [&](const SquarePatch& patch, bool adjustTemplates, const PatchRGB& observedBg,
                                const ShapeF* patchShape, const PatchRGB* patchInk) {
                float best=-1e9f,second=-1e9f;
                int winner=0;
                for(int pi=0;pi<13;++pi) {
                    if(!cal.hasTemplate[pi][sc])continue;
                    float score;
                    if(!adjustTemplates) {
                        const ShapeF* ts = haveTmplShape[pi][sc] ? &tmplShape[pi][sc] : nullptr;
                        const PatchRGB* ti = haveTmplShape[pi][sc] ? &tmplInk[pi][sc] : nullptr;
                        score=patchMatchScore(patch,cal.templates[pi][sc],pi,patchShape,ts,patchInk,ti);
                    } else {
                        const auto& empty=cal.templates[0][sc];
                        PatchRGB learned=patchBorderColour(empty);
                        cache.adjusted=normalizeHighlightedPatch(cal.templates[pi][sc],learned,observedBg,.16f);
                        score=patchMatchScore(patch,cache.adjusted,pi);
                    }
                    if(score>best) {
                        second=best;best=score;winner=pi;
                    } else if(score>second)second=score;
                    // An obvious empty square does not need the other twelve templates.
                    if(pi==0 && !adjustTemplates && best>=0.90f) {
                        second=best-0.20f;
                        break;
                    }
                }
                bestScore=best;secondScore=second;bestPiece=winner;
            };
            PatchRGB unused{};
            classify(obs,false,unused,&obsShape,&obsInk);

            // Micro-alignment recovery: a 1-2px board rect shift between calibration and a flipped
            // game or restart can drop occupied-square ZNCC scores; probe small sub-2px offsets only
            // on uncertain occupied squares (zero cost on aligned frames, never masks occluded squares).
            if (bestPiece != 0 && bestScore > 0.45f && (bestScore < 0.86f || bestScore - secondScore < 0.045f)) {
                float step = std::clamp(rect.size / 260.0f, 1.2f, 2.5f);
                const float offsets[8][2] = {
                    {0.f, -step}, {0.f, step}, {-step, 0.f}, {step, 0.f},
                    {-step, -step}, {step, -step}, {-step, step}, {step, step}
                };
                float baseBest = bestScore;
                float origBest = bestScore, origSecond = secondScore;
                int origPiece = bestPiece;
                for (const auto& off : offsets) {
                    cache.shifted = extractSquarePatchOffset(img, rect, f, r, cal.whiteAtBottom, off[0], off[1]);
                    ShapeF sShape = shapeOf(cache.shifted);
                    PatchRGB sInk = pieceInkOf(cache.shifted);
                    classify(cache.shifted, false, unused, &sShape, &sInk);
                    if (bestPiece != 0 && bestScore > origBest && bestScore > baseBest + 0.015f) {
                        origBest = bestScore;
                        origSecond = secondScore;
                        origPiece = bestPiece;
                        if (origBest >= 0.94f && origBest - origSecond >= 0.06f) break;
                    }
                }
                bestScore = origBest;
                secondScore = origSecond;
                bestPiece = origPiece;
            }

            if(bestScore<.88f || bestScore-secondScore<.04f) {
                PatchRGB observedBg=patchBorderColour(obs);
                PatchRGB learnedBg=patchBorderColour(cal.templates[0][sc]);
                if(patchColourDistance(observedBg,learnedBg)>.045f &&
                   plausibleEmptyColour(obs,cal.templates[0][sc])) {
                    float originalBest=bestScore,originalSecond=secondScore;
                    int originalPiece=bestPiece;
                    cache.normalized=normalizeHighlightedPatch(obs,observedBg,learnedBg,.16f);
                    ShapeF normShape = shapeOf(cache.normalized);
                    PatchRGB normInk = pieceInkOf(cache.normalized);
                    classify(cache.normalized,false,unused,&normShape,&normInk);

                    // Also render learned templates onto the highlighted background.
                    // Border pixels can blend the piece and the background; this second
                    // comparison preserves the piece's original colours.
                    float nBest=bestScore,nSecond=secondScore;
                    int nPiece=bestPiece;
                    if(nBest<.80f || nBest-nSecond<.025f) {
                        classify(obs,true,observedBg,nullptr,nullptr);
                        if(nBest>=bestScore) {
                            bestScore=nBest;secondScore=nSecond;bestPiece=nPiece;
                        }
                    }
                    if(originalBest>bestScore) {
                        bestScore=originalBest;secondScore=originalSecond;bestPiece=originalPiece;
                    }
                }
            }

            // The network only breaks a close call, and only if the template
            // score of its class is already nearly as good.
            if(net.ok && bestScore-secondScore<0.045f && bestScore<0.90f) {
                float prob=0;
                int pred=net.predict(shapeOf(obs), prob);
                if(prob>=0.62f && pred!=bestPiece && cal.hasTemplate[pred][sc]) {
                    float alt=patchMatchScore(obs, cal.templates[pred][sc], pred);
                    if(alt+0.03f>=bestScore) {
                        secondScore=bestScore;
                        bestScore=alt;
                        bestPiece=pred;
                    }
                }
            }

            out.squares[sq] = static_cast<Piece>(bestPiece);
            out.squareMargins[sq] = bestScore - secondScore;
            bool uncertain = bestScore < 0.58f || bestScore - secondScore < 0.012f;
            if (bestPiece == 0 && !plausibleEmptyColour(obs, cal.templates[0][sc])) {
                uncertain = true;
                bestScore = std::min(bestScore, 0.30f);
            }
            confSum += std::clamp(bestScore, 0.0f, 1.0f);
            out.squareScores[sq] = bestScore;
            if (uncertain) out.lowConfidenceCount++;
        }
    }

    out.avgConfidence = confSum / 64.0f;
    out.ok = true;
    return out;
}

float BoardRecognizer::boardDiffScore(const RGBImage& a, const RGBImage& b, const BoardRect& rect) {
    if (!a.valid() || !b.valid() || !rect.valid() || a.width != b.width || a.height != b.height) return 1.0f;
    int step = std::max(2, rect.size / 64);
    float diff = 0.0f;
    int samples = 0;
    for (int y = rect.y; y < rect.y + rect.size && y < a.height; y += step) {
        for (int x = rect.x; x < rect.x + rect.size && x < a.width; x += step) {
            float r1, g1, b1, r2, g2, b2;
            samplePixel(a, static_cast<float>(x), static_cast<float>(y), r1, g1, b1);
            samplePixel(b, static_cast<float>(x), static_cast<float>(y), r2, g2, b2);
            diff += (std::fabs(r1 - r2) + std::fabs(g1 - g2) + std::fabs(b1 - b2)) / 3.0f;
            samples++;
        }
    }
    return samples > 0 ? (diff / samples) : 0.0f;
}

std::string CalibrationData::serialize() const {
    std::ostringstream oss;
    oss << "CHESSDAD_CAL_V1 " << (whiteAtBottom ? 1 : 0) << " " << (calibrated ? 1 : 0) << "\n";
    for (int pi = 0; pi < 13; ++pi) {
        for (int sc = 0; sc < 2; ++sc) {
            oss << (hasTemplate[pi][sc] ? 1 : 0);
            if (hasTemplate[pi][sc]) {
                for (float v : templates[pi][sc].rgb) {
                    int iv = std::clamp(static_cast<int>(std::round(v * 255.0f)), 0, 255);
                    oss << " " << iv;
                }
            }
            oss << "\n";
        }
    }
    return oss.str();
}

bool CalibrationData::deserialize(const std::string& blob) {
    std::istringstream iss(blob);
    std::string magic;
    int wab = 1, cal = 0;
    if (!(iss >> magic >> wab >> cal) || magic != "CHESSDAD_CAL_V1") return false;
    whiteAtBottom = (wab != 0);
    calibrated = (cal != 0);
    for (int pi = 0; pi < 13; ++pi) {
        for (int sc = 0; sc < 2; ++sc) {
            int has = 0;
            if (!(iss >> has)) return false;
            hasTemplate[pi][sc] = (has != 0);
            if (hasTemplate[pi][sc]) {
                for (float& v : templates[pi][sc].rgb) {
                    int iv = 0;
                    if (!(iss >> iv)) return false;
                    v = std::clamp(iv, 0, 255) / 255.0f;
                }
                computePatchFeatures(templates[pi][sc]);
            }
        }
    }
    return true;
}

} // namespace chessdad

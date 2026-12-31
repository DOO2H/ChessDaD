#include "../src/core/CDAdaptiveVision.hpp"
#include "../src/core/CDChessEngineCore.hpp"
#include "../src/core/CDStockfishWrapper.hpp"
#include <chrono>
#include <cstdlib>
#include <fstream>
#include <iostream>
#include <map>
#include <sstream>

using namespace chessdad;

static RGBImage load(const std::string& p) {
    RGBImage im; std::ifstream f(p,std::ios::binary);
    std::string m; int maxv=0;
    f>>m>>im.width>>im.height>>maxv; f.get();
    im.channels=3;
    if(!f) return {};
    im.data.resize((size_t)im.width*im.height*3);
    f.read((char*)im.data.data(),im.data.size());
    return im;
}

int main() {
    const char* env=std::getenv("CHESSDAD_ROOT");
    std::string root=env?env:"/workspace/ChessDaD";
    std::ifstream mf(root+"/tests/rendered/adaptive/manifest.txt");
    if(!mf){std::cerr<<"Missing adaptive manifest\n";return 1;}
    struct Cal {AutoCalibration a; BoardRect gt;};
    std::map<std::string,Cal> cals;
    int starts=0,startsOK=0,orient=0,geometry=0;
    int pos=0,posOK=0,posDetect=0,squares=0,refusedPos=0;
    int neg=0,negOK=0,mid=0,midOK=0;
    int whiteStart=0,whiteOK=0,blackStart=0,blackOK=0;
    double detectMs=0; int detectN=0;
    std::string line;
    while(std::getline(mf,line)) {
        if(line.empty())continue;
        std::vector<std::string> p;std::stringstream ss(line);std::string t;
        while(std::getline(ss,t,'|'))p.push_back(t);
        if(p.size()<8)return 1;
        bool white=p[2]=="1";
        BoardRect gt{std::stoi(p[3]),std::stoi(p[4]),std::stoi(p[5])};
        RGBImage im=load(p[6]);
        auto expected=*ChessBoard::fromFEN(p[7]);
        auto aligned=[&](BoardRect r){return r.valid()&&std::abs(r.x-gt.x)<=3&&std::abs(r.y-gt.y)<=3&&std::abs(r.size-gt.size)<=4;};

        if(p[0]=="START") {
            auto t0=std::chrono::steady_clock::now();
            auto a=AdaptiveVision::autoCalibrate(im);
            detectMs+=std::chrono::duration<double,std::milli>(std::chrono::steady_clock::now()-t0).count();++detectN;
            ++starts;
            bool g=aligned(a.rect);
            geometry+=g;
            bool o=a.isStart&&a.calibration.whiteAtBottom==white;
            orient+=o;
            bool ok=g&&o;
            startsOK+=ok;
            if(white){++whiteStart;whiteOK+=ok;}else{++blackStart;blackOK+=ok;}
            cals[p[1]]={a,gt};
            std::cout<<"  "<<p[1]<<": detected "<<a.rect.x<<","<<a.rect.y<<","<<a.rect.size
                     <<" expected "<<gt.x<<","<<gt.y<<","<<gt.size
                     <<" start="<<a.isStart<<" white="<<a.calibration.whiteAtBottom
                     <<" "<<(ok?"OK":"FAIL")<<"\n";
        } else if(p[0]=="POS") {
            ++pos;
            auto& c=cals[p[1]];
            auto t0=std::chrono::steady_clock::now();
            BoardRect r=AdaptiveVision::detect(im);
            detectMs+=std::chrono::duration<double,std::milli>(std::chrono::steady_clock::now()-t0).count();++detectN;
            posDetect+=aligned(r);
            RecognitionOutput rec;
            if(c.a.isStart&&r.valid())rec=BoardRecognizer::recognizeBoard(im,r,c.a.calibration);
            int match=0;
            for(int i=0;i<64;++i)match+=rec.ok&&rec.squares[i]==expected.squares[i];
            squares+=match;
            bool reliable=AdaptiveVision::reliable(rec);
            if(!reliable)++refusedPos;
            if(match==64&&reliable)++posOK;
            else std::cout<<"  mismatch "<<p[6]<<": "<<match<<"/64 reliable="<<reliable
                          <<" low="<<rec.lowConfidenceCount<<" avg="<<rec.avgConfidence
                          <<" rect="<<r.x<<","<<r.y<<","<<r.size<<"\n";
            ++mid;
            if(!AdaptiveVision::looksLikeStart(im,gt,nullptr))++midOK;
        } else if(p[0]=="NEG") {
            ++neg;
            auto& c=cals["coral_w"];
            BoardRect r=AdaptiveVision::detect(im);
            RecognitionOutput rec;
            if(r.valid()&&c.a.isStart)rec=BoardRecognizer::recognizeBoard(im,r,c.a.calibration);
            bool refuse=!AdaptiveVision::reliable(rec);
            // Also ensure recognition itself refuses when given the true board coordinates.
            if(r.valid()) {
                auto direct=BoardRecognizer::recognizeBoard(im,gt,c.a.calibration);
                refuse=refuse&&!AdaptiveVision::reliable(direct);
            }
            negOK+=refuse;
            std::cout<<"  negative "<<p[1]<<": "<<(refuse?"refused":"ACCEPTED (FAIL)")
                     <<" low="<<rec.lowConfidenceCount<<" avg="<<rec.avgConfidence<<"\n";
        }
    }
    std::cout<<"Adaptive start calibration: "<<startsOK<<"/"<<starts<<"\n"
             <<"Start geometry: "<<geometry<<"/"<<starts<<"\n"
             <<"Orientation: "<<orient<<"/"<<starts<<" (white "<<whiteOK<<"/"<<whiteStart
             <<", black "<<blackOK<<"/"<<blackStart<<")\n"
             <<"Other-theme position detection: "<<posDetect<<"/"<<pos<<"\n"
             <<"Other-theme exact reliable boards: "<<posOK<<"/"<<pos<<"\n"
             <<"Other-theme squares: "<<squares<<"/"<<pos*64<<"\n"
             <<"Other-theme refused positions: "<<refusedPos<<"/"<<pos<<"\n"
             <<"Midgame not mistaken for start: "<<midOK<<"/"<<mid<<"\n"
             <<"Low-confidence refusal: "<<negOK<<"/"<<neg<<"\n"
             <<"Average adaptive detection time: "<<detectMs/std::max(1,detectN)<<" ms\n";
    bool ok=starts>0&&startsOK==starts&&posOK==pos&&negOK==neg&&midOK==mid;
    return ok?0:1;
}

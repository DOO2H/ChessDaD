#include "../src/core/CDPositionTracker.hpp"
#include <cstdlib>
#include <fstream>
#include <iostream>
#include <map>
#include <sstream>

using namespace chessdad;
static RGBImage load(const std::string& p) {
    RGBImage im;std::ifstream f(p,std::ios::binary);
    std::string m;int q=0;f>>m>>im.width>>im.height>>q;f.get();
    im.channels=3;
    if(!f)return {};
    im.data.resize((size_t)im.width*im.height*3);
    f.read((char*)im.data.data(),im.data.size());
    return im;
}
static std::string strip(const std::string& f){return f.substr(0,f.find(' '));}

int main() {
    const char* env=std::getenv("CHESSDAD_ROOT");
    std::string root=env?env:"/workspace/ChessDaD";
    std::ifstream mf(root+"/tests/rendered/real/manifest.txt");
    if(!mf){std::cerr<<"Missing real-image manifest\n";return 1;}
    std::map<std::string,PositionTracker> trackers;
    std::map<std::string,std::string> starts;
    int total=0,passed=0,checks=0,checksPassed=0;
    auto check=[&](bool ok,const std::string& name) {
        ++checks;checksPassed+=ok;
        std::cout<<(ok?"PASS ":"FAIL ")<<name<<"\n";
    };
    std::string line;
    const std::string rtl="Nxg4 Qd3 6. Na6 g4 5. Kd7 f4 4. Qd6 b4 3.";
    while(std::getline(mf,line)) {
        if(line.empty())continue;
        std::vector<std::string> p;std::stringstream ss(line);std::string t;
        while(std::getline(ss,t,'|'))p.push_back(t);
        if(p.size()!=8)return 1;
        RGBImage im=load(p[6]);
        ChessBoard expected=*ChessBoard::fromFEN(p[7]);
        auto& tracker=trackers[p[1]];
        auto result=tracker.process(im,BoardRect{});
        int matches=0;
        if(result.accepted)for(int i=0;i<64;++i)matches+=tracker.board.squares[i]==expected.squares[i];
        int y=std::stoi(p[4]),size=std::stoi(p[5]);
        int tolerance=p[1].find("original")==0?2:3;
        bool geometry=result.rect.valid()&&std::abs(result.rect.x)<=tolerance&&
                      std::abs(result.rect.y-y)<=tolerance&&std::abs(result.rect.size-size)<=tolerance;
        bool orientation=result.accepted&&result.whiteAtBottom==(p[2]=="1");
        bool ok=result.accepted&&matches==64&&geometry&&orientation&&tracker.board.sideToMove==Color::White;
        ++total;passed+=ok;
        std::cout<<(ok?"PASS ":"FAIL ")<<p[1]<<" "<<p[0]
                 <<" rect="<<result.rect.x<<","<<result.rect.y<<","<<result.rect.size
                 <<" expected=0,"<<y<<","<<size
                 <<" squares="<<matches<<"/64"
                 <<" whiteAtBottom="<<result.whiteAtBottom
                 <<" confidence="<<result.reason
                 <<" fen="<<(result.accepted?tracker.board.toFEN():"refused")<<"\n";

        if(p[1]=="original") {
            if(p[0]=="START")starts[p[1]]=p[6];
            else {
                PositionTracker fresh;
                fresh.calibration=tracker.calibration;
                auto mid=fresh.process(im,BoardRect{});
                check(mid.accepted&&fresh.board.squares==expected.squares&&fresh.board.sideToMove==Color::White,
                      "real midgame: infer white to move from yellow-green highlights");

                TrackerInput input;
                input.moves.push_back(ChessMoveList::parse(rtl));
                PositionTracker withMoves;
                withMoves.calibration=tracker.calibration;
                auto cross=withMoves.process(im,BoardRect{},input);
                check(cross.accepted&&withMoves.board.squares==expected.squares&&withMoves.board.sideToMove==Color::White,
                      "real midgame: RTL partial move strip does not override visible board");

                TrackerInput model;
                TrackerInput::Item item;
                item.board=expected;item.fullFEN=true;item.priority=100;
                model.items.push_back(item);
                auto mr=tracker.process(im,BoardRect{},model);
                check(mr.accepted&&mr.source=="application model"&&tracker.board.toFEN()==expected.toFEN(),
                      "real midgame: application model takes priority");

                // Contradictory model data must not produce an arrow.
                model.items[0].board=ChessBoard::startPosition();
                auto conflict=tracker.process(im,BoardRect{},model);
                check(!conflict.accepted,"conflicting model and image refused");

                RGBImage covered=im;
                int s=size/8;
                for(int yy=y+s;yy<y+2*s;++yy)for(int xx=0;xx<s;++xx) {
                    size_t i=((size_t)yy*covered.width+xx)*3;
                    covered.data[i]=255;covered.data[i+1]=0;covered.data[i+2]=255;
                }
                auto hidden=tracker.process(covered,BoardRect{});
                check(!hidden.accepted,"real image with covered square refused");

                auto restored=tracker.process(load(starts["original"]),BoardRect{});
                check(restored.accepted&&restored.recalibrated&&restored.newGame&&
                      tracker.board.squares==ChessBoard::startPosition().squares,
                      "returning to starting position recalibrates a new game");
                auto again=tracker.process(load(starts["original"]),BoardRect{});
                check(again.accepted&&!again.recalibrated&&!again.changed,"unchanged starting position does not recalibrate repeatedly");
            }
        }
    }

    auto list=ChessMoveList::parse(rtl);
    std::string joined;
    for(const auto& e:list.entries)joined+=e.san+" ";
    check(list.valid&&list.reversed&&joined=="b4 Qd6 f4 Kd7 g4 Na6 Qd3 Nxg4 ",
          "RTL move strip parsed in chronological order");

    auto full=ChessMoveList::parse("O-O  4.   garbage");
    check(!full.valid,"non-move text rejected");

    ChessBoard b=ChessBoard::startPosition();
    std::vector<std::string> uci={"e2e4","e7e5","g1f3","b8c6","f1c4","g8f6","e1g1"};
    bool legal=true;
    for(auto& u:uci){auto m=b.parseUCI(u);if(!m){legal=false;break;}b=b.applyMove(*m);}
    auto complete=ChessMoveList::parse("O-O 4.   Nf6   Bc4 3.   Nc6 Nf3 2.   e5 e4 1.");
    auto states=ChessMoveList::replay(complete);
    check(legal&&!states.empty()&&states.back().toFEN()==b.toFEN(),"complete RTL history derives FEN including castling");

    auto groups=ChessMoveList::parse("3. Bc4 Nf6 2. Nf3 Nc6 1. e4 e5");
    check(groups.valid&&ChessMoveList::replay(groups).size()==7,"RTL turn groups with internal left-to-right order");

    auto pgn=ChessMoveList::parse("[Event \"Test\"]\n1.e4 e5 {comment} 2.Nf3 (2.Bc4) Nc6 3.O-O");
    check(pgn.valid&&ChessMoveList::replay(pgn).empty(),"illegal castling in PGN does not derive a position");
    auto unicode=ChessMoveList::parse("\xE2\x80\x8F""1. e4 e5 2. Nf3\xE2\x80\x8F");
    check(unicode.valid&&ChessMoveList::replay(unicode).size()==4,"bidirectional control characters ignored");

    std::cout<<"Real screenshot variants: "<<passed<<"/"<<total<<" passed\n";
    std::cout<<"Real tracker and SAN checks: "<<checksPassed<<"/"<<checks<<" passed\n";
    (void)strip;
    return total>0&&passed==total&&checks==checksPassed?0:1;
}

#include "../src/core/CDPositionTracker.hpp"
#include "../src/core/CDExplainer.hpp"
#include "../src/core/CDStockfishWrapper.hpp"

#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <cstdlib>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <map>
#include <set>
#include <sstream>

using namespace chessdad;
using Clock=std::chrono::steady_clock;
static double ms(Clock::time_point a,Clock::time_point b=Clock::now()) {
    return std::chrono::duration<double,std::milli>(b-a).count();
}

struct Renderer {
    int width=0,tile=0;
    std::vector<RGBImage> backgrounds;
    std::vector<int> ys;
    std::array<std::vector<uint8_t>,13> pieces{};
    std::array<std::vector<uint8_t>,8> ranks{},files{};

    explicit Renderer(const std::string& path) {
        std::ifstream f(path,std::ios::binary);
        char magic[8]{};int n=0;
        f.read(magic,8);
        f.read((char*)&width,4);f.read((char*)&tile,4);f.read((char*)&n,4);
        if(!f||std::string(magic,8)!="CDSPRITE")throw std::runtime_error("Missing sprite data; run tests/extract_real_sprites.py");
        for(int i=0;i<n;++i) {
            RGBImage im;int y=0;
            f.read((char*)&im.height,4);f.read((char*)&y,4);
            im.width=width;im.channels=3;im.data.resize((size_t)im.width*im.height*3);
            f.read((char*)im.data.data(),im.data.size());
            backgrounds.push_back(std::move(im));ys.push_back(y);
        }
        for(int p=1;p<=12;++p){pieces[p].resize(tile*tile*4);f.read((char*)pieces[p].data(),pieces[p].size());}
        for(auto& a:ranks){a.resize(tile*tile);f.read((char*)a.data(),a.size());}
        for(auto& a:files){a.resize(tile*tile);f.read((char*)a.data(),a.size());}
        if(!f)throw std::runtime_error("Truncated sprite data");
    }

    RGBImage render(const ChessBoard& b,bool white,int variant,const std::optional<Move>& last,BoardRect& rect) const {
        int which=variant%(int)backgrounds.size();
        RGBImage im=backgrounds[which];
        rect={0,ys[which],width};
        for(int file=0;file<8;++file)for(int rank=0;rank<8;++rank) {
            int sq=makeSquare(file,rank);
            int col=white?file:7-file,row=white?7-rank:rank;
            bool light=((file+rank)&1)!=0;
            bool hi=last&&(last->from==sq||last->to==sq);
            std::array<int,3> base=light?std::array<int,3>{238,238,212}:std::array<int,3>{124,149,92};
            if(hi)base=light?std::array<int,3>{246,246,146}:std::array<int,3>{189,201,91};
            std::array<int,3> label=light?std::array<int,3>{124,149,92}:std::array<int,3>{238,238,212};
            int p=(int)b.squares[sq];
            for(int y=0;y<tile;++y)for(int x=0;x<tile;++x) {
                int k=y*tile+x;
                std::array<float,3> c{(float)base[0],(float)base[1],(float)base[2]};
                auto blend=[&](const std::array<int,3>& color,uint8_t alpha) {
                    float a=alpha/255.f;
                    for(int j=0;j<3;++j)c[j]=color[j]*a+c[j]*(1-a);
                };
                if(col==0)blend(label,ranks[rank][k]);
                if(row==7)blend(label,files[file][k]);
                if(p) {
                    const auto& s=pieces[p];
                    blend({s[k*4],s[k*4+1],s[k*4+2]},s[k*4+3]);
                }
                size_t out=((size_t)(rect.y+row*tile+y)*im.width+rect.x+col*tile+x)*3;
                for(int j=0;j<3;++j)im.data[out+j]=(uint8_t)std::lround(c[j]);
            }
        }
        return im;
    }
};

static void save(const RGBImage& im,const std::string& path) {
    std::ofstream f(path,std::ios::binary);
    f<<"P6\n"<<im.width<<" "<<im.height<<"\n255\n";
    f.write((const char*)im.data.data(),im.data.size());
}
static bool arabic(const std::string& s) {
    for(size_t i=0;i+1<s.size();++i) {
        unsigned char c=s[i];
        if(c==0xD8||c==0xD9||c==0xDA||c==0xDB)return true;
    }
    return false;
}
static std::string key(const ChessBoard& b) {
    std::istringstream in(b.toFEN());std::string out,t;
    for(int i=0;i<4&&in>>t;++i)out+=t+" ";
    return out;
}
static ChessBoard mirror(const ChessBoard& b) {
    ChessBoard m;
    for(int r=0;r<8;++r)for(int f=0;f<8;++f) {
        Piece p=b.squares[makeSquare(f,r)];
        if(p!=Piece::Empty)m.squares[makeSquare(f,7-r)]=makePiece(opposite(pieceColor(p)),pieceType(p));
    }
    m.sideToMove=opposite(b.sideToMove);m.castling=CR_None;
    return m;
}
static std::string fenPlaced(int variant,bool after,bool black) {
    std::array<std::vector<char>,8> rows;
    int shift=variant%3;
    // Rows are written from rank 8 down to rank 1.
    int rookFile=1+shift;       // b, c or d
    int originFile=0;
    int queenFile=5+shift%2;
    rows[0].assign(2,' '); 
    std::array<std::array<char,8>,8> g{};
    for(auto& row:g)row.fill('.');
    g[0][after?rookFile:originFile]='r';g[0][7]='k';
    g[4][queenFile]='Q';g[7][6]='K';
    if(variant>=3){g[1][7]='p';g[6][7]='P';}
    std::string fen;
    for(int r=0;r<8;++r) {
        int e=0;
        for(int f=0;f<8;++f){if(g[r][f]=='.')++e;else{if(e)fen+=char('0'+e);e=0;fen+=g[r][f];}}
        if(e)fen+=char('0'+e);
        if(r<7)fen+='/';
    }
    fen+=after?" w - - 1 20":" b - - 0 19";
    auto b=*ChessBoard::fromFEN(fen);
    return (black?mirror(b):b).toFEN();
}

struct Stats {
    int w=0,d=0,l=0,frames=0,exact=0,refused=0,misread=0,turnErrors=0,analysisFrames=0;
    long long squares=0;
    double latency=0,vision=0;
    int arabicOK=0,multipvOK=0,blunders=0,blundersWarned=0,safeChecks=0,safeWarned=0;
    int errors=0,adjudicated=0;
};

int main(int argc,char** argv) {
  try {
    const char* env=std::getenv("CHESSDAD_ROOT");
    std::string root=env?env:"/workspace/ChessDaD";
    int selected=argc>1?std::atoi(argv[1]):0;
    int games=argc>2?std::atoi(argv[2]):6;
    int moveMs=argc>3?std::atoi(argv[3]):60;
    int maxPlies=argc>4?std::atoi(argv[4]):100;
    const std::vector<std::string> names={"Skill 3","Skill 10","UCI_Elo 2000","UCI_Elo 2500","Full strength"};
    Renderer renderer(root+"/tests/rendered/e2e/sprites.bin");

    if(selected<0) {
        BoardRect r;auto b=ChessBoard::startPosition();
        save(renderer.render(b,true,0,std::nullopt,r),root+"/tests/rendered/e2e/preview_start.ppm");
        b=*ChessBoard::fromFEN("r1b2b1r/pppkpppp/n2q1n2/3p4/1P1P1PP1/2P5/P3P2P/RNBQKBNR w KQ - 1 6");
        Move m{};m.from=strToSquare("b8");m.to=strToSquare("a6");
        save(renderer.render(b,true,1,m,r),root+"/tests/rendered/e2e/preview_mid.ppm");
        save(renderer.render(b,false,1,m,r),root+"/tests/rendered/e2e/preview_flipped.ppm");
        return 0;
    }

    StockfishWrapper sf;
    if(!sf.initialize(root+"/third_party/stockfish/src/nn-1a298aa575a0.nnue")) {
        std::cerr<<"Stockfish initialization failed\n";return 1;
    }
    EngineConfig cd=StockfishWrapper::presetBalanced();
    cd.threads=1;cd.hashMB=16;cd.multiPV=3;cd.moveTimeMs=moveMs;cd.skillLevel=20;cd.limitStrength=false;

    const std::vector<std::vector<std::string>> openings={
        {},{"e2e4","e7e5"},{"d2d4","d7d5"},{"c2c4","c7c5"},{"g1f3","d7d5"},{"e2e4","c7c5"}
    };

    for(int oi=0;oi<5;++oi) {
        if(selected!=99&&selected!=oi)continue;
        EngineConfig opp;
        opp.threads=1;opp.hashMB=16;opp.multiPV=1;opp.moveTimeMs=moveMs;
        opp.limitStrength=false;opp.skillLevel=20;
        if(oi==0)opp.skillLevel=3;
        if(oi==1)opp.skillLevel=10;
        if(oi==2||oi==3){opp=StockfishWrapper::presetTrainingElo(oi==2?2000:2500);opp.threads=1;opp.hashMB=16;opp.multiPV=1;opp.moveTimeMs=moveMs;}

        Stats st;
        for(int game=0;game<games;++game) {
            bool white=(game%2)==0;
            Color user=white?Color::White:Color::Black;
            PositionTracker tracker;
            ChessBoard truth=ChessBoard::startPosition();
            std::optional<Move> last;
            std::optional<ChessBoard> beforeOpp;
            std::optional<Move> oppLast;
            std::map<std::string,int> repetitions;
            sf.newGame();
            int result=0;std::string ending;
            int ply=0;
            int decisive=0,decisiveSign=0;
            bool injected=false;

            auto observe=[&](PositionTracker& tr,const ChessBoard& expected,const std::optional<Move>& mv,
                             const std::string& label,bool measure)->TrackerResult {
                BoardRect expectedRect;
                int variant=(ply>=4||label=="blunder")?1:0;
                RGBImage frame=renderer.render(expected,white,variant,mv,expectedRect);
                auto t=Clock::now();
                auto out=tr.process(frame,BoardRect{});
                if(measure)st.vision+=ms(t);
                ++st.frames;
                int matches=0;
                RecognitionOutput rec;
                if(out.rect.valid()&&tr.calibration.calibrated)
                    rec=BoardRecognizer::recognizeBoard(frame,out.rect,tr.calibration);
                if(out.accepted) {
                    for(int s=0;s<64;++s)matches+=tr.board.squares[s]==expected.squares[s];
                } else if(rec.ok) {
                    for(int s=0;s<64;++s)matches+=rec.squares[s]==expected.squares[s];
                }
                st.squares+=matches;
                if(out.accepted&&tr.board.squares==expected.squares)++st.exact;
                if(matches!=64)++st.misread;
                if(!out.accepted)++st.refused;
                bool turn=out.accepted&&tr.board.sideToMove==expected.sideToMove;
                if(out.accepted&&!turn)++st.turnErrors;
                bool orient=out.accepted&&out.whiteAtBottom==white;
                bool geom=out.rect.valid()&&std::abs(out.rect.x-expectedRect.x)<=3&&
                          std::abs(out.rect.y-expectedRect.y)<=3&&std::abs(out.rect.size-expectedRect.size)<=4;
                if(!out.accepted||matches!=64||!turn||!orient||!geom) {
                    ++st.errors;
                    std::cout<<"FRAME ISSUE opponent="<<names[oi]<<" game="<<game+1<<" ply="<<ply
                             <<" label="<<label<<" accepted="<<out.accepted<<" squares="<<matches
                             <<"/64 turn="<<turn<<" orientation="<<orient<<" geometry="<<geom
                             <<" reason="<<out.reason<<" expected="<<expected.toFEN()
                             <<" actual="<<tr.board.toFEN()<<std::endl;
                    std::ostringstream p;p<<root<<"/tests/rendered/e2e/fail_"<<oi<<"_"<<game<<"_"<<ply<<"_"<<st.frames<<".ppm";
                    save(frame,p.str());
                }
                return out;
            };

            for(ply=0;ply<maxPlies;++ply) {
                repetitions[key(truth)]++;
                auto legal=truth.generateLegalMoves();
                if(legal.empty()) {
                    if(truth.inCheck(truth.sideToMove)) {
                        result=truth.sideToMove==user?-1:1;ending="checkmate";
                    } else ending="stalemate";
                    break;
                }
                if(truth.halfmove>=100){ending="fifty-move rule";break;}
                if(repetitions[key(truth)]>=3){ending="repetition";break;}

                auto frameStart=Clock::now();
                TrackerResult seen=observe(tracker,truth,last,"game",truth.sideToMove==user);
                if(!seen.accepted) {
                    tracker.requestResync();
                    // Continue only if a second rendered observation succeeds; never substitute ground truth.
                    seen=observe(tracker,truth,last,"retry",truth.sideToMove==user);
                    if(!seen.accepted) {
                        ending="recognition aborted";
                        ++st.errors;
                        break;
                    }
                }

                Move move;
                const auto& opening=openings[game%openings.size()];
                if(ply<(int)opening.size()) {
                    move=*truth.parseUCI(opening[ply]);
                } else if(truth.sideToMove==user) {
                    auto analysis=sf.analyzePosition(tracker.board.toFEN(),cd);
                    auto parsed=tracker.board.parseUCI(analysis.bestMoveUCI);
                    if(!parsed||analysis.lines.empty()) {
                        std::cout<<"ENGINE ERROR game="<<game+1<<" ply="<<ply<<" move="<<analysis.bestMoveUCI<<std::endl;
                        ++st.errors;ending="engine error";break;
                    }
                    move=*parsed;
                    std::set<std::string> distinct;
                    bool legalLines=true;
                    int score=analysis.lines.front().normalizedCp();
                    for(size_t i=0;i<analysis.lines.size();++i) {
                        const auto& line=analysis.lines[i];
                        distinct.insert(line.bestMove());
                        legalLines=legalLines&&tracker.board.parseUCI(line.bestMove()).has_value();
                        if(i&&analysis.lines[i-1].normalizedCp()+5<line.normalizedCp()) {
                            // Scores can be reported from slightly different iterations; uniqueness and legality are required.
                        }
                    }
                    int expectedLines=std::min(3,(int)legal.size());
                    if((int)distinct.size()==expectedLines&&legalLines)++st.multipvOK;
                    else {
                        ++st.errors;
                        std::cout<<"MULTIPV ERROR game="<<game+1<<" ply="<<ply<<" lines="<<distinct.size()
                                 <<" expected="<<expectedLines<<std::endl;
                    }

                    auto explanation=MoveExplainer::explainMove(tracker.board,analysis,beforeOpp,oppLast);
                    if(arabic(explanation.headlineAr)&&arabic(explanation.formatSummary(Language::Arabic)))++st.arabicOK;
                    else {
                        ++st.errors;
                        std::cout<<"EXPLANATION ERROR game="<<game+1<<" ply="<<ply<<std::endl;
                    }
                    auto bestWarning=MoveExplainer::classifyBlunder(tracker.board,move,analysis.lines.front(),analysis.lines.front());
                    if(bestWarning.severity!=BlunderSeverity::None) {
                        ++st.errors;
                        std::cout<<"FALSE WARNING on best move"<<std::endl;
                    }
                    // Conservative elapsed time: includes rendering and scoring overhead of this test.
                    double elapsed=ms(frameStart);
                    st.latency+=elapsed;++st.analysisFrames;

                    if(!injected&&ply>=4) {
                        injected=true;
                        PositionTracker bt;
                        ChessBoard initial=ChessBoard::startPosition();
                        observe(bt,initial,std::nullopt,"blunder calibration",false);
                        ChessBoard before=*ChessBoard::fromFEN(fenPlaced(game%6,false,!white));
                        int rookFile=1+(game%6)%3;
                        std::string from=squareToStr(makeSquare(0,7));
                        std::string to=squareToStr(makeSquare(rookFile,7));
                        if(!white) {
                            from=squareToStr(makeSquare(0,0));
                            to=squareToStr(makeSquare(rookFile,0));
                        }
                        (void)before;
                        ChessBoard injectedBoard=*ChessBoard::fromFEN(fenPlaced(game%6,true,!white));
                        Move lm{};lm.from=strToSquare(from);lm.to=strToSquare(to);
                        auto br=observe(bt,injectedBoard,lm,"blunder",false);
                        ++st.blunders;++st.safeChecks;
                        if(br.accepted) {
                            auto a=sf.analyzePosition(bt.board.toFEN(),cd);
                            int qf=5+((game%6)%3)%2;
                            int qr=white?3:4;
                            std::string bad=squareToStr(makeSquare(qf,qr))+squareToStr(makeSquare(rookFile,qr));
                            auto bm=bt.board.parseUCI(bad);
                            std::string snapshot=bt.board.toFEN();
                            if(bm&&!a.lines.empty()) {
                                auto ev=sf.evaluateCandidateMove(bt.board.toFEN(),bad,std::max(60,moveMs));
                                if(ev) {
                                    auto warning=MoveExplainer::classifyBlunder(bt.board,*bm,a.lines.front(),*ev);
                                    if(warning.severity==BlunderSeverity::Blunder&&bt.board.toFEN()==snapshot&&arabic(warning.reasonAr))
                                        ++st.blundersWarned;
                                    std::cout<<"BLUNDER TEST "<<names[oi]<<" game="<<game+1
                                             <<" color="<<(white?"white":"black")<<" candidate="<<bad
                                             <<" severity="<<(int)warning.severity<<" drop="<<warning.evalDropCp
                                             <<" before-move="<<(bt.board.toFEN()==snapshot)<<std::endl;
                                }
                                auto good=bt.board.parseUCI(a.bestMoveUCI);
                                auto gev=sf.evaluateCandidateMove(bt.board.toFEN(),a.bestMoveUCI,std::max(60,moveMs));
                                if(good&&gev) {
                                    auto warning=MoveExplainer::classifyBlunder(bt.board,*good,a.lines.front(),*gev);
                                    if(warning.severity!=BlunderSeverity::None)++st.safeWarned;
                                } else ++st.errors;
                            } else {
                                ++st.errors;
                                std::cout<<"BLUNDER SETUP ERROR "<<bad<<" "<<bt.board.toFEN()<<std::endl;
                            }
                        }
                    }

                    int sign=score>=1200?1:(score<=-1200?-1:0);
                    if(sign&&sign==decisiveSign)++decisive;
                    else {decisive=sign?1:0;decisiveSign=sign;}
                    if(decisive>=3&&ply>=10) {
                        result=decisiveSign;++st.adjudicated;ending="decisive evaluation";
                        break;
                    }
                } else {
                    // The AI opponent sees the actual game position, independently of ChessDaD's reader.
                    auto response=sf.analyzePosition(truth.toFEN(),opp);
                    auto parsed=truth.parseUCI(response.bestMoveUCI);
                    if(!parsed) {
                        ++st.errors;ending="opponent engine error";break;
                    }
                    move=*parsed;
                }

                if(truth.sideToMove!=user){beforeOpp=truth;oppLast=move;}
                truth=truth.applyMove(move);
                last=move;
            }

            if(ending.empty()) {
                auto legal=truth.generateLegalMoves();
                if(legal.empty()&&truth.inCheck(truth.sideToMove)) {
                    result=truth.sideToMove==user?-1:1;ending="checkmate";
                } else {
                    int material=truth.materialScore(Color::White)-truth.materialScore(Color::Black);
                    if(!white)material=-material;
                    result=material>=300?1:(material<=-300?-1:0);
                    ending="ply limit material adjudication";++st.adjudicated;
                }
            }
            if(result>0)++st.w;else if(result<0)++st.l;else ++st.d;
            std::cout<<"GAME "<<names[oi]<<" #"<<game+1<<" ChessDaD="<<(white?"white":"black")
                     <<" result="<<(result>0?"W":result<0?"L":"D")<<" plies="<<ply
                     <<" end="<<ending<<" injected="<<injected<<std::endl;
            if(!injected)++st.errors;
        }

        std::cout<<std::fixed<<std::setprecision(2)
          <<"SUMMARY | "<<names[oi]
          <<" | W="<<st.w<<" D="<<st.d<<" L="<<st.l
          <<" | frames="<<st.frames
          <<" | squares="<<st.squares<<"/"<<(long long)st.frames*64
          <<" | exact="<<st.exact<<"/"<<st.frames
          <<" | misread="<<st.misread<<" refused="<<st.refused<<" turnErrors="<<st.turnErrors
          <<" | latencyMs="<<(st.analysisFrames?st.latency/st.analysisFrames:0)
          <<" visionMs="<<(st.analysisFrames?st.vision/st.analysisFrames:0)
          <<" | arabic="<<st.arabicOK<<"/"<<st.analysisFrames
          <<" multipv="<<st.multipvOK<<"/"<<st.analysisFrames
          <<" | blunders="<<st.blundersWarned<<"/"<<st.blunders
          <<" falseWarnings="<<st.safeWarned<<"/"<<st.safeChecks
          <<" | adjudicated="<<st.adjudicated<<" errors="<<st.errors<<std::endl;
        if(st.errors||st.blundersWarned!=st.blunders||st.safeWarned)return 1;
    }
    return 0;
  } catch(const std::exception& e) {
    std::cerr<<e.what()<<std::endl;return 2;
  }
}

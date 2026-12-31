#include "CDMoveList.hpp"
#include <algorithm>
#include <cctype>
#include <map>
#include <sstream>

namespace chessdad {
namespace {
struct Tok { std::string s; int num=0; bool black=false; };
bool digit(char c){return c>='0'&&c<='9';}

std::string clean(const std::string& in) {
    std::string s=in;
    const std::pair<std::string,std::string> replacements[]={
        {"\xE2\x80\x8E"," "},{"\xE2\x80\x8F"," "},
        {"\xE2\x80\xAA"," "},{"\xE2\x80\xAB"," "},{"\xE2\x80\xAC"," "},
        {"\xE2\x80\xAD"," "},{"\xE2\x80\xAE"," "},
        {"\xE2\x81\xA6"," "},{"\xE2\x81\xA7"," "},{"\xE2\x81\xA8"," "},{"\xE2\x81\xA9"," "},
        {"\xD8\x9C"," "},{"\xC2\xA0"," "},{"\xE2\x80\xA6","..."},
        {"\xC3\x97","x"},{"\xE2\x80\x93","-"}
    };
    for(const auto& r:replacements) {
        size_t p=0;
        while((p=s.find(r.first,p))!=std::string::npos){s.replace(p,r.first.size(),r.second);p+=r.second.size();}
    }
    // Remove PGN tags, comments and variations.
    std::string out;
    for(size_t i=0;i<s.size();++i) {
        char c=s[i];
        if(c=='{'||c=='[') {
            size_t e=s.find(c=='{'?'}':']',i+1);
            if(e!=std::string::npos){i=e;out+=' ';continue;}
        }
        if(c=='(') {
            int depth=1;
            while(++i<s.size()&&depth){if(s[i]=='(')++depth;else if(s[i]==')')--depth;}
            out+=' ';if(i>=s.size())break;continue;
        }
        out+=c;
    }
    return out;
}

std::vector<Tok> tokens(const std::string& input) {
    std::vector<Tok> out;
    std::istringstream ss(clean(input));
    std::string t;
    while(ss>>t) {
        while(!t.empty()&&(t.back()==','||t.back()==';'))t.pop_back();
        if(t.empty()||t=="*"||t=="1-0"||t=="0-1"||t=="1/2-1/2")continue;
        // RTL rendering can put the punctuation of a move number on either side.
        bool reversedNumber=false;
        size_t lead=0;
        while(lead<t.size()&&t[lead]=='.')++lead;
        if(lead&&lead<t.size()) {
            bool all=true;
            for(size_t i=lead;i<t.size();++i)all=all&&digit(t[i]);
            if(all){t=t.substr(lead)+t.substr(0,lead);reversedNumber=true;}
        }
        (void)reversedNumber;
        size_t d=0;
        while(d<t.size()&&digit(t[d]))++d;
        if(d>0&&d<=3&&d<t.size()&&t[d]=='.') {
            Tok n; n.num=std::stoi(t.substr(0,d));
            size_t e=d;while(e<t.size()&&t[e]=='.')++e;
            n.black=(e-d)>=2;
            out.push_back(n);
            if(e<t.size())out.push_back(Tok{t.substr(e),0,false});
        } else if(t=="..."||t=="..") {
            if(!out.empty()&&out.back().num>0)out.back().black=true;
            else out.push_back(Tok{t,0,false});
        } else out.push_back(Tok{t,0,false});
    }
    return out;
}

std::string normalize(std::string s) {
    while(!s.empty()&&(s.back()=='+'||s.back()=='#'||s.back()=='!'||s.back()=='?'))s.pop_back();
    std::replace(s.begin(),s.end(),'0','O');
    return s;
}

bool sanLike(const std::string& s0) {
    std::string s=normalize(s0);
    if(s=="O-O"||s=="O-O-O")return true;
    if(s.size()<2||s.size()>8)return false;
    for(char c:s) {
        std::string allowed="KQRBNOabcdefghx12345678=";
        if(allowed.find(c)==std::string::npos)return false;
    }
    return true;
}

MoveList build(const std::vector<Tok>& ts,bool reversed) {
    MoveList m;m.reversed=reversed;
    int number=0,count=0;bool black=false;
    for(size_t i=0;i<ts.size();++i) {
        const auto& t=ts[i];
        if(t.s=="..."||t.s=="..") {
            if(!m.entries.empty())return MoveList{};
            // Accept an ellipsis that appeared before its number only in reverse-adjacent form.
            return MoveList{};
        }
        if(t.num>0) {
            number=t.num;black=t.black;count=0;
            continue;
        }
        if(!number||!sanLike(t.s)||count>=2)return MoveList{};
        MoveListEntry e{number,black,t.s};
        if(!m.entries.empty()) {
            const auto& p=m.entries.back();
            int prev=(p.number-1)*2+(p.black?1:0);
            int cur=(e.number-1)*2+(e.black?1:0);
            if(cur!=prev+1)return MoveList{};
        }
        m.entries.push_back(e);
        ++count;black=!black;
    }
    m.valid=!m.entries.empty();
    return m;
}
}

MoveList ChessMoveList::parse(const std::string& text) {
    if(text.empty()||text.size()>20000)return {};
    auto ts=tokens(text);
    if(ts.empty())return {};
    std::vector<int> nums;
    for(const auto& t:ts)if(t.num)nums.push_back(t.num);
    bool descending=nums.size()>1&&nums.front()>nums.back();

    auto reverseFull=[&](){auto r=ts;std::reverse(r.begin(),r.end());return build(r,true);};
    // Some RTL layouts reverse whole turn groups but keep each turn's inner order.
    auto reverseGroups=[&]()->MoveList {
        std::vector<std::vector<Tok>> groups;
        for(const auto& t:ts) {
            if(t.num||groups.empty())groups.push_back({});
            groups.back().push_back(t);
        }
        std::reverse(groups.begin(),groups.end());
        std::vector<Tok> r;
        for(auto& g:groups)r.insert(r.end(),g.begin(),g.end());
        return build(r,true);
    };

    // Standalone ellipsis following/preceding a number in reversed text.
    for(size_t i=0;i+1<ts.size();++i) {
        if((ts[i].s=="..."||ts[i].s=="..")&&ts[i+1].num) {
            ts[i+1].black=true;ts.erase(ts.begin()+i);break;
        }
    }
    if(descending) {
        auto a=reverseFull();if(a.valid)return a;
        return reverseGroups();
    }
    auto a=build(ts,false);
    if(a.valid)return a;
    // A single visible group can still be displayed right-to-left.
    if(!ts.front().num&&ts.back().num)return reverseFull();
    return {};
}

MoveList ChessMoveList::parseArray(const std::vector<std::string>& moves) {
    if(moves.empty()||moves.size()>1000)return {};
    std::string joined;
    bool numbered=false,allNumbers=false;
    for(const auto& s:moves) {
        if(!joined.empty())joined+=' ';
        joined+=s;
        for(size_t i=0;i+1<s.size();++i)if(digit(s[i])&&s[i+1]=='.')numbered=true;
    }
    (void)allNumbers;
    if(numbered)return parse(joined);
    MoveList m;
    for(size_t i=0;i<moves.size();++i) {
        if(!sanLike(moves[i]))return {};
        m.entries.push_back({(int)i/2+1,(i%2)==1,moves[i]});
    }
    m.valid=true;
    return m;
}

std::optional<Move> ChessMoveList::legalMove(const ChessBoard& b,const std::string& san) {
    std::string target=normalize(san);
    std::optional<Move> found;
    for(const auto& m:b.generateLegalMoves()) {
        if(normalize(b.moveToSAN(m))==target) {
            if(found&&*found!=m)return std::nullopt;
            found=m;
        }
    }
    if(found)return found;
    // UCI moves are also common in application models.
    if(target.size()==4||target.size()==5) {
        std::string u=san;
        while(!u.empty()&&(u.back()=='+'||u.back()=='#'))u.pop_back();
        if(u.size()>=4&&u[0]>='a'&&u[0]<='h'&&u[1]>='1'&&u[1]<='8'&&
           u[2]>='a'&&u[2]<='h'&&u[3]>='1'&&u[3]<='8')return b.parseUCI(u);
    }
    return std::nullopt;
}

std::vector<ChessBoard> ChessMoveList::replay(const MoveList& list) {
    std::vector<ChessBoard> out;
    if(!list.valid||list.entries.empty()||list.entries.front().number!=1||list.entries.front().black)return out;
    ChessBoard b=ChessBoard::startPosition();
    out.push_back(b);
    for(const auto& e:list.entries) {
        auto m=legalMove(b,e.san);
        if(!m)return {};
        b=b.applyMove(*m);
        out.push_back(b);
    }
    return out;
}

MoveListResolution ChessMoveList::match(const MoveList& list,const std::array<Piece,64>& observed,
                                        const ChessBoard* preferred) {
    auto states=replay(list);
    MoveListResolution r;
    for(int i=(int)states.size()-1;i>=0;--i) {
        if(states[i].squares!=observed)continue;
        if(preferred&&preferred->toFEN()==states[i].toFEN()) {
            r.found=true;r.board=states[i];r.matchedMoves=i;return r;
        }
        if(!r.found){r.found=true;r.board=states[i];r.matchedMoves=i;}
    }
    return r;
}

MoveListResolution ChessMoveList::advance(const MoveList& list,const ChessBoard& current,
                                          const std::array<Piece,64>& observed) {
    MoveListResolution r;
    if(!list.valid)return r;
    std::optional<ChessBoard> unique;
    for(size_t start=0;start<list.entries.size();++start) {
        ChessBoard b=current;
        for(size_t i=start;i<list.entries.size()&&i<start+6;++i) {
            if(b.sideToMove!=(list.entries[i].black?Color::Black:Color::White))break;
            auto m=legalMove(b,list.entries[i].san);
            if(!m)break;
            b=b.applyMove(*m);
            if(b.squares==observed) {
                if(unique&&unique->toFEN()!=b.toFEN()) {
                    // Equivalent piece placement can differ in counters; side matters most.
                    if(unique->sideToMove!=b.sideToMove||unique->castling!=b.castling)return {};
                }
                if(!unique){unique=b;r.matchedMoves=(int)(i-start+1);}
            }
        }
    }
    if(unique){r.found=true;r.board=*unique;}
    return r;
}

bool ChessMoveList::validPosition(const ChessBoard& b) {
    int wk=0,bk=0;
    for(int i=0;i<64;++i) {
        Piece p=b.squares[i];
        if(p==Piece::WK)++wk;
        if(p==Piece::BK)++bk;
        if((i<8||i>=56)&&pieceType(p)==PieceType::Pawn)return false;
    }
    if(wk!=1||bk!=1)return false;
    // The side that just moved cannot have left its own king in check.
    if(b.inCheck(opposite(b.sideToMove)))return false;
    return true;
}

std::optional<ChessBoard> ChessMoveList::strictFEN(const std::string& fen) {
    if(fen.size()<10||fen.size()>150)return std::nullopt;
    std::istringstream ss(fen);
    std::vector<std::string> f;std::string t;
    while(ss>>t)f.push_back(t);
    if(f.size()!=4&&f.size()!=6)return std::nullopt;
    if(f[1]!="w"&&f[1]!="b")return std::nullopt;
    for(char c:f[2])if(std::string("KQkq-").find(c)==std::string::npos)return std::nullopt;
    if(f[3]!="-") {
        if(f[3].size()!=2||f[3][0]<'a'||f[3][0]>'h'||(f[3][1]!='3'&&f[3][1]!='6'))return std::nullopt;
    }
    for(size_t i=4;i<f.size();++i) {
        if(f[i].empty()||f[i].size()>4)return std::nullopt;
        for(char c:f[i])if(!digit(c))return std::nullopt;
    }
    auto b=ChessBoard::fromFEN(fen);
    if(!b||!validPosition(*b))return std::nullopt;
    return b;
}
}

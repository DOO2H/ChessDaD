#import "../src/ios/CDModelReader.h"
#include <iostream>

@interface MockChessGame : NSObject {
    NSString *fen;
    NSNumber *turnNumber;
    BOOL isFlipped;
}
@property (nonatomic, copy) NSString *fen;
@property (nonatomic, strong) NSNumber *turnNumber;
@property (nonatomic, assign) BOOL isFlipped;
@end
@implementation MockChessGame
@synthesize fen, turnNumber, isFlipped;
@end

@interface MockBoardStore : NSObject {
    NSArray *squares;
    NSString *turn;
}
@property (nonatomic, strong) NSArray *squares;
@property (nonatomic, copy) NSString *turn;
@end
@implementation MockBoardStore
@synthesize squares, turn;
@end

@interface MockGameController : NSObject {
    id game;
    id loop;
}
@property (nonatomic, strong) id game;
@property (nonatomic, strong) id loop;
@end
@implementation MockGameController
@synthesize game, loop;
@end

@interface MockMoveHistory : NSObject {
    NSArray *moves;
}
@property (nonatomic, strong) NSArray *moves;
@end
@implementation MockMoveHistory
@synthesize moves;
@end

@interface MockIvarChess : NSObject {
@public
    NSString *_currentFEN;
}
- (void)store:(NSString *)value;
@end
@implementation MockIvarChess
- (void)store:(NSString *)value {
#if !__has_feature(objc_arc)
    [_currentFEN release];
    _currentFEN=[value copy];
#else
    _currentFEN=[value copy];
#endif
}
@end

@interface UnrelatedStore : NSObject {
    NSString *fen;
}
@property (nonatomic, copy) NSString *fen;
@end
@implementation UnrelatedStore
@synthesize fen;
@end

static int passed=0,failed=0;
static void check(bool ok,const char* name) {
    std::cout<<(ok?"PASS ":"FAIL ")<<name<<"\n";
    std::cout.flush();
    if(ok)++passed;else ++failed;
}
static NSArray *makeRows(const chessdad::ChessBoard& b,bool bottomUp=false) {
    NSMutableArray *rows=[NSMutableArray array];
    for(int i=0;i<8;++i) {
        int rank=bottomUp?i:7-i;
        NSMutableArray *row=[NSMutableArray array];
        for(int f=0;f<8;++f) {
            auto p=b.squares[rank*8+f];
            if(p==chessdad::Piece::Empty)[row addObject:[NSNull null]];
            else {
                char c[2]={chessdad::pieceToFenChar(p),0};
                [row addObject:[NSString stringWithUTF8String:c]];
            }
        }
        [rows addObject:row];
    }
    return rows;
}

int main() {
    using namespace chessdad;
    @autoreleasepool {
        const char *mid="r1b2b1r/pppkpppp/n2q1n2/3p4/1P1P1PP1/2P5/P3P2P/RNBQKBNR w KQ - 1 6";
        ChessBoard expected=*ChessBoard::fromFEN(mid);
        CDModelReader *reader=[[CDModelReader alloc] init];

        MockChessGame *game=[[MockChessGame alloc] init];
        game.fen=[NSString stringWithUTF8String:mid];
        game.isFlipped=YES;
        MockGameController *root=[[MockGameController alloc] init];
        root.game=game;
        root.loop=root;

        auto blocked=[reader readFromRoots:@[root]];
        check(blocked.candidates.empty(),"production reader refuses non-target process");

        auto r=[reader readFromRootsForTesting:@[root]];
        check(r.candidates.size()==1,"FEN discovered through nested controller with cycle");
        check(!r.candidates.empty()&&r.candidates[0].board.toFEN()==expected.toFEN(),"full FEN preserved");
        check(r.hasOrientation&&!r.whiteAtBottom,"flipped orientation property read");
        bool discovered=false;
        for(NSString *line in [reader discovered])
            if([line containsString:@"MockChessGame.fen"])discovered=true;
        check(discovered,"diagnostic discovery lists class and property");

        game.fen=@"invalid";
        r=[reader readFromRootsForTesting:@[game]];
        check(r.candidates.empty(),"invalid FEN rejected for CV fallback");

        MockBoardStore *store=[[MockBoardStore alloc] init];
        store.squares=makeRows(expected);
        r=[reader readFromRootsForTesting:@[store]];
        check(!r.candidates.empty()&&r.candidates[0].board.squares==expected.squares&&!r.candidates[0].fullFEN,"8x8 array decoded");

        store.squares=makeRows(ChessBoard::startPosition(),true);
        r=[reader readFromRootsForTesting:@[store]];
        check(!r.candidates.empty()&&r.candidates[0].board.squares==ChessBoard::startPosition().squares,"bottom-up starting array decoded");

        store.squares=@[@[@"P"]];
        r=[reader readFromRootsForTesting:@[store]];
        check(r.candidates.empty(),"malformed board array rejected");

        MockMoveHistory *history=[[MockMoveHistory alloc] init];
        history.moves=@[@"e4",@"e5",@"Nf3",@"Nc6",@"Bc4",@"Bc5"];
        r=[reader readFromRootsForTesting:@[history]];
        ChessBoard b=ChessBoard::startPosition();
        for(const char* m:{"e2e4","e7e5","g1f3","b8c6","f1c4","f8c5"})b=b.applyMove(*b.parseUCI(m));
        check(!r.candidates.empty()&&r.candidates[0].board.toFEN()==b.toFEN(),"SAN move array replayed");

        history.moves=@[@"e4",@"e5",@"Qh8"];
        r=[reader readFromRootsForTesting:@[history]];
        check(r.candidates.empty(),"illegal move history rejected");

        MockIvarChess *iv=[[MockIvarChess alloc] init];
        [iv store:[NSString stringWithUTF8String:mid]];
        r=[reader readFromRootsForTesting:@[iv]];
        check(!r.candidates.empty()&&r.candidates[0].board.toFEN()==expected.toFEN(),"FEN stored in instance variable read");

        UnrelatedStore *u=[[UnrelatedStore alloc] init];
        u.fen=[NSString stringWithUTF8String:mid];
        r=[reader readFromRootsForTesting:@[u]];
        check(r.candidates.empty(),"unrelated class name ignored");
        r=[reader readFromRootsForTesting:@[]];
        check(r.candidates.empty(),"no model returns fallback result");
    }
    std::cout<<"ObjC model reader: "<<passed<<"/"<<(passed+failed)<<" passed\n";
    return failed?1:0;
}

#import "CDModelReader.h"
#import "CDAppDiscovery.h"
#if defined(__clang__)
#pragma clang diagnostic ignored "-Warc-unsafe-retained-assign"
#endif
#include <objc/runtime.h>
#ifdef __APPLE__
#include <objc/message.h>
#endif
#include <algorithm>
#include <cctype>
#include <cstdlib>
#include <set>
#include <cstring>
#include <utility>
#ifdef __APPLE__
#include <roothide.h>
#endif

using namespace chessdad;

namespace {
std::string lower(std::string s) {
    for(char& c:s)c=(char)std::tolower((unsigned char)c);
    return s;
}
bool contains(const std::string& s,const char* part){return s.find(part)!=std::string::npos;}
std::string utf8(NSString *s){return s&&s.UTF8String?std::string(s.UTF8String):std::string();}
std::string str(const char* s){return s?std::string(s):std::string();}
std::string normalizedName(NSString *s) {
    std::string out;
    for(unsigned char c:utf8(s))if(std::isalnum(c))out.push_back((char)std::tolower(c));
    return out;
}
bool isSafeNSObjectClass(Class c) {
    if(!c)return false;
#ifdef __APPLE__
    if(class_isMetaClass(c))return false;
#endif
    Class nsObj=[NSObject class];
    for(int d=0;c&&d<64;++d,c=class_getSuperclass(c)) {
        if(c==nsObj)return true;
    }
    return false;
}
bool isSafeNSObject(id o) {
    if(!o)return false;
    Class c=object_getClass(o);
    return isSafeNSObjectClass(c);
}
bool relevant(const std::string& n0) {
    std::string n=lower(n0);
    for(const char* nonChess : {"pasteboard","keyboard","storyboard","clipboard","onboard",
                                "dashboard","cardboard","billboard","leaderboard",
                                "whiteboard","blackboard","springboard","backboard",
                                "switchboard","soundboard","sideboard","artboard"}) {
        if(contains(n,nonChess))return false;
    }
    return contains(n,"chess")||contains(n,"board")||contains(n,"fen")||contains(n,"pgn");
}
bool ownClass(Class c) {
    std::string n=str(class_getName(c));
    if(n.rfind("CD",0)==0) {
        static const char* own[]={"CDModelReader","CDController","CDOverlay","CDConfig","CDPaths","CDScopeGuard","CDBoardCapture","CDRootListController","CDAppDiscovery","CDTargetPicker"};
        for(auto p:own)if(n.rfind(p,0)==0)return true;
    }
    return false;
}
bool unsafeReflectClass(Class c) {
    if(!c)return true;
    std::string n=str(class_getName(c));
    if(n.empty())return true;
    // Never invoke arbitrary ObjC getters/ivars on Swift-mangled, Unity, Metal, AdSDK, GameKit, or system UI classes.
    if(!isSafeNSObjectClass(c))return true;
    if(contains(n,"_Tt")||contains(n,"Swift")||contains(n,"Chrome")||contains(n,"Discord"))return true;
    static const char* skip[]={
        "_Tt","__Swift","Swift.","__NSAtom","NSProxy","_NSZombie","Object",
        "Unity","MTL","EAGL","CAEAGL","CAMetal",
        "GAD","FBSDK","FIR","GUL","APM","SK","GK","AV","WK","UI","NS","CA","CF","OS_",
        "CRW","Chrome","Brave","Web","Browser","Tab","SF","MOZ","FxiOS","GURL","BVC","Omnibox",
        "DCD","DCG","DCN","Discord","RCT","RNS","RN","RTC","EX","HERMES","JSI","Folly",
        "PIN","YY","IG","AS","SD","LOT","Sentry"
    };
    for(auto p:skip)if(n.rfind(p,0)==0)return true;
    return false;
}
bool chessRelevantField(const std::string& name) {
    std::string n=lower(name);
    static const char* keys[]={
        "fen","pgn","board","square","piece","move","history","san","turn",
        "side","color","colour","flipped","reversed","whiteatbottom","orientation",
        "state","position","model","engine","controller","game","grid","cells",
        "current","chess","notation","uci","algebraic","type","symbol"
    };
    for(auto k:keys)if(contains(n,k))return true;
    return false;
}
bool appClass(Class c) {
    if(!c||ownClass(c))return false;
#ifdef __APPLE__
    const char* image=class_getImageName(c);
    if(!image)return false;
    std::string p=image;
    std::string bundle=utf8(NSBundle.mainBundle.bundlePath);
    return !bundle.empty()&&p.rfind(bundle+"/",0)==0;
#else
    return true;
#endif
}

struct Field {
    std::string owner,name,type,getter;
    Ivar ivar=nullptr;
    bool property=false;
};

std::vector<__unsafe_unretained Class> allClasses() {
#ifdef __APPLE__
    unsigned int count=0;
    Class *list=objc_copyClassList(&count);
    // Store raw pointers, not Class: in ObjC++ ARC, std::vector<Class> is a vector of
    // __strong Class, so push_back emits objc_retain, which sends -retain. In Chrome v1.0.8
    // that retain was forwarded to Chrome's forwarding handler and crashed (SIGSEGV)
    // right after capture.snapshot.ok, inside discoveryReport.
    std::vector<__unsafe_unretained Class> classes;
    if(list) {
        classes.resize(count);
        if(count) memcpy((void *)classes.data(), list, sizeof(Class) * count);
        free(list);
    }
    return classes;
#else
    int n=objc_getClassList(nullptr,0);
    std::vector<Class> out;
    if(n<=0)return out;
    for(int attempt=0;attempt<3;++attempt) {
        out.assign((size_t)n+64,Nil);
        int got=objc_getClassList(out.data(),(int)out.size());
        if(got<=(int)out.size()) {
            // Apple returns the total count; GNU returns the number copied.
            int total=objc_getClassList(nullptr,0);
            if(total>(int)out.size()){n=total;continue;}
            out.resize(std::min(got,(int)out.size()));
            return out;
        }
        n=got;
    }
    return {};
#endif
}

std::string getterFromAttributes(const std::string& attrs,const std::string& name,std::string& type,bool& classProperty) {
    type.clear();
    classProperty=false;
    std::string getter=name;
    // Property type may itself contain commas; split only outside quotes.
    std::vector<std::string> parts;
    std::string cur;bool quoted=false;
    for(char c:attrs) {
        if(c=='"')quoted=!quoted;
        if(c==','&&!quoted){parts.push_back(cur);cur.clear();}
        else cur.push_back(c);
    }
    parts.push_back(cur);
    for(const auto& p:parts) {
        if(p.empty())continue;
        if(p[0]=='T')type=p.substr(1);
        else if(p[0]=='G')getter=p.substr(1);
        else if(p=="C")classProperty=true;
    }
    return getter;
}

std::vector<Field> fieldsOf(Class c) {
    std::vector<Field> out;
    std::set<std::string> seen;
    Class cls=c;
    for(int depth=0;cls&&depth<12;++depth,cls=class_getSuperclass(cls)) {
        std::string owner=str(class_getName(cls));
        if(depth>0&&!appClass(cls)&&!relevant(owner))break;
        if(ownClass(cls))break;
        unsigned int n=0;
        objc_property_t *props=class_copyPropertyList(cls,&n);
        for(unsigned int i=0;i<n;++i) {
            Field f;f.owner=owner;f.name=str(property_getName(props[i]));
            bool cp=false;
            f.getter=getterFromAttributes(str(property_getAttributes(props[i])),f.name,f.type,cp);
            f.property=true;
            if(!cp&&seen.insert(f.name).second)out.push_back(f);
        }
        free(props);
        unsigned int ni=0;
        Ivar *ivars=class_copyIvarList(cls,&ni);
        for(unsigned int i=0;i<ni;++i) {
            Field f;f.owner=owner;
            std::string raw=str(ivar_getName(ivars[i]));
            f.name=raw;
            if(!f.name.empty()&&f.name[0]=='_')f.name.erase(0,1);
            f.type=str(ivar_getTypeEncoding(ivars[i]));
            f.ivar=ivars[i];
            if(f.name=="isa"||f.name.empty())continue;
            if(seen.insert(f.name).second)out.push_back(f);
        }
        free(ivars);
    }
    return out;
}

Method safeMethod(id obj,SEL sel,bool clsMethod=false) {
    if(!obj||!sel)return nullptr;
    if(clsMethod) {
        if(!isSafeNSObjectClass((Class)obj))return nullptr;
    } else {
        if(!isSafeNSObject(obj))return nullptr;
    }
    // Check C runtime method table FIRST (zero ObjC messages -> cannot trigger ___forwarding___)
    Class c=object_getClass(obj);
    if(!c)return nullptr;
    Method m=class_getInstanceMethod(c,sel);
    if(!m||method_getNumberOfArguments(m)!=2)return nullptr;
#ifdef __APPLE__
    IMP imp=method_getImplementation(m);
    if(!imp||imp==(IMP)_objc_msgForward)return nullptr;
#endif
    return m;
}

id invokeObject(id obj,SEL sel,bool clsMethod=false) {
    Method m=safeMethod(obj,sel,clsMethod);
    if(!m)return nil;
    const char* enc=method_getTypeEncoding(m);
    if(!enc)return nil;
    const char* p=enc;
    while(*p&&strchr("rnNoORV",*p))++p;
    if(*p!='@'||p[1]=='?')return nil;
    @try {
#ifdef __APPLE__
        // PAC-safe on arm64e: never cast raw IMP from method_getImplementation.
        void *rawPtr=((void *(*)(id,SEL))objc_msgSend)(obj,sel);
        if(!rawPtr)return nil;
        __unsafe_unretained id raw=(__bridge id)rawPtr;
#else
        IMP imp=method_getImplementation(m);
        if(!imp)return nil;
        void *rawPtr=((void *(*)(id,SEL))imp)(obj,sel);
        if(!rawPtr)return nil;
        id raw=(id)rawPtr;
#endif
        if(!raw||!isSafeNSObject(raw))return nil;
        id value=raw;
        return value;
    } @catch(NSException *e) { (void)e; return nil; }
}

bool scalarType(const std::string& t) {
    return !t.empty()&&std::string("cCBSsiIlLqQ").find(t[0])!=std::string::npos;
}

id readField(id obj,const Field& f) {
    if(!isSafeNSObject(obj)||f.type.empty()||f.type[0]!='@'||(f.type.size()>1&&f.type[1]=='?'))return nil;
    // Never call object_getIvar on arbitrary host objects: ARC retains the raw pointer and
    // crashes with SIGTRAP (___forwarding___.cold.3) on non-NSObject root classes like __NSAtom.
    if(!f.property)return nil;
    @try {
        return invokeObject(obj,sel_registerName(f.getter.c_str()),false);
    } @catch(NSException *e) {(void)e;}
    return nil;
}

const void *identity(id o) {
#if __has_feature(objc_arc)
    return (__bridge const void *)o;
#else
    return (const void *)o;
#endif
}

bool readOrientation(id obj,const Field& f,bool& white) {
    std::string n=lower(f.name);
    bool flip=n=="flipped"||n=="isflipped"||n=="boardflipped"||n=="isboardflipped"||n=="isreversed"||n=="reversed";
    bool wb=n=="whiteatbottom"||n=="iswhiteatbottom";
    if((!flip&&!wb)||!scalarType(f.type))return false;
    if(!f.property) {
        if(!f.ivar||!(f.type[0]=='c'||f.type[0]=='C'||f.type[0]=='B'))return false;
        ptrdiff_t offset=ivar_getOffset(f.ivar);
        if(offset<0)return false;
        unsigned char byte=0;
        std::memcpy(&byte,(const char *)identity(obj)+offset,1);
        bool v=byte!=0;
        white=flip?!v:v;
        return true;
    }
    @try {
        SEL sel=sel_registerName(f.getter.c_str());
        Method m=safeMethod(obj,sel);
        if(!m)return false;
        const char *enc=method_getTypeEncoding(m);
        if(!enc||!enc[0])return false;
        long long value=0;
#ifdef __APPLE__
        switch(enc[0]) {
            case 'c':value=((signed char(*)(id,SEL))objc_msgSend)(obj,sel);break;
            case 'C':case 'B':value=((unsigned char(*)(id,SEL))objc_msgSend)(obj,sel);break;
            case 's':value=((short(*)(id,SEL))objc_msgSend)(obj,sel);break;
            case 'S':value=((unsigned short(*)(id,SEL))objc_msgSend)(obj,sel);break;
            case 'i':value=((int(*)(id,SEL))objc_msgSend)(obj,sel);break;
            case 'I':value=((unsigned int(*)(id,SEL))objc_msgSend)(obj,sel);break;
            case 'l':case 'L':case 'q':case 'Q':value=((long long(*)(id,SEL))objc_msgSend)(obj,sel);break;
            default:return false;
        }
#else
        IMP imp=method_getImplementation(m);
        if(!imp)return false;
        switch(enc[0]) {
            case 'c':value=((signed char(*)(id,SEL))imp)(obj,sel);break;
            case 'C':case 'B':value=((unsigned char(*)(id,SEL))imp)(obj,sel);break;
            case 's':value=((short(*)(id,SEL))imp)(obj,sel);break;
            case 'S':value=((unsigned short(*)(id,SEL))imp)(obj,sel);break;
            case 'i':value=((int(*)(id,SEL))imp)(obj,sel);break;
            case 'I':value=((unsigned int(*)(id,SEL))imp)(obj,sel);break;
            case 'l':case 'L':case 'q':case 'Q':value=((long long(*)(id,SEL))imp)(obj,sel);break;
            default:return false;
        }
#endif
        bool v=value!=0;
        white=flip?!v:v;
        return true;
    } @catch(NSException *e){(void)e;return false;}
}

bool historical(const std::string& n0) {
    std::string n=lower(n0);
    for(auto p:{"initial","start","original","previous","prev","preview","suggested","suggestion","predict","saved","old","default","possible","legal","available"})
        if(contains(n,p))return true;
    return false;
}

bool pieceFromString(NSString *s,Piece& out) {
    if(![s isKindOfClass:[NSString class]])return false;
    std::string v=utf8(s);
    if(v.empty()||v=="."||v==" "||v=="-"||v=="empty"||v=="none"){out=Piece::Empty;return true;}
    if(v.size()==1) {
        Piece p=fenCharToPiece(v[0]);
        if(p==Piece::Empty)return false;
        out=p;return true;
    }
    return false;
}

bool decodePiece(id v,Piece& out) {
    if(!v)return false;
    if([v isKindOfClass:[NSNull class]]){out=Piece::Empty;return true;}
    if([v isKindOfClass:[NSString class]])return pieceFromString(v,out);
    if([v isKindOfClass:[NSNumber class]]||[v isKindOfClass:[NSArray class]])return false;

    id piece=nil,color=nil;
    if([v isKindOfClass:[NSDictionary class]]) {
        NSDictionary *d=v;
        for(NSString *k in @[@"fen",@"symbol",@"notation"])if([d objectForKey:k]){piece=[d objectForKey:k];break;}
        if(!piece)piece=[d objectForKey:@"type"];
        color=[d objectForKey:@"color"]?:[d objectForKey:@"colour"];
    } else {
        Class c=object_getClass(v);
        if(!appClass(c)&&!relevant(str(class_getName(c))))return false;
        for(const auto& f:fieldsOf(c)) {
            std::string n=lower(f.name);
            if(!piece&&(n=="fen"||n=="symbol"||n=="notation"))piece=readField(v,f);
            if(!color&&(n=="color"||n=="colour"))color=readField(v,f);
        }
    }
    if([piece isKindOfClass:[NSString class]]&&pieceFromString(piece,out))return true;
    if([piece isKindOfClass:[NSString class]]&&[color isKindOfClass:[NSString class]]) {
        std::string p=lower(utf8(piece)),c=lower(utf8(color));
        PieceType t=PieceType::None;
        if(p=="pawn"||p=="p")t=PieceType::Pawn;
        else if(p=="knight"||p=="n")t=PieceType::Knight;
        else if(p=="bishop"||p=="b")t=PieceType::Bishop;
        else if(p=="rook"||p=="r")t=PieceType::Rook;
        else if(p=="queen"||p=="q")t=PieceType::Queen;
        else if(p=="king"||p=="k")t=PieceType::King;
        if(t==PieceType::None)return false;
        if(c=="white"||c=="w"){out=makePiece(Color::White,t);return true;}
        if(c=="black"||c=="b"){out=makePiece(Color::Black,t);return true;}
    }
    return false;
}

bool structural(const std::array<Piece,64>& b) {
    int wk=0,bk=0;
    for(int i=0;i<64;++i) {
        wk+=b[i]==Piece::WK;bk+=b[i]==Piece::BK;
        if((i<8||i>=56)&&pieceType(b[i])==PieceType::Pawn)return false;
    }
    return wk==1&&bk==1;
}

bool turnField(id obj,const std::vector<Field>& fs,Color& turn) {
    for(const auto& f:fs) {
        std::string n=lower(f.name);
        if(n!="turn"&&n!="sidetomove"&&n!="activecolor"&&n!="activecolour"&&n!="currentturn"&&n!="currentplayer")continue;
        id v=readField(obj,f);
        if(![v isKindOfClass:[NSString class]])continue;
        std::string s=lower(utf8(v));
        if(s=="w"||s=="white"){turn=Color::White;return true;}
        if(s=="b"||s=="black"){turn=Color::Black;return true;}
    }
    return false;
}

bool isTerminalValue(id o) {
    if(!isSafeNSObject(o))return true;
    return [o isKindOfClass:[NSString class]]||[o isKindOfClass:[NSNumber class]]||
           [o isKindOfClass:[NSData class]]||[o isKindOfClass:[NSDate class]]||
           [o isKindOfClass:[NSURL class]]||[o isKindOfClass:[NSNull class]];
}

bool relatedClass(Class c) {
    for(int d=0;c&&d<12;++d,c=class_getSuperclass(c)) {
        if(ownClass(c))return false;
        if(relevant(str(class_getName(c)))&&appClass(c))return true;
#ifndef __APPLE__
        if(relevant(str(class_getName(c))))return true;
#endif
    }
    return false;
}

bool isClassObject(id o) {
#ifdef __APPLE__
    return class_isMetaClass(object_getClass(o));
#else
    (void)o;
    return false;
#endif
}
}

@interface CDModelReader () {
}

@end

// The controller owns a single reader; all access is on the main thread.
static std::vector<std::pair<Class,std::vector<Field>>> _classes;
static NSTimeInterval _lastDiscovery=0;
static NSArray<NSString *> *_discoveredList;
@implementation CDModelReader
- (NSArray<NSString *> *)discovered { return _discoveredList; }

+ (BOOL)isTargetApplication {
    NSBundle *b=NSBundle.mainBundle;
    NSString *bid=b.bundleIdentifier;
    id value=[b objectForInfoDictionaryKey:@"CFBundleExecutable"];
    NSString *exe=[value isKindOfClass:[NSString class]]?value:[b.executablePath lastPathComponent];
    if([CDAppDiscovery isBlockedAppAtPath:b.bundlePath info:b.infoDictionary])return NO;
#ifdef __APPLE__
    auto readPlist=^NSDictionary *(NSString *p) {
        if(!p.length)return nil;
        @try {
            BOOL isDir=NO;
            if(![[NSFileManager defaultManager] fileExistsAtPath:p isDirectory:&isDir]||isDir)return nil;
            NSData *d=[NSData dataWithContentsOfFile:p];
            if(!d.length)return nil;
            id obj=[NSPropertyListSerialization propertyListWithData:d
                options:NSPropertyListImmutable format:NULL error:NULL];
            return [obj isKindOfClass:[NSDictionary class]]?(NSDictionary *)obj:nil;
        } @catch(NSException *e) {(void)e;return nil;}
    };
    NSString *path=jbroot(@"/Library/MobileSubstrate/DynamicLibraries/ChessDaD.plist");
    NSDictionary *filter=readPlist(path);
    NSDictionary *state=nil;
    for(NSString *rel in @[@"/var/mobile/Library/ChessDaD/binding.plist",
                           @"/Library/Application Support/ChessDaD/binding.plist",
                           @"/usr/libexec/chessdad-binding.plist"]) {
        NSDictionary *cand=readPlist(jbroot(rel));
        if(cand&&[[cand objectForKey:@"BundleID"] isKindOfClass:[NSString class]]&&
           [(NSString *)[cand objectForKey:@"BundleID"] length]>0) {
            state=cand;
            break;
        }
    }
    if(!filter&&!state&&[[NSFileManager defaultManager] isReadableFileAtPath:path])return NO;
    return [CDAppDiscovery isRuntimeTarget:bid executable:exe filter:filter state:state];
#else
    return [CDAppDiscovery isRuntimeTarget:bid executable:exe filter:nil state:nil];
#endif
}

- (void)discover {
    NSTimeInterval now=NSDate.date.timeIntervalSince1970;
    if(_lastDiscovery>0&&now-_lastDiscovery<5.0)return;
    _lastDiscovery=now;
    _classes.clear();
    NSMutableArray<NSString *> *report=[NSMutableArray array];
    for(__unsafe_unretained Class c:allClasses()) {
        if(!c)continue;
        std::string name=str(class_getName(c));
        if(!relevant(name)||ownClass(c)||unsafeReflectClass(c))continue;
        bool isApp=appClass(c);
        if(!isApp)continue;
        auto fs=fieldsOf(c);
        for(const auto& f:fs) {
            std::string line=name+"."+f.name+" : "+f.type+(f.property?" [property":" [ivar");
            if(f.property)line+=" getter="+f.getter;
            line+="]";
            [report addObject:[NSString stringWithUTF8String:line.c_str()]?:@"?"];
        }
        if(fs.empty())[report addObject:[NSString stringWithUTF8String:(name+" [no exposed fields]").c_str()]?:@"?"];
        _classes.push_back({c,std::move(fs)});
    }
    [report sortUsingSelector:@selector(compare:)];
    _discoveredList=[report copy];
}

- (NSString *)discoveryReport {
    if(![CDModelReader isTargetApplication])return @"";
    [self discover];
    NSMutableString *s=[NSMutableString stringWithString:@"ChessDaD runtime discovery\n"];
    [s appendFormat:@"Bundle: %@\n",NSBundle.mainBundle.bundleIdentifier?:@"unknown"];
    [s appendString:@"Classes containing Board/Chess/Game/Move/FEN and their Objective-C properties and ivars.\n"];
    [s appendString:@"Swift members that are not exposed to the Objective-C runtime are not visible here; vision is the fallback.\n\n"];
    for(NSString *line in [self discovered])[s appendFormat:@"%@\n",line];

#ifdef __APPLE__
    // Record names of other application classes too, in case the board uses an unexpected name.
    [s appendString:@"\nOther application classes:\n"];
    NSMutableArray *others=[NSMutableArray array];
    for(__unsafe_unretained Class c:allClasses()) {
        if(c&&appClass(c)&&!relevant(str(class_getName(c)))) {
            NSString *n=[NSString stringWithUTF8String:class_getName(c)];
            if(n)[others addObject:n];
        }
    }
    [others sortUsingSelector:@selector(compare:)];
    for(NSString *n in others)[s appendFormat:@"%@\n",n];
#endif
    return s;
}

- (ModelReadResult)scanRoots:(NSArray *)roots {
    ModelReadResult result;
    [self discover];
    // If the host app exposes zero chess-relevant ObjC classes (e.g. Discord/Chrome/Safari),
    // skip reflection entirely to guarantee zero host-object messaging.
    if(_classes.empty())return result;
    NSMutableArray *queue=[NSMutableArray array];
    std::vector<int> depths;
    std::set<const void *> visited;
    auto enqueue=[&](id o,int depth) {
        if(!isSafeNSObject(o)||isTerminalValue(o)||depth>6||queue.count>=600)return;
        if(isClassObject(o))return;
        const void *ptr=identity(o);
        if(!visited.insert(ptr).second)return;
        [queue addObject:o];depths.push_back(depth);
    };
    for(id r in roots)enqueue(r,0);

    // Inspect existing singleton instances, without creating model objects.
    for(const auto& entry:_classes) {
        Class c=entry.first;
        if(!isSafeNSObjectClass(c)||unsafeReflectClass(c))continue;
        for(const char* name:{"shared","sharedInstance","sharedManager","defaultInstance"}) {
            SEL sel=sel_registerName(name);
            if(safeMethod((id)c,sel,true)) {
                id instance=invokeObject((id)c,sel,true);
                enqueue(instance,1);
            }
        }
    }

    for(NSUInteger qi=0;qi<queue.count;++qi) {
        id obj=[queue objectAtIndex:qi];
        int depth=depths[qi];
        @try {
            if([obj isKindOfClass:[NSArray class]]) {
                NSUInteger count=MIN([(NSArray *)obj count],(NSUInteger)64);
                for(NSUInteger i=0;i<count;++i) {
                    id child=[(NSArray *)obj objectAtIndex:i];
                    if(![child isKindOfClass:[NSArray class]])enqueue(child,depth+1);
                }
                continue;
            }
            if([obj isKindOfClass:[NSDictionary class]]) {
                NSUInteger count=0;
                for(id key in (NSDictionary *)obj) {
                    if(++count>64)break;
                    enqueue([(NSDictionary *)obj objectForKey:key],depth+1);
                }
                continue;
            }
            if(!isSafeNSObject(obj))continue;
            Class c=object_getClass(obj);
            if(ownClass(c)||unsafeReflectClass(c))continue;
            bool rel=relatedClass(c);
            if(!rel) {
                // Only reflect on chess-relevant classes; never touch arbitrary host app objects.
                continue;
            }
            auto fs=fieldsOf(c);
            for(const auto& f:fs) {
                if(!rel&&!chessRelevantField(f.name))continue;
                bool white=true;
                if(rel&&readOrientation(obj,f,white)) {
                    result.hasOrientation=true;result.whiteAtBottom=white;
                }
                id v=readField(obj,f);
                if(!v)continue;
                std::string source=std::string(class_getName(c))+"."+f.name;
                bool old=historical(f.name);
                if(rel&&!old) {
                    if([v isKindOfClass:[NSString class]]) {
                        std::string s=utf8(v);
                        auto fen=ChessMoveList::strictFEN(s);
                        if(fen) {
                            ModelCandidate mc;mc.board=*fen;mc.fullFEN=true;mc.priority=100;mc.source=source;
                            result.candidates.push_back(mc);
                        } else {
                            std::string n=lower(f.name);
                            if(contains(n,"pgn")||contains(n,"move")||contains(n,"history")||contains(n,"san")) {
                                auto ml=ChessMoveList::parse(s);
                                if(ml.valid)result.moveLists.push_back(ml);
                            }
                        }
                    } else if([v isKindOfClass:[NSArray class]]) {
                        NSArray *a=v;
                        bool decoded=false;
                        if(a.count==8) {
                            std::array<Piece,64> top{},bottom{};
                            decoded=true;
                            for(int row=0;row<8&&decoded;++row) {
                                id r=[a objectAtIndex:row];
                                if(![r isKindOfClass:[NSArray class]]||[(NSArray *)r count]!=8){decoded=false;break;}
                                for(int col=0;col<8;++col) {
                                    Piece p;
                                    if(!decodePiece([(NSArray *)r objectAtIndex:col],p)){decoded=false;break;}
                                    top[makeSquare(col,7-row)]=p;
                                    bottom[makeSquare(col,row)]=p;
                                }
                            }
                            if(decoded&&(structural(top)||structural(bottom))) {
                                ModelCandidate mc;
                                mc.priority=70;mc.source=source;
                                // Prefer the standard top-to-bottom order; retain the reverse as an alternative.
                                bool reverse=false;
                                if(!structural(top))reverse=true;
                                else if(bottom==ChessBoard::startPosition().squares)reverse=true;
                                else {
                                    std::string n=lower(f.name);
                                    if(contains(n,"bottomup")||contains(n,"a1to"))reverse=true;
                                }
                                mc.board.squares=reverse?bottom:top;
                                mc.alternateSquares=reverse?top:bottom;
                                mc.hasAlternate=structural(mc.alternateSquares);
                                Color turn=Color::White;
                                if(turnField(obj,fs,turn)) {
                                    mc.board.sideToMove=turn;
                                    // Turn is known, but castling rights are not explicitly available.
                                }
                                mc.fullFEN=false;
                                result.candidates.push_back(mc);
                            }
                        }
                        if(!decoded) {
                            std::string n=lower(f.name);
                            std::string cn=lower(str(class_getName(c)));
                            if(contains(n,"move")||contains(n,"history")||contains(n,"san")||contains(n,"pgn")||contains(cn,"move")) {
                                std::vector<std::string> moves;
                                bool ok=a.count>0&&a.count<=1000;
                                for(id item in a) {
                                    if(!ok)break;
                                    if([item isKindOfClass:[NSString class]]){moves.push_back(utf8(item));continue;}
                                    id text=nil;
                                    if(!isTerminalValue(item)&&![item isKindOfClass:[NSArray class]]) {
                                        for(const auto& mf:fieldsOf(object_getClass(item))) {
                                            std::string mn=lower(mf.name);
                                            if(mn=="san"||mn=="notation"||mn=="uci"||mn=="algebraic") {
                                                text=readField(item,mf);
                                                if([text isKindOfClass:[NSString class]])break;
                                            }
                                        }
                                    }
                                    if([text isKindOfClass:[NSString class]])moves.push_back(utf8(text));
                                    else {ok=false;break;}
                                }
                                if(ok) {
                                    auto ml=ChessMoveList::parseArray(moves);
                                    if(ml.valid)result.moveLists.push_back(ml);
                                }
                            }
                        }
                    }
                }
                if(!old) {
                    if([v isKindOfClass:[NSArray class]]) {
                        // Only follow arrays that are unlikely to be the board's individual cells.
                        NSArray *a=v;
                        if(a.count<=64)enqueue(a,depth+1);
                    } else if(!isTerminalValue(v)) {
                        enqueue(v,depth+1);
                    }
                }
            }
        } @catch(NSException *e){(void)e;}
    }

    // Derive complete positions only from a legal history beginning at the initial position.
    for(const auto& ml:result.moveLists) {
        auto states=ChessMoveList::replay(ml);
        if(!states.empty()) {
            ModelCandidate mc;mc.board=states.back();mc.fullFEN=true;mc.priority=90;mc.source="move-list";
            result.candidates.push_back(mc);
        }
    }
    std::stable_sort(result.candidates.begin(),result.candidates.end(),
                     [](const ModelCandidate& a,const ModelCandidate& b){return a.priority>b.priority;});
    return result;
}

- (ModelReadResult)readFromRoots:(NSArray *)roots {
    if(![CDModelReader isTargetApplication])return {};
    return [self scanRoots:roots];
}
#ifdef CHESSDAD_TESTING
- (ModelReadResult)readFromRootsForTesting:(NSArray *)roots {
    return [self scanRoots:roots];
}
#endif
@end

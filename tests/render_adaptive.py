#!/usr/bin/env python3
"""Additional synthetic boards: varied locations, sizes, themes and piece sets."""
import os, runpy, random, io, contextlib
from PIL import Image, ImageDraw, ImageFont, ImageFilter

ROOT = os.environ.get("CHESSDAD_ROOT", os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
OUT = os.path.join(ROOT, "tests", "rendered", "adaptive")
os.makedirs(OUT, exist_ok=True)

src = open(os.path.join(ROOT, "tests", "render_boards.py")).read()
ns = {"__name__": "render_helpers"}
# Load only helper definitions, without regenerating the original dataset.
prefix = src.split("manifest_lines = []")[0]
exec(compile(prefix, "render_boards.py", "exec"), ns)

def font_path(names):
    for p in names:
        if os.path.exists(p):
            return p
    return None

DEJAVU = "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf"
SERIF = "/usr/share/fonts/truetype/dejavu/DejaVuSerif-Bold.ttf"
GLYPH = {"K":"\u2654","Q":"\u2655","R":"\u2656","B":"\u2657","N":"\u2658","P":"\u2659",
         "k":"\u265A","q":"\u265B","r":"\u265C","b":"\u265D","n":"\u265E","p":"\u265F"}

CASES = [
    # name, light, dark, background, board rect, piece set
    ("night", (82,92,112), (42,48,64), (245,245,245), (31,118,320), "unicode"),
    ("purple", (220,190,230), (140,85,160), (250,240,230), (0,260,384), "letters"),
    ("coral", (245,205,190), (205,120,110), (80,80,85), (58,335,256), "vector"),
    ("inverse", (175,190,185), (95,110,125), (18,18,18), (16,72,352), "blue"),
    ("full", (232,235,239), (125,135,150), (30,30,30), (0,0,384), "unicode"),
]

def render(fen, case, white, highlights=False):
    name, light, dark, bg, (bx,by,bs), style = case
    img=Image.new("RGB",(390,844),bg)
    d=ImageDraw.Draw(img)
    if by>65:
        d.rectangle([20,by-55,370,by-20],fill=(110,110,115))
    if by+bs+70<844:
        d.rectangle([20,by+bs+20,370,by+bs+65],fill=(110,110,115))
    grid=ns["parse_fen_grid"](fen)
    sq=bs/8.0
    for rank in range(8):
        for f in range(8):
            col=f if white else 7-f
            row=7-rank if white else rank
            x0=bx+col*sq; y0=by+row*sq
            color=light if (f+rank)%2 else dark
            if highlights and (f,rank) in [(4,3),(4,1)]:
                color=tuple(int(.65*a+.35*b) for a,b in zip(color,(230,210,70)))
            d.rectangle([round(x0),round(y0),round(x0+sq)-1,round(y0+sq)-1],fill=color)
            p=grid.get((f,rank))
            if not p: continue
            cx=x0+sq/2; cy=y0+sq/2
            wc=(250,250,248); bc=(18,20,24)
            if style=="vector":
                ns["draw_piece"](d,p,cx,cy,sq)
            elif style=="unicode":
                # Use filled glyphs for both colours so both are solid and distinct.
                filled=GLYPH[p.lower()]
                font=ImageFont.truetype(DEJAVU,max(8,int(sq*.82)))
                d.text((cx,cy),filled,font=font,anchor="mm",fill=wc if p.isupper() else bc,
                       stroke_width=1,stroke_fill=bc if p.isupper() else (220,220,220))
            elif style=="letters":
                font=ImageFont.truetype(SERIF,max(8,int(sq*.68)))
                d.text((cx,cy),p.upper(),font=font,anchor="mm",fill=wc if p.isupper() else bc,
                       stroke_width=2 if p.isupper() else 0,stroke_fill=(35,30,40))
            elif style=="blue":
                font=ImageFont.truetype(DEJAVU,max(8,int(sq*.72)))
                glyph=GLYPH[p.lower()]
                d.text((cx,cy+sq*.03),glyph,font=font,anchor="mm",
                       fill=(255,235,150) if p.isupper() else (10,25,75))
    return img

def save(img,name):
    p=os.path.join(OUT,name+".ppm")
    img.save(p)
    return p

lines=[]
for case in CASES:
    name=case[0]; bx,by,bs=case[4]
    for white in (True,False):
        key=f"{name}_{'w' if white else 'b'}"
        start=save(render(ns["START_FEN"],case,white),key+"_start")
        lines.append("|".join(["START",key,str(int(white)),str(bx),str(by),str(bs),start,ns["START_FEN"]]))
        # A short legal game beginning with 1.e4, then independent legal positions.
        for idx in [0,3,6,11]:
            fen=ns["TEST_FENS"][idx]
            p=save(render(fen,case,white,highlights=(idx==0)),f"{key}_{idx}")
            lines.append("|".join(["POS",key,str(int(white)),str(bx),str(by),str(bs),p,fen]))

case=CASES[2]
base=render(ns["TEST_FENS"][3],case,True)
bx,by,bs=case[4]
rng=random.Random(7)

noise=Image.new("RGB",(390,844))
noise.putdata([(rng.randrange(256),rng.randrange(256),rng.randrange(256)) for _ in range(390*844)])
blank=Image.new("RGB",(390,844),(120,120,120))

occluded=base.copy()
d=ImageDraw.Draw(occluded)
# Cover a substantial portion of the board with an unrelated dialog.
d.rectangle([bx+64,by+64,bx+160,by+160],fill=(255,0,255))

unknown=base.copy()
d=ImageDraw.Draw(unknown)
sq=bs//8
x=bx+3*sq; y=by+4*sq
d.rectangle([x,y,x+sq-1,y+sq-1],fill=case[1])
d.ellipse([x+5,y+5,x+sq-5,y+sq-5],fill=(0,255,0))
d.line([x+5,y+5,x+sq-5,y+sq-5],fill=(255,0,255),width=3)

changed=render(ns["TEST_FENS"][3],("changed",(80,80,90),(35,35,45),(245,245,245),case[4],"letters"),True)
for name,img in [("noise",noise),("blank",blank),("occluded",occluded),("unknown",unknown),("changed",changed)]:
    p=save(img,name)
    lines.append("|".join(["NEG",name,"1",str(bx),str(by),str(bs),p,ns["TEST_FENS"][3]]))

with open(os.path.join(OUT,"manifest.txt"),"w") as f:
    f.write("\n".join(lines)+"\n")
print(f"Generated {len(lines)} adaptive test images")

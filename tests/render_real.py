#!/usr/bin/env python3
"""Prepare real ChessAIRumble screenshots and resolution/JPEG variants."""
import io, os
from PIL import Image

ROOT=os.environ.get("CHESSDAD_ROOT",os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
OUT=os.path.join(ROOT,"tests","rendered","real")
os.makedirs(OUT,exist_ok=True)
START="rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
MID="r1b2b1r/pppkpppp/n2q1n2/3p4/1P1P1PP1/2P5/P3P2P/RNBQKBNR w KQ - 1 6"

# Capture at the tweak's 1x point scale, plus several native iPhone widths.
VARIANTS=[
 ("original",None,None),
 ("iphone13promax-1x",428,85),
 ("iphone13promax-2x",856,60),
 ("iphone-se",320,75),
 ("iphone13",390,50),
 ("iphone14",1170,90),
 ("iphone-small",375,35),
]

lines=[]
for label,width,quality in VARIANTS:
 for flipped in ([False,True] if label in ("original","iphone13promax-1x") else [False]):
  group=label+("-flipped" if flipped else "")
  for kind,filename,y,fen in [
      ("START","start_position.jpg",666,START),
      ("POS","midgame_white_to_move.jpg",708,MID)]:
   im=Image.open(os.path.join(ROOT,"tests","real",filename)).convert("RGB")
   w,h=im.size
   if flipped:
      # Rearrange square tiles, keeping the pieces upright as the real app does.
      board=im.crop((0,y,w,y+w)).resize((1280,1280),Image.Resampling.LANCZOS)
      sq=160
      rebuilt=Image.new("RGB",(1280,1280))
      for row in range(8):
       for col in range(8):
        tile=board.crop((col*sq,row*sq,(col+1)*sq,(row+1)*sq))
        rebuilt.paste(tile,((7-col)*sq,(7-row)*sq))
      im.paste(rebuilt.resize((w,w),Image.Resampling.LANCZOS),(0,y))
   scale=1.0
   if width:
      scale=width/w
      im=im.resize((width,round(h*scale)),Image.Resampling.LANCZOS)
      buf=io.BytesIO()
      im.save(buf,format="JPEG",quality=quality)
      buf.seek(0)
      im=Image.open(buf).convert("RGB")
   path=os.path.join(OUT,f"{group}_{kind.lower()}.ppm")
   im.save(path)
   lines.append("|".join([kind,group,str(int(not flipped)),"0",str(round(y*scale)),str(round(w*scale)),path,fen]))
with open(os.path.join(OUT,"manifest.txt"),"w") as f:
 f.write("\n".join(lines)+"\n")
print(f"Generated {len(lines)} real-screenshot test images")

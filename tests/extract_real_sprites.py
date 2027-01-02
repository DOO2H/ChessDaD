#!/usr/bin/env python3
"""Extract reusable sprites and UI backgrounds from the user's real ChessAIRumble screenshots."""
import os, struct
from collections import deque
import numpy as np
from PIL import Image

ROOT=os.environ.get("CHESSDAD_ROOT",os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
OUT=os.path.join(ROOT,"tests","rendered","e2e")
os.makedirs(OUT,exist_ok=True)
start=Image.open(os.path.join(ROOT,"tests","real","start_position.jpg")).convert("RGB")
mid=Image.open(os.path.join(ROOT,"tests","real","midgame_white_to_move.jpg")).convert("RGB")
W=512
T=W//8
S=160
LIGHT=np.array([238,238,212],dtype=np.float32)
DARK=np.array([124,149,92],dtype=np.float32)

boards=[
 np.asarray(start.crop((0,666,1284,1950)).resize((1280,1280),Image.Resampling.LANCZOS),dtype=np.float32),
 np.asarray(mid.crop((0,708,1284,1992)).resize((1280,1280),Image.Resampling.LANCZOS),dtype=np.float32),
]

def tile(which,sq):
 f,r=sq
 row=7-r
 return boards[which][row*S:(row+1)*S,(f*S):(f+1)*S].copy()

def bg(f,r):
 return LIGHT if (f+r)%2 else DARK

def extract(im,base):
 # Remove the connected background from the outside, preserving enclosed piece interiors.
 dist=np.max(np.abs(im-base),axis=2)
 outside=np.zeros((S,S),dtype=bool)
 q=deque()
 for k in range(S):
  for p in [(0,k),(S-1,k),(k,0),(k,S-1)]:
   y,x=p
   if not outside[y,x] and dist[y,x]<24:
    outside[y,x]=True;q.append(p)
 while q:
  y,x=q.popleft()
  for yy,xx in ((y-1,x),(y+1,x),(y,x-1),(y,x+1)):
   if 0<=yy<S and 0<=xx<S and not outside[yy,xx] and dist[yy,xx]<24:
    outside[yy,xx]=True;q.append((yy,xx))
 mask=(~outside).astype(np.uint8)*255
 rgba=np.dstack([im.clip(0,255).astype(np.uint8),mask])
 return Image.fromarray(rgba,"RGBA").resize((T,T),Image.Resampling.LANCZOS)

# Interior starting squares avoid most coordinate labels.
sources={
 "P":(0,3,1),"N":(0,1,0),"B":(0,2,0),"R":(1,0,0),"Q":(0,3,0),"K":(0,4,0),
 "p":(0,3,6),"n":(0,1,7),"b":(0,2,7),"r":(1,0,7),"q":(0,3,7),"k":(0,4,7),
}
sprites={}
for p,(which,f,r) in sources.items():
 im=tile(which, (f,r))
 # Rook corners may contain coordinates; clear only those small corner regions.
 if p=="R":im[S-23:S,S-23:S]=bg(f,r)
 if p=="r":im[:23,:23]=bg(f,r)
 if p in "RP":im[:23,:23]=bg(f,r)
 if p in "rp":im[:23,:23]=bg(f,r)
 sprites[p]=extract(im,bg(f,r))

def alpha_label(region,f,r):
 base=bg(f,r)
 fg=DARK if (f+r)%2 else LIGHT
 v=fg-base
 a=np.sum((region-base)*v,axis=2)/float(np.dot(v,v))
 a=np.clip(a,0,1)
 # JPEG noise should remain transparent.
 a[a<.18]=0
 return Image.fromarray((a*255).astype(np.uint8),"L").resize((T,T),Image.Resampling.LANCZOS)

ranks=[]
files=[]
L=26
for rank in range(8):
 im=tile(0,(0,rank))
 lab=np.zeros((S,S,3),dtype=np.float32);lab[:]=bg(0,rank)
 lab[:L,:L]=im[:L,:L]
 ranks.append(alpha_label(lab,0,rank))
for f in range(8):
 im=tile(0,(f,0))
 lab=np.zeros((S,S,3),dtype=np.float32);lab[:]=bg(f,0)
 lab[S-L:,S-L:]=im[S-L:,S-L:]
 files.append(alpha_label(lab,f,0))

backgrounds=[]
ys=[]
for im,y in [(start,666),(mid,708)]:
 h=round(im.height*W/im.width)
 small=im.resize((W,h),Image.Resampling.LANCZOS)
 backgrounds.append(np.asarray(small,dtype=np.uint8))
 ys.append(round(y*W/im.width))

path=os.path.join(OUT,"sprites.bin")
with open(path,"wb") as f:
 f.write(struct.pack("<8siii",b"CDSPRITE",W,T,len(backgrounds)))
 for b,y in zip(backgrounds,ys):
  f.write(struct.pack("<ii",b.shape[0],y));f.write(b.tobytes())
 for p in "PNBRQKpnbrqk":
  f.write(np.asarray(sprites[p],dtype=np.uint8).tobytes())
 for a in ranks+files:
  f.write(np.asarray(a,dtype=np.uint8).tobytes())

preview=Image.new("RGB",(T*6,T*2),(110,150,160))
for i,p in enumerate("PNBRQKpnbrqk"):
 preview.paste(sprites[p],((i%6)*T,(i//6)*T),sprites[p])
preview.save(os.path.join(OUT,"sprites_preview.png"))
print("Extracted 12 piece sprites, 16 coordinate labels and 2 screen backgrounds:",path)

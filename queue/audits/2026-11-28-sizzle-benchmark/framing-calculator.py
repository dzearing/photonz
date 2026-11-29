import sys, json
# usage: frame.py W H l t r b mode(fit|fill) [fillFrac]
W,H=float(sys.argv[1]),float(sys.argv[2]); l,t,r,b=map(float,sys.argv[3:7]); mode=sys.argv[7]; frac=float(sys.argv[8]) if len(sys.argv)>8 else 0.78
import os; CW,CH=float(os.environ.get("CW",1920)),float(os.environ.get("CH",1080))
s0=min(CW/W,CH/H); fw,fh=W*s0,H*s0; x0,y0=(CW-fw)/2,(CH-fh)/2
rw,rh=(1-l-r)*fw,(1-t-b)*fh
cx=x0+(l+(1-l-r)/2)*fw; cy=y0+(t+(1-t-b)/2)*fh
k=min(frac*CW/rw,frac*CH/rh) if mode=='fit' else min(max(CW/rw,CH/rh)*1.02, 3.0)
px,py=x0+fw/2,y0+fh/2
nx,ny=px+(cx-px)*k,py+(cy-py)*k
dx,dy=CW/2-nx,CH/2-ny
out={"scale":round(k*100,1),"position":{"x":round(x0+dx,1),"y":round(y0+dy,1)}}
if mode=='fit': out["crop"]={"cropLeft":round(l*100,1),"cropTop":round(t*100,1),"cropRight":round(r*100,1),"cropBottom":round(b*100,1)}
print(json.dumps(out))

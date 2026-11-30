"""Original painted plaster, masonry and window bays for city building models."""
import hashlib
import numpy as np
from PIL import Image

def render_front(key,spec,w,h):
    rng=np.random.default_rng(int.from_bytes(hashlib.sha256(key.encode()).digest()[:8],'little'))
    yy,xx=np.mgrid[:h,:w]
    v,u=(yy+.5)/h,(xx+.5)/w
    def grain(n):
        field=Image.fromarray(rng.integers(0,256,(n,n),dtype=np.uint8))
        return (np.asarray(field.resize((w,h),Image.Resampling.BICUBIC),dtype=float)-128)/128
    bands=np.array(spec['bands'])
    scale=np.arange(len(bands))+.5
    color=np.stack([np.interp(v*len(bands),scale,bands[:,i]) for i in range(3)],axis=-1)
    detail=6*grain(5)+5*grain(32)+3*rng.normal(size=(h,w))
    kind=spec['finish']
    if kind in ('courses','cast'):
        rows=12 if kind=='courses' else 4
        cols=max(1,round(rows*w/h/(2.5 if kind=='courses' else 1.6)))
        row=np.floor(v*rows).astype(int)
        col=u*cols+(.5*(row%2) if kind=='courses' else 0)
        edge=np.minimum(np.minimum(col%1,1-col%1),np.minimum((v*rows)%1,1-(v*rows)%1))
        detail+=rng.uniform(-7,7,(rows,cols))[row,np.floor(col).astype(int)%cols]-16*np.exp(-(edge/.033)**2)
    if kind=='windows':
        cols,rows,x0,y0,x1,y1=spec['layout']
        x,y=u*cols%1,v*rows%1
        edge=np.minimum.reduce((x-x0,x1-x,y-y0,y1-y))
        frame=edge>-.022
        color[frame]=np.array(spec['glass'])*.56+16
        pane=edge>.013
        light=13*(1-y)+6*np.sin(5*x+2*y)+8*grain(6)
        color[pane]=(np.array(spec['glass'])+light[...,None])[pane]
        bar=pane&((abs(x-(x0+x1)/2)<.009)|(abs(y-(y0+.36*(y1-y0)))<.009))
        color[bar]=np.array(spec['glass'])*.6+14
        detail+=11*((x>x0-.03)&(x<x1+.03)&(y>y1+.01)&(y<y1+.036))
    return Image.fromarray(np.uint8(np.clip(color+detail[...,None],0,255)))

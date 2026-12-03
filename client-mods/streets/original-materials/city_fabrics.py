"""Original upholstery, curtains and woven interior finishes."""
import numpy as np
from PIL import Image

def paint_fabric(key,s,u,v,r,noise,fine):
    color=np.asarray(s['color'],float)
    kind=s['finish']
    cloud=noise(5); grain=noise(64)
    shade=3*cloud+2*grain+1.5*fine
    weave=np.cos(2*np.pi*u*88)*np.sin(2*np.pi*v*72)
    if kind=='drape':
        phase=2*np.pi*(u*8+.17*cloud+.07*np.sin(2*np.pi*v))
        shade+=19*np.sin(phase)-12*np.maximum(np.cos(phase),0)**5+2*weave
    elif kind=='leather':
        edge=np.minimum.reduce((u,1-u,v,1-v))
        shade+=11*cloud+5*grain+8*np.exp(-((edge-.033)/.025)**2)-22*np.exp(-((edge-.017)/.01)**2)
        shade-=8*np.exp(-((edge-.05)/.006)**2)*(np.sin(2*np.pi*84*(u+v))>.12)
    elif kind=='checked':
        x,y=(u*6).astype(int),(v*6).astype(int)
        color=np.where(((x+y)%2)[...,None],color+[24,-13,-9],color+[-14,18,10])
        shade+=3*weave
    else:
        shade+=4*weave+2*fine+4*grain
    return Image.fromarray(np.uint8(np.clip(color+shade[...,None],0,255)))

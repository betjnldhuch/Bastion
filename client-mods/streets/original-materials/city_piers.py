"""Weathered waterfront siding, quay slabs, brick, steel and marine pilings."""
import numpy as np
from PIL import Image

def paint_pier(key,s,u,v,r,noise,fine):
    kind=s['finish'];base=np.array(s['color'],float)
    grain=noise(41);blotch=noise(6)
    relief=4*grain+5*blotch+3*fine
    def seam(x):
        return np.minimum(x%1,1-x%1)
    if kind in ('siding','vertical','pilings'):
        across,along=(v,u) if kind=='siding' else (u,v)
        boards=10 if kind=='siding' else 14
        grainline=np.sin(143*across+3*blotch+1.5*np.sin(6*along))
        relief+=5*grainline-23*np.exp(-(seam(across*boards)/.043)**2)
        relief+=7*np.exp(-((across*boards%1-.07)/.038)**2)
        if kind=='pilings':
            relief-=36*np.clip((v-.53)*3+.22*grain,0,1)
    elif kind=='concrete':
        relief+=5*noise(13)-13*np.maximum(0,grain+.3*blotch-.45)
        if key in ('pierbuild_btm','sanpedock97','ws_footbridge'):
            relief-=15*np.exp(-(seam(v*2)/.018)**2)
    elif kind=='asphalt':
        relief+=6*fine+5*noise(92)
        relief-=9*np.exp(-(seam(u*2)/.022)**2)
    elif kind=='courses':
        row=(v*9).astype(int)
        x=u*4+.5*(row%2)
        relief+=r.uniform(-10,10,(9,4))[row,x.astype(int)%4]
        relief-=23*np.exp(-(np.minimum(seam(x),seam(v*9))/.062)**2)
    elif kind=='shutter':
        relief+=9*np.cos(2*np.pi*24*v)-17*np.exp(-(seam(24*v)/.055)**2)
    else:
        relief+=16*np.cos(2*np.pi*(u-.48))-21*np.exp(-(seam(3*v)/.06)**2)
    return Image.fromarray(np.uint8(np.clip(base+relief[...,None],0,255)))

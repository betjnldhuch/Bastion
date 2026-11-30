"""Original unpaved wheel tracks, aggregate and railway hardware."""
import numpy as np
from PIL import Image

def paint_transit(key,spec,u,v,r,noise,fine):
    kind=spec['finish'];color=np.asarray(spec['color'],float)
    weather=noise(5);stones=noise(67)
    detail=8*weather+6*noise(19)+8*stones+4*fine
    if kind in ('ruts','curve'):
        x,y=(v,u) if spec['across'] else (u,v)
        path=.035*np.sin(2*np.pi*y)+.028*noise(7)
        if kind=='curve':path+=.16*np.cos(2*np.pi*y)
        dx=np.minimum(abs(x-.29-path),abs(x-.71-path))
        rut=np.exp(-(dx/.064)**2)
        detail+=rut*(-16+6*np.cos(2*np.pi*(26*y+4*dx)))+8*np.exp(-((dx-.084)/.031)**2)
    elif kind=='ballast':
        detail+=15*noise(41)+12*np.maximum(fine-.75,0)
    elif kind=='girder':
        for at in (.12,.30,.72,.89):
            radius=np.hypot(u-at,(v*4)%1*.32-.16)
            detail+=29*np.exp(-(radius/.027)**2)-22*np.exp(-((radius-.032)/.009)**2)
    elif kind=='rack':
        detail+=(abs(u-.5)<.34)*(30*np.cos(2*np.pi*18*v)-5)
        detail-=28*np.exp(-((abs(u-.5)-.42)/.026)**2)
    elif kind=='track':
        detail+=38*np.exp(-((v-.53)/.12)**2)-26*np.exp(-((v-.7)/.07)**2)
    return Image.fromarray(np.uint8(np.clip(color+detail[...,None],0,255)))

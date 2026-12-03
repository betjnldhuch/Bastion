"""Albedo for factory ventilation, pipes and storm drain walls."""
import numpy as np
from PIL import Image


def draw_utility(spec,u,v,noise,fine):
    color=np.array(spec["color"],dtype=float)
    kind=spec["finish"]
    across,along=(u,v) if spec["vertical"] else (v,u)
    band=np.cos(2*np.pi*spec["repeat"]*across)
    detail=5*noise(5)+3*noise(31)+2*fine
    if kind in ("grille","slots"):
        inset=np.minimum.reduce((u,1-u,v,1-v))>.07
        blade=28*band-21*np.maximum(-band,0)**.35
        detail+=np.where(inset,blade,7)
    elif kind=="pipe":
        detail+=33*band+10*np.maximum(band,0)**8
        detail-=15*np.exp(-((along-.52)/.013)**2)
    elif kind=="girder":
        detail+=np.where((across<.13)|(across>.87),18,-6)
        holes=np.hypot(((along*5)%1)-.5,(np.minimum(across,1-across)-.072)*7)
        detail-=25*np.exp(-(holes/.10)**2)
    elif kind=="cap":
        detail+=27*np.where(u>v,1,-1)*np.minimum.reduce((u,1-u,v,1-v))
        detail+=15*(u+v-1)
    elif kind=="concrete":
        detail+=6*noise(23)-14*(1-v)**4*np.maximum(noise(11),0)
    return Image.fromarray(np.uint8(np.clip(color+detail[...,None],0,255)))

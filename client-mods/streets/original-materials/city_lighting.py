"""Original diffuse artwork for lamp housings, bulbs, neon strips and lenses."""
import numpy as np
from PIL import Image

def paint_light(key,s,u,v,r,noise,fine):
    color=np.array(s['color'],dtype=float)
    kind=s['finish']
    detail=3*noise(7)+1.5*fine
    if kind=='bulbs':
        row=np.floor(s['rows']*v)
        x=(u*s['cols']+(.5*(row%2) if s['offset'] else 0))%1-.5
        y=(v*s['rows'])%1-.5
        radius=np.hypot(x,y)
        detail+=96*np.exp(-(radius/.20)**2)-32*np.exp(-((radius-.23)/.075)**2)
        detail+=32*np.exp(-((x+.06)**2+(y+.06)**2)/.005)
    elif kind=='strips':
        across,along=(u,v) if s['vertical'] else (v,u)
        phase=(across*s['rows'])%1-.5
        detail+=16*np.exp(-(phase/.20)**2)-28*np.exp(-((abs(phase)-.47)/.066)**2)
        detail-=18*np.exp(-np.minimum(along,1-along)/.025)
    elif kind=='panes':
        x=(u*s['cols'])%1;y=(v*s['rows'])%1
        edge=np.minimum.reduce((x,1-x,y,1-y))
        color=np.maximum(color, [138,150,149])
        detail+=28*(1-2*np.hypot(.5-x,.5-y))-100*np.exp(-(edge/.052)**2)
    elif kind=='lens':
        radius=np.hypot((u-.5)*1.05,v-.5)
        detail+=25*np.cos(2*np.pi*20*radius)*np.exp(-2*radius)
        detail+=42*np.exp(-(radius/.18)**2)-41*np.exp(-((radius-.39)/.03)**2)
    elif kind=='diffuser':
        detail=detail*.24+5*(1-3*((u-.5)**2+(v-.45)**2))
    else:
        detail+=14*np.cos(2*np.pi*(u-.42))+5*noise(35)-12*np.exp(-((v-.65)/.009)**2)
    return Image.fromarray(np.uint8(np.clip(color+detail[...,None],0,255)))

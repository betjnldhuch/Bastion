"""Original quarry machinery, haul road, demolition aggregate and waste surfaces."""
from pathlib import Path
from functools import lru_cache
import numpy as np
from PIL import Image, ImageDraw, ImageFont

@lru_cache(maxsize=2)
def tile(name):
    with Image.open(Path(__file__).with_name(name+'-tile.png')) as source:
        pixels=np.asarray(source.convert('RGB'),dtype=float)
    return pixels-np.median(pixels,axis=(0,1))

def draw_yard(key,s,u,v,r,noise,fine):
    i=s['index']; h,w=u.shape
    color=np.asarray(s['color'],float)
    rgb=np.broadcast_to(color,(h,w,3)).copy()
    weather=noise(7);grain=noise(39)
    relief=4*weather+3*grain+2*fine
    def sample(name,scale):
        art=tile(name)
        return art[((v*512*scale).astype(int)+s['index']*51)%512,((u*512*scale).astype(int)+s['index']*23)%512]
    def edge(x):return np.minimum(x%1,1-x%1)
    if i in (0,2,5,19):
        rgb+=sample('litter' if i==2 else 'rubble',1 if i in (2,19) else 2)*(.97 if i in (2,19) else .85)
    elif i==4:
        wear=noise(18)+.5*grain+.17*fine
        rgb[wear>.64]=[127,114,88];rgb[wear>1.05]=[86,78,65]
    elif i in (10,11):
        relief+=2*np.sin(u*140)
        if i==10:relief-=16*np.exp(-((u-.87)/.013)**2)
        else:
            relief-=24*np.exp(-((v-.48)/.019)**2)
            relief+=11*((v>.48)&(v<.71))*np.exp(-(edge(u*6)/.12)**2)
    elif i in (12,16,20):
        side=np.minimum(u,1-u)
        relief+=12*np.cos(2*np.pi*u)*np.exp(-side*6)
        relief-=19*np.exp(-((side-.11)/.025)**2)
        if i==16:
            weight=np.clip((side-.12+.012*grain)*38,0,1)[...,None]
            rgb+=weight*(sample('rubble',2)+np.array([43,39,31]))
        elif i==20:relief+=6*np.cos(14*np.pi*u+2*weather)
    elif i in (13,14,15,18):
        rgb+=sample('rubble',3).mean(2)[...,None]*(.24 if i!=18 else .44)
        relief+=2.5*fine
        if i in (13,15):
            margin=(u if i==13 else 1-u)
            relief-=8*np.exp(-((margin-.21-.021*weather)/.12)**2)
    im=Image.fromarray(np.uint8(np.clip(rgb+relief[...,None],0,255)))
    if i==1:
        pen=ImageDraw.Draw(im)
        for y,label in ((.30,'HAZARDOUS WASTE'),(.74,'COLLECTION AREA')):
            f=ImageFont.load_default(size=max(7,int(min(h*.13,w*1.48/len(label)))))
            pen.text((w*.5,h*y),label,fill=(56,45,29),font=f,anchor='mm')
    return im

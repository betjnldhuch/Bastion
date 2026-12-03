from pathlib import Path
import json
from PIL import Image
import numpy as np

def paint_sport(key,s,u,v,r,noise,fine):
    i=s['index'];c=np.array(s['color'],float)
    grain=noise(61);weather=noise(6)
    detail=4*fine+5*grain+5*weather
    if i in (1,10,14,16):
        blend=np.clip(2.3*(v-.28)+.18*weather+.13*grain,0,1)
        turf=np.array([109,135,53])
        other=np.array([85,87,62]) if i!=16 else np.array([66,67,62])
        if i==1:blend=np.ones_like(u)
        if i==16:blend=1-blend
        c=other+(turf-other)*blend[...,None]
        detail+=2.8*np.cos(2*np.pi*v*5)+3*fine
    elif i==0:
        # Half court, mapped twice by the mesh.
        lines=np.minimum.reduce([abs(v-.022),abs(v-.16),abs(v-.84),abs(v-.978),abs(u-.024),abs(u-.974)])
        service=(v>.16)&(v<.84)
        lines=np.minimum(lines,np.where(service,abs(u-.76),1))
        lines=np.minimum(lines,np.where(u<.76,abs(v-.50),1))
        a=np.clip(1-lines/.010,0,1)[...,None]
        c=c*(1-a)+np.array([231,224,184])*a
    elif i==2:
        arc=abs(np.hypot(u+.06,(v-.96)*.79)-.60)
        lane=np.where(u<.42,np.minimum(abs(v-.79),abs(v-.99)),1)
        line=np.minimum.reduce([arc,lane,abs(u-.035),abs(v-.05)])
        a=np.clip(1-line/.009,0,1)[...,None];c=c*(1-a)+np.array([216,195,131])*a
    elif i in (3,11,15):
        edge=np.minimum.reduce((u,1-u,v,1-v))
        c=np.zeros((*u.shape,3))+[214,219,214]
        stripe=np.minimum(abs(u-.31),abs(u-.69))
        target=((v>.40)&(v<.91)&(stripe<.015))|((u>.30)&(u<.70)&(abs(v-.40)<.018))
        c=np.where(((edge<.038)|target)[...,None],[157,52,45],c)
        if i==15:c=np.where(((v<.30)&(edge>.038))[...,None],[60,93,130],c)
    elif i==8:
        lines=np.minimum.reduce([abs(v-u),abs(v+u-1),abs(u-.25-.32*np.sin(np.pi*v)),abs(v-.25-.32*np.sin(np.pi*u))])
        detail-=45*np.exp(-(lines/.018)**2)
    return Image.fromarray(np.uint8(np.clip(c+detail[...,None],0,255)))

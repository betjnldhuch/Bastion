"""Industrial floor plates, carpet and inlaid stone for Bastion."""
import numpy as np
from PIL import Image

def paint_floor(key,s,u,v,r,noise,fine):
    base=np.asarray(s['color'],float)
    kind=s['finish']
    grit=noise(48)
    shade=4*fine+4*grit+6*noise(7)
    def seam(x):
        return np.minimum(x%1,1-x%1)
    if kind=='perforated':
        x=(16*u+.5*((16*v).astype(int)%2))%1-.5;y=(16*v)%1-.5
        shade-=50*np.exp(-(x*x+y*y)/.035)
        if key.endswith('floor1'):
            for tint in ([146,98,119],[102,117,162],[172,148,86]):
                a=np.clip((noise(7)+.35*grit-.48)*2,0,1)[...,None]
                base=base*(1-a)+np.array(tint)*a
    elif kind=='panel':
        shade-=27*np.exp(-(seam(u*3)/.016)**2)+22*np.exp(-(seam(v*2)/.017)**2)
        shade-=38*((u>.56)&(u<.76)&(v>.30)&(v<.43))
    elif kind=='deck':
        rails=(u<.18)|(u>.82)
        shade+=rails*(12-35*(np.cos(2*np.pi*v*15)>.27))
        shade-=25*np.exp(-(seam(v*3)/.03)**2)
        if key.endswith('2'):
            shade-=40*((abs((u*4)%1-.5)<.25)&(abs((v*9)%1-.5)<.26))
    elif kind=='squares':
        nx=5;ny=5
        shade+=r.uniform(-12,12,(ny,nx))[(v*ny).astype(int),(u*nx).astype(int)]
        shade-=9*np.exp(-(np.minimum(seam(u*nx),seam(v*ny))/.034)**2)
    elif kind=='woven':
        wave=np.cos(2*np.pi*u)*np.cos(2*np.pi*v)
        base=np.where((wave>.10)[...,None],[143,70,68],[186,155,122])
        shade+=19*np.cos(2*np.pi*9*(u+v))*np.cos(2*np.pi*9*(u-v))+4*fine
    elif kind=='runner':
        shade+=np.where(abs(u-.5)<.20,18,-10)+4*np.cos(2*np.pi*u*64)
    elif kind=='inset':
        rad=np.hypot((u*2)%1-.5,(v*2)%1-.5)
        shade-=85*np.exp(-((rad-.090)/.019)**2)
        shade+=25*(rad<.074)-9*np.exp(-(np.minimum(seam(u*2),seam(v*2))/.012)**2)
    else:
        shade+=4*noise(92)+4*fine
    return Image.fromarray(np.uint8(np.clip(base+shade[...,None],0,255)))

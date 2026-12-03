"""Painted drum hoops, tank plating, rust patches and pressed lids."""
import numpy as np
from PIL import Image

def render_tank(key,s,u,v,r,noise,fine):
    i=s['variant'];color=np.asarray(s['color'],float)
    grime=noise(6);wear=noise(44)
    tone=5*grime+3*wear+2*fine
    if i==8:
        radius=np.hypot(u-.5,v-.5)
        tone+=np.where(radius<.46,13*np.cos(radius*79)+18,-15)
    else:
        if i in (1,3,11,12):
            tone+=19*np.cos(2*np.pi*(u-.45))
            for at in (.12,.40,.76,.91):
                tone+=17*np.exp(-((v-at)/.012)**2)-13*np.exp(-((v-at-.016)/.014)**2)
        else:
            seam=np.minimum((u*2)%1,1-(u*2)%1)
            tone-=16*np.exp(-(seam/.019)**2)
            tone-=17*np.exp(-((v-.63)/.009)**2)
            tone+=5*np.sin(2*np.pi*(u*13+.4*grime))*(1-v)
        if i in (3,11):
            rust=np.clip((grime+.67*wear+.2)*1.8,0,1)[...,None]
            color=color*(1-rust)+np.array([133,79,46])*rust
        if i==15:color=np.where((v>.85)[...,None],[168,135,41],color)
        if i==1:color=np.where(((v>.33)&(v<.69))[...,None],[83,45,56],color)
    return Image.fromarray(np.uint8(np.clip(color+tone[...,None],0,255)))

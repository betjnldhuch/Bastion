"""Original metal panels, tread plates, fluted sheets and machinery faces."""
import numpy as np
from PIL import Image

def render_metal(key,s,u,v,r,noise,fine):
    c=np.array(s['color'],float)
    k=s['finish'];i=s['index']
    tone=5*noise(5)+3*noise(28)+2*fine
    def seam(x):
        return np.minimum(x%1,1-x%1)
    if k=='plate':
        edge=np.minimum.reduce((u,1-u,v,1-v))
        tone-=18*np.exp(-(edge/.012)**2)
        if i in (12,23,35,36):tone+=24*np.cos(2*np.pi*(v+.05*noise(4)))
        if i in (0,15,22,24,28):tone-=15*np.exp(-(seam(2*u)/.014)**2)
        if i in (10,23,24,31,36):
            for x in (.04,.96):
                for y in (.04,.96):tone-=38*np.exp(-((u-x)**2+(v-y)**2)/.00013)
    elif k=='tread':
        a=((u+v)*10)%1-.5;b=((u-v)*10)%1-.5
        tone+=33*np.exp(-(a/.33)**2-(b/.091)**2)-19*np.exp(-(a/.33)**2-((b-.10)/.09)**2)
        if i==2:c=np.where(((v>.80)&(((u+v)*5%1)<.48))[...,None],[148,127,61],c)
    elif k=='fluted':
        x=v if i==44 else u
        tone+=16*np.cos(2*np.pi*x*(7 if i==44 else 14))
        tone-=14*np.exp(-(seam(x*14)/.06)**2)
    elif k in ('hub','vent'):
        x=u-.5;y=v-.5;rad=np.hypot(x,y)
        tone+=28*np.cos(2*np.pi*v)-19*np.exp(-((rad-.45)/.016)**2)
        if k=='vent':tone+=np.where(rad<.4,24*np.sin(7*(np.arctan2(y,x)+rad*2))-18,0)
        else:
            for a in np.arange(8)*np.pi/4:
                tone-=30*np.exp(-((x-.40*np.cos(a))**2+(y-.40*np.sin(a))**2)/.00035)
    else:
        nx,ny=(8,10) if k=='solar' else (3,3)
        edge=np.minimum(seam(nx*u),seam(ny*v))
        tone+=np.exp(-(edge/.046)**2)*(56 if k=='solar' else -34)
        tone+=8*np.cos(2*np.pi*v*ny)
    return Image.fromarray(np.uint8(np.clip(c+tone[...,None],0,255)))

"""Paint glass, reflection and joinery in normalized facade coordinates."""
import numpy as np
from PIL import Image


def draw_glazing(spec,u,v,rng,noise,fine):
    cols,rows=spec["grid"]
    frame=np.asarray(spec["frame"],dtype=float)
    base=np.asarray(spec["glass"],dtype=float)
    xx,yy=u*cols,v*rows
    row,col=yy.astype(int),xx.astype(int)
    variation=rng.uniform(-8,8,(rows,cols))[row,col]
    haze=noise(4)
    reflected=8*np.cos(2*np.pi*(u+.16*v)) + 6*haze + variation
    if spec["blinds"]:
        reflected += 6*np.sin(2*np.pi*(27*v+.045*haze))
    else:
        reflected += 7*np.tanh(3*np.sin(2*np.pi*(v+.11*u+.10*haze))) + 3*noise(12)
    glass=base+reflected[...,None]+1.6*fine[...,None]
    if spec.get("spandrel"):
        mask=(yy%1)>.69
        panel=base*.69+7
        glass[mask]=panel+3*haze[mask,None]
    if spec.get("sill"):
        mask=v>spec["sill"]
        glass[mask]=frame+4*noise(18)[mask,None]
    # Normalise bar thickness in pixels so wide textures keep the same frame profile.
    h,w=u.shape
    dx=np.minimum(xx%1,1-xx%1)*w/cols
    dy=np.minimum(yy%1,1-yy%1)*h/rows
    dist=np.minimum(dx,dy)
    radius=max(.9,min(w/cols,h/rows)*spec["bar"])
    metal=frame+(.9*fine+5*np.cos(np.pi*dist/radius))[...,None]
    dark=np.exp(-((dist-radius-1)/1.2)**2)
    glass-=14*dark[...,None]
    amount=np.clip(radius+.5-dist,0,1)[...,None]
    return Image.fromarray(np.uint8(np.clip(glass*(1-amount)+metal*amount,0,255)))

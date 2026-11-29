"""Stair nosings, acoustic tiles and worn industrial coatings."""
import numpy as np
from PIL import Image


def draw_interior(spec,u,v,rng,noise,fine):
    base=np.array(spec["color"],dtype=float)
    dark=np.array(spec["dark"],dtype=float)
    light=np.array(spec["light"],dtype=float)
    style=spec["finish"]
    dirt=noise(9);grain=noise(69)
    detail=3*dirt+3*grain+2*fine
    pigment=base
    if style in ("panel","vent"):
        x,y=u*spec["cols"],v*spec["rows"]
        edge=np.minimum(np.minimum(x%1,1-x%1),np.minimum(y%1,1-y%1))
        detail-=28*np.exp(-(edge/.025)**2)
        detail+=rng.uniform(-5,5,(spec["rows"],spec["cols"]))[y.astype(int),x.astype(int)]
        if style=="vent":
            grille=(u>.78)&(u<.97)&(v>.035)&(v<.20)
            detail+=grille*(-31+12*np.cos(2*np.pi*v*84))
    elif style=="step":
        yy=(v*spec["rows"]+spec["offset"])%1
        ridge=np.exp(-((yy-.09)/.053)**2)
        groove=np.exp(-((yy-.17)/.046)**2)
        detail+=ridge*19-groove*31+(1-yy)*7
        if spec.get("stripe"):
            pigment=np.broadcast_to(base,(*v.shape,3)).copy()
            pigment[(yy>.10)&(yy<.32)]=light
    elif style=="perforated":
        r=(v*9).astype(int)
        x=(u*11+.5*(r%2))%1-.5;y=(v*9)%1-.5
        detail-=42*np.exp(-((x/.21)**2+(y/.21)**2))
        detail+=13*np.exp(-((x-.13)/.12)**2-((y-.12)/.12)**2)
    elif style=="peeling":
        coat=np.clip((.50*noise(6)+.38*noise(19)+.12*grain-.17)*7,0,1)
        pigment=base+(dark-base)*coat[...,None]
        detail+=12*np.sin(coat*np.pi)+4*grain
    elif style=="weave":
        detail+=5*np.cos(2*np.pi*83*u)*np.cos(2*np.pi*74*v)
    return Image.fromarray(np.uint8(np.clip(pigment+detail[...,None],0,255)))

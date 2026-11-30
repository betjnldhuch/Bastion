"""Original fabric awnings, roof ventilators and roofing finishes."""
import numpy as np
from PIL import Image
from roofing import render_roof

def render_urban_roof(name,spec,u,v,rng,noise,fine):
    kind=spec['type']
    if kind in ('membrane','slate','pantile','corrugated','standing'):
        return render_roof(name,spec,u,v,rng,noise,fine)
    color=np.asarray(spec['color'],float)
    shade=4*noise(6)+2*noise(39)+2*fine
    if kind=='fabric':
        folds=(u*5)%1
        shade+=6*np.cos(2*np.pi*folds)-9*np.exp(-(folds/.035)**2)-7*v**4
        if 'hem' in spec:
            color=np.where((v>.83)[...,None],spec['hem'],color)
        shade+=5*np.cos(2*np.pi*v*140)
    elif kind=='fan':
        x,y=u-.5,v-.50
        radius=np.hypot(x,y)
        blades=np.sin(7*(np.arctan2(y,x)+1.6*radius))
        shade+=np.where(radius<.41,-38+25*blades,0)+18*np.exp(-((radius-.415)/.017)**2)
        shade+=np.where(radius<.11,38-110*radius,0)
    elif kind=='grille':
        inside=np.minimum.reduce((u,1-u,v,1-v))>.07
        shade+=inside*(-16+12*np.cos(2*np.pi*v*18))
        shade+=16*np.exp(-(((u*5)%1-.5)/.07)**2)*inside
    else:
        shade-=15*np.exp(-((v-.69)/.009)**2)
        for x in (.045,.955):
            for y in (.06,.94):
                shade-=32*np.exp(-((u-x)**2+(v-y)**2)/.0001)
    return Image.fromarray(np.uint8(np.clip(color+shade[...,None],0,255)))

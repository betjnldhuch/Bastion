"""Tileable weathered stone, gravel and rock faces with staggered fractures."""
import numpy as np
from PIL import Image

def paint_quarry(key,s,u,v,r,noise,fine):
    kind=s['finish'];idx=s['index'];base=np.array(s['color'],float)
    coarse=noise(5);mid=noise(19); grit=noise(83)
    shade=6*coarse+5*mid+4*grit+3*fine
    def seam(x):
        return np.minimum(x%1,1-x%1)
    if kind in ('aggregate','cliff','turf') or idx==11:
        n=48 if kind=='aggregate' else 9 if kind=='cliff' else 12
        px=n*u+.18*mid;py=n*v+.19*mid
        if kind=='cliff':
            px+=2*np.sin(2*np.pi*v)+.6*coarse
            py+=.6*np.sin(2*np.pi*u)
        a=px.astype(int);b=py.astype(int)
        a=np.floor(px).astype(int);b=np.floor(py).astype(int)
        points=r.uniform(.18,.82,(n,n,2));tones=r.normal(0,13,(n,n))
        near=np.full(u.shape,9.);far=near.copy();tone=np.zeros_like(u)
        for dy in (-1,0,1):
            for dx in (-1,0,1):
                j=(b+dy)%n;i=(a+dx)%n
                dist=(a+dx+points[j,i,0]-px)**2+(b+dy+points[j,i,1]-py)**2
                closer=dist<near
                far=np.where(closer,near,np.minimum(far,dist))
                tone=np.where(closer,tones[j,i],tone)
                near=np.minimum(near,dist)
        gaps=np.sqrt(far)-np.sqrt(near)
        shade+=tone+9*(1-np.sqrt(near))-23*np.exp(-(gaps/.08)**2)
        if kind=='cliff':
            shade+=11*np.sin(2*np.pi*(8*v+u+coarse*.34))+10*mid
        if kind=='turf':
            pos=(1-u if idx==24 else u if idx==32 else 1-v)
            mix=np.clip((pos-.55)*5+.7*coarse+.48*mid,0,1)[...,None]
            base=base*(1-mix)+(np.array([94,101,61])+9*grit[...,None])*mix
    else:
        nx,ny=(3,2) if kind=='courses' else (2,2)
        row=(v*ny).astype(int);xx=u*nx+(.5*(row%2) if kind=='courses' else 0)
        shade+=r.normal(0,6,(ny,nx))[row,xx.astype(int)%nx]
        shade-=20*np.exp(-(np.minimum(seam(xx),seam(v*ny))/.036)**2)
    return Image.fromarray(np.uint8(np.clip(base+shade[...,None],0,255)))

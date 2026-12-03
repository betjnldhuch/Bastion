"""Diffuse materials shared by public works, depots and sidewalks."""
import numpy as np
from PIL import Image
def draw_shared(key,s,u,v,r,noise,fine):
    i=s['index']; c=np.array(s['color'],float)
    coarse=noise(4); mid=noise(17); grit=noise(67)
    t=7*coarse+4*mid+3*grit+2*fine
    def seam(z):return np.minimum(z%1,1-z%1)
    if i==1:
        x=u*12;y=v*12
        flip=(np.floor(x)+np.floor(y))%2
        across=(x%1-.5)+np.where(flip,.95,-.95)*(y%1-.5)
        lo=np.hypot(across*5,(y%1-.5)*2.6)
        t+=np.where(lo<.87,15-15*across*8,0)
    elif i in (0,2,3,14,16,27,28,34,38):
        t+=5*mid+4*grit
        if i in (0,2,27,34): t-=7*np.exp(-(seam(v*(2 if i==0 else 1))/.016)**2)
        if i in (0,14): t+=2*np.sin(u*225+mid)
        if i==27:t-=np.where((seam(u*3+.13)<.016)&(seam(v*2+.21)<.018),24,0)
    elif i in (8,19,31):
        t+=9*grit+4*fine
        if i!=8:t+=np.where(fine>1.5,13+4*coarse,0)
    elif i in (5,12,15):
        t+=9*np.cos(v*2*np.pi)
        if i==5:
            t-=30*np.exp(-(seam(v)/.03)**2)
            for x in (.085,.915):
                t-=27*np.exp(-((u-x)/.018)**2)*(seam(v*3+.24)<.065)
        else:t-=21*np.exp(-((v-.49)/.018)**2)
    elif i in (6,9,22):
        if i==6:
            c=np.where((v<.033)[...,None],[162,146,83],c)
            t-=18*np.exp(-((v-.50-.025*mid)/.009)**2)
        elif i==9:c=np.where((v<.54)[...,None],[193,151,47],[120,99,54])
        else:
            c=np.where((u>.58)[...,None],[139,128,106],c)
            t-=17*np.exp(-((u-.55-.015*coarse)/.011)**2)
    elif i in (7,29):
        t+=18*np.sin(u*11+.7*np.sin(v*4))+12*np.cos(u*21)
    elif i==11:
        stain=np.maximum(0,noise(38)+.12)*np.exp(-seam(v)*9)
        c=c+stain[...,None]*np.array([14,-20,-39])
    elif i in (23,30,35):
        if i==23:
            row=np.floor(v*19);j=np.minimum(seam(v*19),seam(u*8+.5*row))
            t-=15*np.exp(-(j/.06)**2)
        else:
            t-=22*np.exp(-(seam(v*(13 if i==30 else 18))/.09)**2)
            t+=3*np.sin(v*190+mid)
    elif i==41:
        d=np.minimum.reduce([seam(u*2),seam(v*2),abs(u+v-1)])
        t-=12*np.exp(-(d/.01)**2)
    return Image.fromarray(np.uint8(np.clip(c+t[...,None],0,255)))

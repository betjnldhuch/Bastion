"""Street drainage hardware and building ventilation panels."""
import numpy as np
from PIL import Image

def draw_vent(key,s,u,v,r,noise,fine):
    idx=s["index"]
    base=np.broadcast_to(np.asarray(s["color"],float),(*u.shape,3)).copy()
    relief=7*noise(6)+3*noise(32)+3*fine
    def paint(mask,color):
        base[mask]=color
    def fan(cx,cy,rx,ry):
        x=(u-cx)/rx
        y=(v-cy)/ry
        radius=np.hypot(x,y)
        angle=np.arctan2(y,x)
        disk=radius<1
        paint(disk,[50,51,45])
        paint(disk & (np.cos(7*angle-2.1*radius)>.20),[141,139,122])
        paint(disk & ((np.abs(np.sin(12*angle))<.052)|(np.abs((radius*8)%1-.5)<.052)),[85,85,75])
        paint((radius<.19)|((radius>.95)&(radius<1.03)),[102,99,86])
    if idx==0:
        fan(.5,.49,.45,.46)
    elif idx==1:
        hole=np.hypot((u-.21)/.05,(v-.28)/.083)
        paint(hole<1,[26,28,27])
        relief-=((v>.28)*np.exp(-((u-.21)/.02)**2)*24)
    elif idx==2:
        relief-=12*np.exp(-((u*12%1-.52)/.115)**2)
        relief-=np.maximum(noise(12)+.5,0)*30*(1-v)
    elif idx==3:
        paint(v>.48+.44*u,[102,95,80])
        fan(.87,.65,.104,.105)
    elif idx==6:
        rows=np.floor(v*27)
        mortar=((v*27%1)<.075)|(((u*13+rows*.5)%1)<.037)
        relief+=np.where(mortar,14,-2)
        opening=(abs(u-.50)<.25)&(v>.17+.11*((u-.5)/.25)**2)&(v<.53)
        paint(opening,[64,60,53])
        relief+=opening*(np.cos(v*230)*10)
    elif idx==8:
        fan(.20,.51,.15,.36)
        paint((u>.59)&(u<.74),[106,109,101])
        relief+=((u>.59)&(u<.74))*13*np.cos(v*112)
        paint((u>.93)&(v<.25),[197,155,74])
    elif idx==9:
        x=u-.5;y=v-.5;radius=np.hypot(x,y);ang=np.arctan2(y,x)
        paint((radius>.18)&(radius<.49)&(np.abs(np.sin(18*ang))>.45)&(np.abs((radius*11)%1-.5)>.10),[47,49,48])
        relief-=np.exp(-((radius-.19)/.011)**2)*23
    return Image.fromarray(np.uint8(np.clip(base+relief[...,None],0,255)))

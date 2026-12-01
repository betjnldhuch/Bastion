"""Packing cases, pallet boards and strapped freight for world props."""
import numpy as np
from PIL import Image,ImageDraw,ImageFont

def draw_case(key,s,u,v,r,noise,fine):
    idx=s['index'];h,w=u.shape
    base=np.array(s['color'],float)
    grid=2 if idx in (1,2,4,5,13) else 1
    x=u*grid%1;y=v*(1 if idx==1 else grid)%1
    edge=np.minimum.reduce([x,1-x,y,1-y])
    light=8*noise(5)+5*noise(32)+3*fine
    if idx in (0,1,2,3,4,7,11):
        boards=4 if idx==3 else 6
        phase=y*boards
        light+=4*np.sin(np.floor(phase)*2.37)+2*np.sin(133*y+4*np.sin(11*x)+2*noise(9))
        light-=28*np.exp(-((phase%1)/.056)**2)
        if idx!=3:
            frame=(edge<.068)
            if idx==2:frame|=(abs(x-y)<.05)
            light+=np.where(frame,14,-2)
            light-=21*np.exp(-((edge-.068)/.011)**2)
            nail=((abs(x-.034)<.009)|(abs(x-.965)<.009))&(abs(y*5%1-.5)<.042)
            light-=nail*47
    elif idx in (8,9,10,5,6):
        light+=2.5*np.sin(v*740)+3*np.cos(x*64)
        light-=18*np.exp(-(edge/.016)**2)
        if idx in (8,9,10):
            strip=abs(x-.5)<(.036 if idx==8 else .045)
            if idx==10:strip&=(y<.22)|(y>.78)
            light+=np.where(strip,29,0)
    elif idx in (12,13,14):
        strap=(edge<.045)
        if idx==12:
            strap|=(np.minimum((x+y)*4%1,(x-y)*4%1)<.065)
        elif idx==14:
            strap|=(x*7%1<.04)|(y*4%1<.05)
        light-=np.where(strap,32,0)
        light+=3*np.sin(160*x+6*noise(13))
    im=Image.fromarray(np.uint8(np.clip(base+light[...,None],0,255)))
    if idx in (0,1,4,5,6,9,11):
        pen=ImageDraw.Draw(im)
        for row in range(1 if idx==1 else grid):
            for col in range(grid):
                width=w/grid;height=h/(1 if idx==1 else grid)
                left=col*width+.17*width;top=row*height+.38*height
                font=ImageFont.load_default(size=max(8,int(min(width,height)*.062)))
                pen.text((left,top),'BST  /  CARGO',font=font,fill=tuple(np.clip(base*.60,0,255).astype(int)))
                pen.line((left,top+.09*height,left+.44*width,top+.09*height),fill=tuple(np.uint8(base*.65)),width=max(1,int(width*.004)))
    return im

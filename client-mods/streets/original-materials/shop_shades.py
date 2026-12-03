"""Original storefront awnings, roller shutters and printed canvas."""
import numpy as np
from PIL import Image, ImageDraw, ImageFont

def draw_shade(key,s,u,v,r,noise,fine):
    idx=s["index"];h,w=u.shape
    c=np.broadcast_to(np.array(s["color"],float),(*u.shape,3)).copy()
    tone=4*noise(4)+2*noise(45)+1.8*fine
    def paint(mask,color): c[mask]=color
    if idx==0:
        band=np.minimum((v*4).astype(int),3)
        palette=np.array([[87,166,169],[163,82,76],[77,97,133],[179,154,67]])
        c=np.where((u*8%1<.52)[...,None],palette[band],[224,219,208])
    elif idx in (1,5):
        tone+=14*np.cos(v*53)+6*np.sin(u*40)
        paint(v>.73,[72,64,58])
        if idx==1:paint(v<.27,[154,88,62])
        else:paint(v<.19,[76,70,57])
    elif idx in (2,4,9,11,13):
        tone+=9*np.cos(v*270)+3*np.cos(v*540)
        panels=np.minimum((u*4).astype(int),3)
        if idx==13:c=np.array([[125,122,95],[103,115,132],[99,131,121],[160,159,151]])[panels]
        tone-=20*np.exp(-(np.minimum(u*3%1,1-u*3%1)/.035)**2)
    elif idx==8:
        fold=np.sqrt(np.abs(u-.5))*1.25
        tone+=13*np.cos(26*(v-fold))+10*np.cos(17*(v-fold))
    elif idx==14:
        arch=np.maximum(0,1-((u*2%1-.5)/.45)**2)**.5
        paint(v>.90-.26*arch,[95,100,101])
    elif idx==10:
        paint(v<.54,[193,181,164]);paint((v<.54)&(v*12%1<.48),[142,77,69]);paint((v<.54)&(u<.35),[57,74,95])
    elif idx==17:
        paint(v<.16,[147,57,46]);paint((v>.18)&(v<.58),[192,166,113]);paint(v>.62,[76,86,99])
    else:
        tone+=3*np.cos(u*130)+4*np.cos(v*15)
        tone-=12*np.exp(-((v-.91)/.017)**2)
    im=Image.fromarray(np.uint8(np.clip(c+tone[...,None],0,255)))
    pen=ImageDraw.Draw(im)
    if idx in (2,4,11):
        for stroke in range(8):
            x0=r.uniform(.02,.88);y0=r.uniform(.28,.74)
            x=x0+np.linspace(0,.12,31)
            y=y0+.10*np.sin(np.linspace(0,5,31)+stroke)+.04*np.cos(np.linspace(0,8,31))
            pen.line([(int(a*w),int(b*h)) for a,b in zip(x,y)],fill=[(62,68,70),(128,84,81),(93,122,129)][stroke%3],width=max(1,w//130))
    labels={3:('SUNSET INN',.28),6:('PACIFIC SOUND',.64),10:('BASTION SUPPLY',.68),12:('ORANGE MARKET',.50),15:('Bell & Finch',.69),16:('LOOM',.47),17:('FESTIVAL GOODS',.72)}
    if idx in labels:
        label,mid=labels[idx];font=ImageFont.load_default(size=max(8,int(min(h*.19,w*1.15/len(label)))))
        pen.text((w*.5,h*mid),label,font=font,anchor='mm',fill=(44,53,80) if idx==16 else (238,216,172),stroke_width=max(0,w//450),stroke_fill=(67,50,44))
    return im

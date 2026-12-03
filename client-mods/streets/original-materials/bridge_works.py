"""Original bridge-deck, tunnel lining and road-closure materials."""
import numpy as np
from PIL import Image,ImageDraw,ImageFont
def draw_bridge(key,s,u,v,r,noise,fine):
    i=s['index'];base=np.array(s['color'],float);h,w=u.shape
    c=np.broadcast_to(base,(h,w,3)).copy()
    weather=noise(6);grain=noise(37);tone=5*weather+4*grain+3*fine
    def seam(x):return np.minimum(x%1,1-x%1)
    if i in (0,1,5):
        rows=3 if i==1 else 2;phase=v*rows+.17
        tone-=19*np.exp(-(seam(phase)/.024)**2)
        tone-=8*np.exp(-(seam(u*2+.5*np.floor(phase))/.014)**2)
        if i!=5:tone-=12*np.maximum(0,noise(19)+.4)*np.exp(-(phase%1)*2)
    elif i==2:
        x=u*3%1
        c[:]=[44,60,51]
        frame=(np.minimum(x,1-x)<.052)|(abs(v-.16)<.032)|(abs(v-.87)<.032)
        c[frame]=[126,127,120]
        tone+=np.where((x>.43)&(x<.55)&(v<.85),6,0)
    elif i==3:tone+=27*np.cos(2*np.pi*u)+8*np.cos(4*np.pi*u)
    elif i==4:tone+=30*np.cos(2*np.pi*u*6)+8*np.cos(4*np.pi*u*6)
    elif i==8:
        c[(abs(u-.18)<.055)|(abs(u-.82)<.055)]=[68,66,63]
        tone+=4*grain
    elif i==9:
        c[:]=[194,187,170];c[(np.minimum.reduce([u,v,1-u,1-v])<.066)]=[136,67,52]
    elif i==7:c[(np.minimum.reduce([u,v,1-u,1-v])<.033)]=[202,138,84]
    im=Image.fromarray(np.uint8(np.clip(c+tone[...,None],0,255)))
    captions={6:['YOU FOUND','THE QUIET SPOT.'],7:['CAUTION','BRIDGE','CLOSED'],9:['ROAD CLOSED','TUNNEL WORK','USE DETOUR']}
    if i in captions:
        pen=ImageDraw.Draw(im);lines=captions[i]
        for n,line in enumerate(lines):
            size=max(8,int(min(w*1.38/len(line),h*.17)))
            pen.text((w*.5,h*(.5+(n-(len(lines)-1)/2)*.22)),line,anchor='mm',font=ImageFont.load_default(size=size),fill=(93,51,44) if i==9 else (239,220,191))
    return im

"""Painted exterior panels and sash windows of the waterfront and pier."""
import numpy as np
from PIL import Image, ImageDraw, ImageFont

def draw_boardwalk(key,s,u,v,r,noise,fine):
    i=s['index'];h,w=u.shape;base=np.asarray(s['color'],float)
    rgb=np.broadcast_to(base,(h,w,3)).copy()
    tone=4*noise(5)+3*noise(33)+2*fine
    def box(x,y,a,b):return (u>=x)&(u<a)&(v>=y)&(v<b)
    def seam(x):return np.minimum(x%1,1-x%1)
    def sash(x,y,a,b,arch=False):
        dx=a-x;dy=b-y
        head=y+.23*dy*(1-np.sqrt(np.maximum(0,1-((u-(x+a)/2)/(.5*dx))**2))) if arch else y
        mask=box(x,y,a,b)&(v>=head)
        rgb[mask]=base*.78
        pane=mask&(u>x+.07*dx)&(u<a-.07*dx)&(v>head+.055*dy)&(v<b-.055*dy)
        rgb[pane]=np.clip(base*.48+[1,9,13],0,255)
        tone[pane]+=5*np.cos(4*u[pane]+3*v[pane])
        rgb[box(x,y+.51*dy,a,y+.54*dy)]=base*.72
    groups={2:(3,1,.09),3:(3,1,.29),7:(3,1,.24),9:(3,2,.14),10:(3,1,.17),17:(1,1,.12),26:(2,1,.23),27:(2,1,.27),32:(2,1,.45),34:(1,1,.18),38:(2,1,.36),43:(1,1,.25),55:(2,2,.23),57:(2,1,.12),58:(3,1,.17),67:(2,1,.27),68:(2,1,.30),69:(2,1,.16),70:(1,1,.20),71:(1,1,.11),72:(2,1,.13)}
    if i in groups:
        nx,ny,start=groups[i]
        for row in range(ny):
            for col in range(nx):
                margin=.13 if nx>1 else .20
                sash((col+margin)/nx,(row+start)/ny,(col+1-margin)/nx,(row+.87)/ny,i in (10,26,27,34,38,69,70,71,72))
        if i in (3,7,10,38,67,68):tone-=13*np.exp(-((v-.115)/.013)**2)
    elif i in (0,1,5,22,35,37,52):
        if i in (0,22,52):
            tone-=18*np.exp(-((u-.5)/.012)**2)
            for x in (.24,.75):
                if i==22:
                    for y in (.14,.55):sash(x-.14,y,x+.14,y+.29)
                elif i==52:sash(x-.19,.26,x+.19,.56)
                else:rgb[box(x-.05,.13,x+.05,.30)]=[184,185,177]
        elif i==1:tone-=20*np.exp(-(seam(v*9)/.08)**2)
        elif i==35:tone-=17*np.exp(-(seam(u*8)/.08)**2)
        else:sash(.12,.12,.88,.91)
    elif i in (8,14,15,16,18,19,20,21,24,25,29,31,33,36,39,40,41,53,54,60):
        if i in (14,29,40,41):tone-=12*np.exp(-(seam(v*(9 if i==14 else 15))/.055)**2)
        if i in (8,19,21):tone-=10*np.exp(-(seam(u*3+.5*np.floor(v*7))/.045)**2)
        if i in (15,24,33,39,54):tone-=14*np.exp(-((v-.92)/.025)**2)
        if i==25:rgb[box(.1,.56,.90,.76)]*=.81
        if i==31:
            for x in (.05,.90):rgb[box(x,.46,x+.04,.89)]*=.72
        if i==36:
            band=(v>.36)&(v<.73);pattern=(np.floor(v*6)+np.floor(u*4))%2==0
            rgb[band&pattern]=[66,49,51]
        if i==60:tone-=18*(v**3)*np.maximum(noise(43)+.6,0)
    im=Image.fromarray(np.uint8(np.clip(rgb+tone[...,None],0,255)))
    labels={23:('HARBOR REALTY','SALES & LEASING'),44:('MAXIMUM HEADROOM',),46:('CARAMEL CORN',),47:('FRIED DOUGH',),48:('COLD DRINKS',),56:('PIER AUTO REPAIR',),63:('JUMBO',),64:('CORN DOGS',),66:('BOARDWALK','CORN DOGS')}
    if i in labels:
        pen=ImageDraw.Draw(im);bg,fg=((230,216,183),(138,62,43)) if i in (23,46,48,56) else ((203,153,64),(121,55,44))
        if i==44:bg,fg=(192,160,62),(55,55,46)
        pen.rectangle((1,1,w-2,h-2),fill=bg,outline=fg,width=max(2,min(w,h)//40))
        lines=labels[i]
        for j,line in enumerate(lines):
            sz=max(6,int(min(h*.72/len(lines),w*1.5/len(line))))
            pen.text((w*.5,h*(j+.5)/len(lines)),line,anchor='mm',font=ImageFont.load_default(size=sz),fill=fg)
    return im

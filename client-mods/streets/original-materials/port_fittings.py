"""Painted steel plating, hatches and interior panels for the harbour."""
import numpy as np
from PIL import Image, ImageDraw, ImageFont

def draw_port(key,s,u,v,r,noise,fine):
    idx=s['index'];h,w=u.shape
    base=np.array(s['color'],float)
    c=np.broadcast_to(base,(h,w,3)).copy()
    weather=noise(7);grain=noise(43);tone=4*weather+4*grain+2.6*fine
    def seam(z):return np.minimum(z%1,1-z%1)
    def rect(x0,y0,x1,y1):return (u>=x0)&(u<=x1)&(v>=y0)&(v<=y1)
    def rim(x0,y0,x1,y1,width):
        return rect(x0,y0,x1,y1)&~rect(x0+width,y0+width,x1-width,y1-width)
    if idx in (0,5,12):
        bounds=(.38,.30,.70,.96) if idx!=12 else (.23,.045,.76,.85)
        a,b,d,e=bounds
        c[rim(a,b,d,e,.012)]*=.69
        tone-=7*np.exp(-((v-(.255 if idx!=12 else .72))/.006)**2)
        if idx==12:c[rect(.47,.14,.60,.28)]=[71,75,68]
        else:c[np.hypot(u-.52,v-.405)<.044]=base*.42
        for y in (.38,.76):
            c[rect(d-.01,y,d+.016,y+.033)]=base*.62
    elif idx==1:
        x=u*15;y=v*16;d=np.hypot((x+.5*(np.floor(y)%2))%1-.5,y%1-.5)
        tone-=47*np.exp(-(d/.155)**2)
        tone+=9*np.exp(-((d-.19)/.07)**2)
    elif idx in (2,6):
        t=np.minimum(u,1-u)
        tone-=22*np.exp(-t/.10)+9*np.exp(-((t-.235)/.015)**2)
        tone-=13*np.exp(-(seam(v+.06)/.025)**2)
    elif idx==3:
        tone-=26*np.exp(-(seam(v*2)/.032)**2)+20*np.exp(-(seam(u*2)/.026)**2)
        tone-=np.where(v>.5,24,0)
        tone-=18*np.maximum(0,noise(29)+.25)*np.exp(-seam(v*2)*7)
    elif idx in (4,11,13,14,15):
        tone+=5*np.cos(2*np.pi*u*(6 if idx==11 else 12))
        for y in ((.13,.60) if idx==4 else (.11,.89)):
            tone-=13*np.exp(-((v-y)/.013)**2)
        if idx==11:tone-=20*np.exp(-(seam(u*4+.14)/.075)**2)
        if idx==13:c[rect(.17,.36,.83,.46)]=[219,220,210]
    elif idx==7:
        tone-=15*((seam(u*7)<.09)|(seam(v*12)<.08))
        c[rect(.46,.17,.53,.82)]=[192,203,163]
    elif idx==8:
        tone-=11*rim(.03,.07,.97,.94,.036)
        c[rect(.08,.27,.24,.79)]=base*.48;c[rect(.31,.47,.55,.80)]=base*.62
    elif idx==9:
        tone-=15*((seam(u*2)<.012)|(seam(v*2+.28)<.014))
        for x in (.32,.84):c[rect(x,.11,x+.055,.245)]=[194,197,159]
    im=Image.fromarray(np.uint8(np.clip(c+tone[...,None],0,255)))
    if idx in (13,15):
        pen=ImageDraw.Draw(im)
        for label,cy,sz in ([('BSC 27-PR',.41,.085)] if idx==13 else [('BASTION',.35,.13),('PORT FREIGHT',.54,.087)]):
            pen.text((w*.5,h*cy),label,font=ImageFont.load_default(size=max(8,int(min(h*sz,w*1.2/len(label))))),anchor='mm',fill=(42,49,55) if idx==13 else (193,192,172))
    return im

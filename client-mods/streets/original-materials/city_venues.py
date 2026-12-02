"""Original venue signage, playing field and stadium facade."""
import numpy as np
from PIL import Image, ImageDraw, ImageFont

def draw_venue(key,s,u,v,r,noise,fine):
    i=s['index'];h,w=u.shape
    rgb=np.broadcast_to(np.asarray(s['color'],float),(h,w,3)).copy()
    tone=4*noise(5)+3*noise(37)+2*fine
    if i==0:
        tone+=6*noise(10)-6*np.cos(2*np.pi*v)
    elif i==1:
        tone+=np.where((u*4%1)<.50,6,-6)+5*noise(63)+3*fine
    elif i==2:
        rgb[u>.76]=[213,208,188];rgb[(u<.76)&(v>.83)]=[211,196,166]
        tone+=12*np.sin(np.pi*(u+v))
    elif i==3:
        roof=(v<.51)&(v>.08+abs(u-.5)*.69)
        rgb[roof]=[94,103,106]
        tone+=roof*6*np.cos(u*240)
        rgb[(v>.53)&(u*9%1>.18)&(u*9%1<.82)]=[142,93,76]
        rgb[(v>.57)&(v<.64)]=[166,167,157]
    elif i==5:
        rgb[:]=[44,52,47];rgb[v<.21]=[217,215,189]
        tone+=2*np.cos(u*172)*np.cos(v*160)
    im=Image.fromarray(np.uint8(np.clip(rgb+tone[...,None],0,255)))
    pen=ImageDraw.Draw(im)
    def lettering(x,y,label,height,width,color):
        sz=max(5,int(min(h*height,w*width*1.42/max(1,len(label)))))
        pen.text((w*x,h*y),label,anchor='mm',font=ImageFont.load_default(size=sz),fill=color)
    if i==2:
        for y,word in ((.32,'SUNSET'),(.55,'LANES')):
            lettering(.38,y,word,.18,.71,(243,222,184))
        lettering(.38,.91,'ENTRANCE',.095,.66,(71,49,44))
        for j,letter in enumerate('BOWL'):lettering(.88,.16+j*.21,letter,.17,.18,(144,67,47))
    elif i==4:
        for j,word in enumerate(('SPRINKLERS','THROUGHOUT','BUILDING')):
            lettering(.5,.23+j*.27,word,.16,.91,(244,229,204))
    elif i==5:
        lettering(.5,.11,'BASTION BALLPARK',.13,.94,(48,65,68))
        for j,label in enumerate(('BALL','STRIKE','OUT','HIT')):
            x=.125+.25*j
            lettering(x,.36,label,.075,.23,(199,197,171))
            lettering(x,.52,('1','2','2','4')[j],.20,.18,(215,187,72))
        for x,label,val in ((.22,'HOME','8'),(.75,'GUEST','7')):
            lettering(x,.74,label,.08,.38,(199,197,171))
            lettering(x,.88,val,.17,.30,(215,187,72))
    return im

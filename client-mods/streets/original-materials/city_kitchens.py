"""Diffuse faces for sinks, kitchen equipment and metal service grilles."""
import numpy as np
from PIL import Image, ImageDraw, ImageFont

def draw_kitchen(key,s,u,v,r,noise,fine):
    i=s['index'];h,w=u.shape;base=np.array(s['color'],float)
    rgb=np.broadcast_to(base,(h,w,3)).copy()
    relief=4*noise(4)+2*noise(37)+2*fine+5*np.cos(2*np.pi*(u+.12*v))
    def box(x,y,a,b):return (u>x)&(u<a)&(v>y)&(v<b)
    def trim(x,y,a,b):
        rgb[box(x,y,a,b)&~box(x+.012,y+.012,a-.012,b-.012)]*=.63
    if i==2:
        for cx in (.275,.73):
            d=(abs((u-cx)/.215)**4+abs((v-.55)/.35)**4)**.25
            rgb[d<1]*=.76
            relief+=20*np.exp(-((d-.97)/.055)**2)-25*np.exp(-((d-.84)/.08)**2)
            drain=np.hypot((u-cx)*w/h,v-.63)
            rgb[drain<.023]=[54,56,54]
        trim(.015,.015,.985,.985)
    elif i==3:
        trim(.035,.10,.965,.92);trim(.13,.19,.75,.80)
        rgb[box(.22,.32,.68,.70)]=[65,60,56]
        rgb[box(.82,.21,.905,.77)]=[67,61,58]
        for j in range(7):rgb[box(.835,.30+j*.055,.898,.321+j*.055)]=[156,149,142]
    elif i==4:
        trim(.025,.07,.735,.93);rgb[box(.665,.36,.687,.62)]=[104,101,101]
        rgb[box(.80,.07,.96,.92)]*=.76
    elif i==5:
        trim(.16,.06,.98,.93);relief+=15*u-8*v
        rgb[box(.88,.11,.947,.142)]=[69,69,66]
    elif i==6:
        rad=np.hypot((u-.5)/.475,(v-.5)/.475)
        rgb[:]=[194,200,194];rgb[rad<1]=[75,83,81];rgb[rad<.49]=[43,47,46]
        angular=np.arctan2(v-.5,u-.5)
        rgb[(rad>.80)&(rad<.90)&(abs(np.sin(angular*14))<.14)]=[210,209,195]
        rgb[(rad<.44)&(abs(u-.5)<.012)&(v<.5)]=[192,189,172]
    elif i==7:
        trim(.08,.32,.93,.87);trim(.12,.38,.88,.69);rgb[box(.14,.37,.87,.40)]=[89,85,79]
    elif i in (0,8):
        x,y,a,b=(.56,.05,.98,.47) if i==0 else (.12,.10,.88,.77)
        mask=box(x,y,a,b)
        grid=(abs(np.sin((u+v)*np.pi*14))<.26)|(abs(np.sin((u-v)*np.pi*14))<.26)
        rgb[mask&~grid]=[54,54,49];trim(x,y,a,b)
        if i==0:
            trim(.02,.03,.49,.95)
            relief+=box(.035,.055,.47,.93)*9*np.cos(u*145)
    im=Image.fromarray(np.uint8(np.clip(rgb+relief[...,None],0,255)))
    if i==0:
        pen=ImageDraw.Draw(im);pen.rectangle((int(.55*w),int(.49*h),int(.98*w),int(.57*h)),fill=(196,188,162))
        pen.text((int(.765*w),int(.53*h)),'EXIT ONLY',anchor='mm',font=ImageFont.load_default(size=max(6,int(min(h*.048,w*.057)))),fill=(65,61,53))
    return im

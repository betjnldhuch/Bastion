"""Original HVAC, generator and instrument faces for service buildings."""
import numpy as np
from PIL import Image, ImageDraw, ImageFont

def draw_equipment(key,s,u,v,r,noise,fine):
    i=s['index'];h,w=u.shape;base=np.array(s['color'],float)
    t=3*noise(6)+2*noise(48)+2*fine
    c=np.broadcast_to(base,(h,w,3)).copy()
    def box(x,y,a,b):return (u>x)&(v>y)&(u<a)&(v<b)
    def panel(x,y,a,b):
        t[box(x,y,a,b)&~box(x+.006,y+.007,a-.006,b-.007)]-=34
    def fan(x,y,rx,ry):
        dx=(u-x)/rx;dy=(v-y)/ry;rad=np.hypot(dx,dy);ang=np.arctan2(dy,dx)
        disk=rad<1
        c[disk]=[48,54,54]
        c[disk&(np.sin(6*ang+2.7*rad)>.0)]=base*.72
        wire=disk&((abs(np.sin(14*ang))<.065)|(abs((rad*10)%1-.52)<.062))
        c[wire]=base*.87
        c[(rad<.16)|((rad>.96)&(rad<1.02))]=base*.81
    def grille(x,y,a,b,n,vertical=False):
        mask=box(x,y,a,b);panel(x-.007,y-.009,a+.007,b+.009)
        axis=(u-x)/(a-x) if vertical else (v-y)/(b-y)
        wave=np.cos(2*np.pi*axis*n)
        c[mask]=np.clip(base*.69+(28*wave[mask])[...,None],12,235)
    def lamp(x,y,radius,on):
        d=np.hypot((u-x)*w/h,v-y)
        c[d<radius]=[49,54,52]
        c[d<radius*.68]=[144,206,109] if on else [67,71,67]
    if i in (0,5,17,18,22):
        if i==0:fan(.34,.52,.24,.36);panel(.62,.10,.96,.91)
        elif i==5:fan(.20,.24,.17,.21);grille(.05,.55,.46,.91,12,True);panel(.51,.52,.96,.93)
        elif i==17:
            for y in (.25,.73):fan(.34,y,.27,.23)
            panel(.69,.06,.95,.90)
        elif i==18:fan(.33,.51,.25,.38);panel(.65,.09,.95,.93)
        else:fan(.68,.51,.18,.37);grille(.06,.09,.19,.89,20);panel(.27,.10,.47,.88)
    elif i in (2,4,8,10,15,16):
        if i==4:grille(.20,.09,.66,.32,8);panel(.69,.09,.93,.32)
        elif i==10:grille(.11,.36,.88,.83,19,True);grille(.13,.38,.86,.81,14)
        elif i in (2,8):
            for j in range(4 if i==2 else 5):
                n=4 if i==2 else 5
                x=.065+j*.87/n
                grille(x,.10,x+.81/n,.88,36)
        elif i==15:grille(.04,.09,.97,.68,8)
        else:
            for j in range(3):grille(.05+j*.31,.15,.33+j*.31,.71,7)
    elif i==1:
        for x in (.03,.52):
            c[box(x,.08,x+.45,.92)]=[49,75,63]
            panel(x,.08,x+.45,.92)
            t+=box(x,.64,x+.45,.88)*4
    elif i in (6,7,12,13,19):
        panel(.06,.12,.93,.88)
        if i in (6,13):
            for j in range(3):panel(.12+j*.24,.30,.32+j*.24,.80)
        if i in (7,12):lamp(.46,.31,.025,False)
    elif i in (9,11):
        if i==11:
            for y in (.22,.51,.81):lamp(.77,y,.09,True)
            for y in (.23,.77):lamp(.31,y,.105,False)
        else:
            for x,y,d in ((.72,.20,.15),(.80,.65,.095),(.80,.86,.075),(.23,.53,.065)):
                dd=np.hypot((u-x)*w/h,v-y);c[dd<d]=[44,56,65];c[dd<d*.76]=[183,179,155]
                t-=np.where((abs(v-y+.57*(u-x))<.009)&(dd<d*.65),63,0)
            for j in range(5):lamp(.13+j*.063,.37,.014,j%2==0)
    im=Image.fromarray(np.uint8(np.clip(c+t[...,None],0,255)));p=ImageDraw.Draw(im)
    def text_at(x,y,st,sz,col):
        p.text((w*x,h*y),st,anchor='mm',font=ImageFont.load_default(size=max(7,int(min(h*sz,w*1.25/len(st))))),fill=col)
    if i==3:
        for row,word in enumerate(('BST ELECTRIC','NORTH LINE','BAY WORKS')):
            text_at(.50,.18+row*.33,word,.16,[(147,60,49),(71,79,79),(65,72,76)][row])
    if i==14:
        p.polygon([(w*.5,h*.07),(w*.94,h*.89),(w*.06,h*.89)],fill=(231,196,57),outline=(43,44,39),width=max(2,w//24))
        p.polygon([(w*.52,h*.25),(w*.38,h*.54),(w*.49,h*.54),(w*.45,h*.73),(w*.63,h*.43),(w*.52,h*.44)],fill=(43,44,39))
    if i in (6,7,12,13,19):text_at(.51,.20,'BST  04',.039,(64,68,66))
    if i in (20,21):
        p.pieslice((w*.10,h*.09,w*.88,h*.76),180,360,fill=(188,193,182),outline=(54,61,60),width=max(2,w//55))
        p.line((w*.49,h*.42,w*.34,h*.21),fill=(88,58,51),width=max(2,w//60))
        text_at(.48,.70,'PARK  /  02',.064,(214,206,189))
    return im

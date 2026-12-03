"""Materials for pool surrounds, portable cabins and billiard-room models."""
import numpy as np
from PIL import Image,ImageDraw,ImageFont

def draw_pool(key,s,u,v,r,noise,fine):
    i=s['index'];h,w=u.shape
    rgb=np.broadcast_to(np.asarray(s['color'],float),(h,w,3)).copy()
    tone=2*noise(5)+2*noise(33)+1.4*fine
    def rect(x,y,a,b):return (u>=x)&(u<a)&(v>=y)&(v<b)
    def rim(x,y,a,b,width):return rect(x,y,a,b)&~rect(x+width,y+width,a-width,b-width)
    if i in (0,1,2,7):
        nx,ny=(32,32) if i==2 else (8,8)
        if i==7:
            rgb[:]=[145,192,188];rgb[v<.09]=[218,220,199];rgb[(v>.10)&(v<.15)]=[64,118,129]
            rgb[(v>.52)&(v<.56)]=[208,218,200]
        if i==1:rgb[(v<.25)&((np.floor(u*8)+np.floor(v*8))%2==0)]=[108,146,164]
        joint=np.minimum.reduce([u*nx%1,1-u*nx%1,v*ny%1,1-v*ny%1])
        tone-=np.exp(-(joint/.058)**2)*(10 if i==7 else 24)
    elif i in (3,4):
        rgb[rim(.07,.10,.93,.95,.021)]-=34
        if i==3:
            for col in range(4):rgb[rim(.12+.19*col,.39,.235+.19*col,.71,.012)]-=23
            for col in range(7):rgb[rect(.08+.12*col,.10,.175+.12*col,.153)]=[56,74,73]
        else:
            rgb[rim(.21,.20,.81,.94,.021)]-=28;rgb[rim(.26,.50,.76,.84,.015)]-=20
            rgb[rect(.72,.49,.76,.56)]=[56,71,68]
        rgb[rect(.37,.23,.65,.31)]=[206,214,199]
    elif i==5:
        rgb[:]=[210,187,143];rgb[rect(0,0,.26,.24)]=[111,150,153]
        rgb[rect(0,.76,.26,1)]=[66,66,62];rgb[(abs(u-.38)<v*.13)]=[35,32,29]
        rgb[abs(u-.625)<(.047+.081*v)]=[209,205,189]
        rgb[(u>.755)&(v>.34)]=[74,72,63]
        rgb[(abs(u-.87)<.028+.035*v)&(v>.34)]=[210,204,187]
    elif i==6:
        rgb[u<.5]=[39,103,136];rgb[u>=.5]=[116,81,61]
        tone+=(u>=.5)*4*np.sin(u*143+noise(12))
        rgb[rect(.51,.05,.70,.20)]=[46,59,52];rgb[rim(.74,.06,.96,.92,.017)]-=27
    elif i in (8,9):
        palette=np.array([[[189,97,51],[168,38,41]],[[34,87,59],[42,67,127]],[[111,51,45],[209,160,57]],[[72,63,115],[34,35,37]]])
        row=(v*4).astype(int);col=(u*2).astype(int)
        rgb[:]=[232,228,212];stripe=(v*4%1>.29)&(v*4%1<.72)
        rgb[:]=palette[row,col] if i==8 else np.where((stripe&~((row==3)&(col==1)))[...,None],palette[row,col],rgb)
        tone*=.22
    elif i==10:tone+=2*np.sin(9*v+2*np.sin(5*u))
    im=Image.fromarray(np.uint8(np.clip(rgb+tone[...,None],0,255)))
    if i in (8,9):
        pen=ImageDraw.Draw(im);numbers=([5,3,6,2,7,1,4,8] if i==8 else [13,11,14,10,15,9,12])
        for n,number in enumerate(numbers):
            x=(n%2*.5+(.145 if i==8 else .125))*w;y=(n//2*.25+.125)*h;radius=min(w,h)*.038
            pen.ellipse((x-radius,y-radius,x+radius,y+radius),fill=(229,223,202))
            pen.text((x,y),str(number),anchor='mm',fill=(34,36,36),font=ImageFont.load_default(size=max(6,int(radius*1.41))))
    return im

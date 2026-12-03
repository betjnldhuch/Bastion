"""Original illuminated trim and street-front architecture for downtown Las Venturas."""
import numpy as np
from PIL import Image, ImageDraw, ImageFont

def draw_fremont(key,s,u,v,r,noise,fine):
    i=s['index'];h,w=u.shape
    rgb=np.broadcast_to(np.asarray(s['color'],float),(h,w,3)).copy()
    t=3*noise(6)+2*noise(39)+1.6*fine
    def area(x,y,a,b):return (u>=x)&(u<a)&(v>=y)&(v<b)
    def fill(x,y,a,b,c):rgb[area(x,y,a,b)]=c
    def rim(x,y,a,b,dx,dy,c):rgb[area(x,y,a,b)&~area(x+dx,y+dy,a-dx,b-dy)]=c
    def seam(z):return np.minimum(z%1,1-z%1)
    def bulbs(cols,rows,lit):
        rr=np.hypot((u*cols%1-.5)*1.02,v*rows%1-.5)
        t[:]+=np.exp(-(rr/.205)**2)*(80 if lit else 23)-18*np.exp(-((rr-.24)/.075)**2)
    if i in (1,14,39):
        bulbs(4,4 if i!=39 else 2,i==14)
        for y in (.12,.82):fill(0,y,1,y+.016,[130,107,78])
    elif i==8:
        rgb[:]=[118,103,39];bulbs(5,5,True)
        t+=25*np.cos((u-.71)*2*np.pi)
    elif i in (10,43):
        radius=.095+.050*np.cos(v*2*np.pi)
        rgb[:]=[172,126,52] if i==43 else [215,172,65]
        rgb[(abs(u-.5)<radius)|(np.minimum(u,1-u)<radius*.5)]=[55,55,55]
        bulbs(15,17,i==10)
    elif i in (13,18):
        fill(0,0,1,.16,[43,155,155]);fill(0,.20,1,.30,[144,43,58])
        crest=np.cos(u*14*2*np.pi)
        t+=np.where(v>.36,crest*(11 if i==13 else 28),0)
        if i==18:rgb[v>.36]=[99,188,190]
    elif i in (17,20,21,35):
        split=.51 if i in (20,21) else .45
        rgb[u<split]=[133,57,99] if i in (20,21) else [56,108,106]
        rgb[u>=split]=[185,81,55] if i in (20,21) else [128,144,146]
        t+=15*np.cos(v*14*np.pi)
        if i in (17,20):
            intensity=np.exp(-((v-.44)/.25)**2)*(.5+.5*np.cos(v*14*np.pi))**3
            rgb+=intensity[...,None]*[66,77,61]
    elif i in (0,4,6,24):
        top={0:.26,4:.055,6:.31,24:.23}[i]
        rgb[:]=[57,54,50];fill(0,0,1,top,[166,154,131])
        for j in range(1 if i==4 else 2):
            n=1 if i==4 else 2;x=.04+j*.93/n;a=x+.90/n
            fill(x,top+.04,a,.95,[57,65,65]);rim(x,top+.04,a,.95,.017,.025,[135,116,88])
            fill(x+.72*(a-x),.63,x+.76*(a-x),.69,[182,160,111])
        if i==6:bulbs(12,19,False)
    elif i in (11,28,29,40,47,48):
        if i==11:fill(.0,.14,1,.62,[170,190,201])
        if i==28:t-=12*np.exp(-((v-.20)/.025)**2)
        if i==40:t-=5*np.exp(-(seam(v*8)/.033)**2)
        if i in (47,48):
            rgb[(v<.13)|(v>.86)]=[163,147,172];t-=15*np.exp(-(seam(v*8)/.043)**2)
    elif i==12:
        t+=5*np.cos(u*2*np.pi*10);fill(0,0,.05,1,[168,146,105])
    elif i in (15,37,42):
        cols={15:1,37:2,42:3}[i]
        for j in range(cols):
            x=j/cols;a=(j+1)/cols
            fill(x+.02,.16,a-.02,.82,[91,96,101])
            rim(x,.11,a,.90,.022,.032,[159,137,98])
        t+=5*np.cos(2*np.pi*(u+.3*v))
    elif i in (25,26):
        scale=1 if i==26 else 2
        odd=(np.floor(u*4*scale)+np.floor(v*5*scale))%2==1
        rgb[odd]=[161,168,170];rgb[~odd]=[95,100,109]
        if i==25:
            disc=np.hypot((u-.5)/.21,(v-.48)/.32)
            rgb[disc<1]=[104,88,68];rgb[(disc>.91)&(disc<1)]=[179,169,137]
    elif i==27:
        x=u*2%1-.5;y=v*2%1-.5;d=abs(x)+abs(y)
        rgb[:]=[131,51,76];rgb[d<.41]=[79,53,69];rgb[d<.17]=[148,103,116]
    elif i in (31,32,41,45):
        nx,ny={31:(2,2),32:(3,2),41:(6,3),45:(2,2)}[i]
        x=u*nx%1;y=v*ny%1
        pane=(x>.26)&(x<.74)&(y>.28)&(y<.76)
        rgb[pane]=[109,125,130] if i!=45 else [139,164,175]
        rgb[(x>.23)&(x<.77)&(y>.76)&(y<.80)]=[156,145,130]
        if i==31:rgb[(x>.20)&(x<.80)&(y>.21)&(y<.37)]=[127,65,66]
        if i==32:t-=9*np.exp(-(seam(v*27)/.04)**2)
    elif i==33:
        grid=((u*4%1<.3)^(v*4%1<.3))
        rgb[grid]=[164,126,66];rgb[~grid]=[93,56,54];bulbs(22,22,False)
    elif i in (34,38,44,50,53):
        if i==34:
            for x in (.25,.75):
                mask=(abs(u-x)<.17)&(v>.24-.15*np.sqrt(np.maximum(0,1-((u-x)/.17)**2)))&(v<.96)
                rgb[mask]=[192,183,163]
        elif i==38:
            fill(.18,.02,.81,.96,[52,54,51]);t+=12*(seam(u*6)<.035)
        elif i==44:
            rim(.04,.04,.47,.96,.02,.023,[132,129,124]);rim(.54,.04,.96,.96,.02,.023,[132,129,124]);fill(.40,.43,.55,.78,[62,65,65])
        else:
            fill(0,.36,1,.57,[135,121,110] if i==50 else [71,86,78])
            t-=9*np.exp(-(seam(v*3)/.022)**2)
    im=Image.fromarray(np.uint8(np.clip(rgb+t[...,None],0,255)))
    return im

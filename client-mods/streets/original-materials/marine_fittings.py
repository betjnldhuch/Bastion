"""Shipboard instrument artwork and painted marine fittings."""
import math
import numpy as np
from PIL import Image,ImageDraw,ImageFont

def draw_marine(key,s,u,v,r,noise,fine):
    i=s['index'];h,w=u.shape
    base=np.asarray(s['color'],float)
    rgb=np.broadcast_to(base,(h,w,3)).copy()
    t=5*noise(7)+2*noise(51)+2*fine
    def box(x,y,a,b):return (u>x)&(u<a)&(v>y)&(v<b)
    def border(x,y,a,b,d):
        return box(x,y,a,b)&~box(x+d,y+d,a-d,b-d)
    if i in (1,11,35):
        x,y=(u-.50)*2,(v-.48)*2;rad=(x**4+y**4)**.25
        mask=rad<(.74 if i==11 else .91)
        rgb[mask]=([166,160,171] if i==11 else [140,153,149] if i==1 else [64,64,66])
        t[mask]+=22*(1-rad[mask]);t[~mask]-=21;rgb[border(.04,.04,.96,.96,.018)]+=18
    elif i==2:
        rgb[:]=[87,88,79];rgb[box(0,.42,.77,.64)]=[218,218,197]
        rgb[(u>.77)&((v<.24)|(v>.76))]=[215,211,196]
    elif i in (3,4,8,18,19,20,31):
        if i==3:t-=24*np.exp(-np.minimum.reduce([u,v,1-u,1-v])/.033)
        if i==4:t-=17*np.exp(-((u-.30)/.014)**2)
        if i==8:t-=18*np.maximum(0,noise(14)+noise(37)*.4)*v**2
        if i==18:t-=15*box(.52,.35,.93,.93)+8*box(.10,.52,.22,.97)
        if i==19:t+=11*np.exp(-((u*7%1-.5)**2+(v*7%1-.5)**2)/.029)
        if i==20:t+=18*np.cos(2*np.pi*(u-.51))
        if i==31:t+=14*np.cos(2*np.pi*(v-.38))
    elif i in (7,21,26,27,32,39):
        t-=16*border(.04,.035,.96,.97,.016)
        if i==7:t-=14*(abs(v-.43)<.012)
        if i==21:
            rgb[np.hypot((u-.47)*w/h,v-.22)<.062]=[57,63,62];rgb[box(.86,.36,.91,.80)]=[91,93,89]
        if i==27:rgb[box(.37,.40,.55,.51)]*=.77
        if i==32:rgb[box(.23,.15,.71,.46)]=[199,196,182]
    im=Image.fromarray(np.uint8(np.clip(rgb+t[...,None],0,255)));pen=ImageDraw.Draw(im)
    ink=(55,60,62);rim=(114,122,124);paper=(198,200,182)
    def rect(x,y,a,b,fill):pen.rectangle((x*w,y*h,a*w,b*h),fill=fill)
    def circ(x,y,rx,ry,fill):pen.ellipse(((x-rx)*w,(y-ry)*h,(x+rx)*w,(y+ry)*h),fill=fill)
    def dial(x,y,rx,ry,bright):
        circ(x,y,rx,ry,ink);circ(x,y,.89*rx,.89*ry,paper if bright else (77,88,90))
        for a in np.linspace(-2.57,.56,13):
            vx=math.cos(a);vy=math.sin(a)
            pen.line(((x+.66*rx*vx)*w,(y+.66*ry*vy)*h,(x+.81*rx*vx)*w,(y+.81*ry*vy)*h),fill=ink if bright else paper,width=max(1,int(rx*w*.035)))
        angle=-1.15+.47*math.sin(x*37+y*18)
        pen.line((x*w,y*h,(x+.71*rx*math.cos(angle))*w,(y+.71*ry*math.sin(angle))*h),fill=(145,77,58) if bright else paper,width=max(1,int(rx*w*.048)))
        circ(x,y,rx*.11,ry*.11,ink)
    def slats(x,y,a,b,n):
        rect(x,y,a,b,ink)
        for j in range(n):
            yy=y+(j+.3)*(b-y)/n;rect(x+.01,yy,a-.01,yy+(b-y)*.17/n,rim)
    def studs():
        for x in (.065,.935):
            for y in (.065,.935):circ(x,y,.016,.016,rim)
    if i in (9,10,22,23,24,25,28,29,30,33,34,38,40,41,12,13,14,15,16,17):studs()
    if i in (9,10,23,28):
        cols,rows=(7,4) if i==9 else (13,7) if i==10 else (5,3) if i==23 else (2,7)
        for col in range(cols):
            for row in range(rows):
                x=(col+.55)/cols;y=(row+.52)/rows
                if i==10:
                    rect(x-.025,y-.025,x+.023,y+.015,(179,177,95) if (row*3+col)%7 in (1,2,5) else (68,76,72))
                else:dial(x,y,.27/cols,.27/rows,(col+row)%3==0)
    if i in (12,13,14,15,16,17,24,25,29,30,33,34,38,40,41):
        layout={12:[(.48,.48,.12,.14)],13:[(.47,.61,.31,.23)],14:[(.47,.44,.32,.24)],15:[(.30,.48,.22,.30)],16:[(.47,.47,.22,.075)],17:[(.21,.62,.13,.15),(.77,.25,.08,.1)],24:[(.25,.31,.12,.10),(.71,.31,.12,.10),(.25,.74,.12,.10),(.71,.74,.12,.10)],25:[(.29,.77,.10,.09),(.68,.77,.10,.09)],29:[(.2,.2,.1,.1),(.8,.2,.1,.1),(.2,.8,.1,.1),(.8,.8,.1,.1)],30:[(.18,.38,.12,.20)],33:[(.27,.36,.18,.23),(.76,.36,.18,.23)],34:[(.50,.66,.32,.21)],38:[(.50,.45,.39,.36)],40:[(.49,.48,.40,.39)],41:[(.50,.50,.40,.40)]}
        for j,(x,y,rx,ry) in enumerate(layout[i]):dial(x,y,rx,ry,(i+j)%3==0 or i==41)
        if i in (13,34):slats(.10,.22,.90,.34,6)
        if i in (15,17,25,33):
            for j in range(4):slats(.55 if i==15 else .15,.59+j*.08,.91,.62+j*.08,2)
    if i in (36,37):
        rect(0,0,1,1,(21,34,34))
        for j in range(1,9):
            pen.line((w*j/9,0,w*j/9,h),fill=(39,68,60))
            pen.line((0,h*j/9,w,h*j/9),fill=(39,68,60))
        for row in range(4):
            pts=[(int(w*j/32),int(h*(.14+.21*row+.05*math.sin(j*.36+row)+.019*math.cos(j*1.5)))) for j in range(33)]
            pen.line(pts,fill=[(90,155,86),(111,167,143),(72,129,137),(110,155,99)][row],width=max(1,w//160))
    if i==0:
        slats(.77,.04,.98,.42,7);circ(.6,.74,.34,.19,ink)
        for j in range(9):rect(.36+j*.062,.65,.365+j*.062,.83,rim)
    return im

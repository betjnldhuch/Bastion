"""Printed inserts and panel faces for street furniture and small kiosks."""
import numpy as np
from PIL import Image,ImageDraw,ImageFont
def draw_kiosk(key,s,u,v,r,noise,fine):
    i=s['index'];h,w=u.shape;base=np.asarray(s['color'],float)
    grain=4*noise(8)+3*noise(36)+2*fine
    im=Image.fromarray(np.uint8(np.clip(base+grain[...,None],0,255)));d=ImageDraw.Draw(im)
    dark=(49,54,56);paper=(213,208,189);navy=(42,62,78);metal=(149,155,151)
    def rect(x,y,a,b,fill,line=None):d.rectangle((int(w*x),int(h*y),int(w*a),int(h*b)),fill,outline=line,width=max(1,w//200))
    def txt(x,y,label,sz,ink):
        f=ImageFont.load_default(size=max(5,int(sz*min(w,h))))
        d.text((int(w*x),int(h*y)),label,fill=ink,font=f,anchor='mm')
    def keys(x,y,cols,rows,dx,dy):
        for ay in range(rows):
            for ax in range(cols):
                xx=x+ax*dx;yy=y+ay*dy
                rect(xx,yy,xx+.77*dx,yy+.64*dy,metal,dark)
                if dy*h>15:txt(xx+dx*.37,yy+dy*.35,str((ax+ay*cols+1)%10),min(.034,dy*.43),dark)
    def news(x,y,a,b,number):
        rect(x,y,a,b,paper,dark);xs=a-x;ys=b-y
        txt(x+xs*.5,y+ys*.11,['BAY JOURNAL','CITY POST','MORNING SUN'][number%3],min(.085,xs*.14,ys*.14),navy)
        rect(x+.10*xs,y+.23*ys,x+.47*xs,y+.52*ys,(103,113,110))
        for col in range(2):
            for ln in range(12):
                if col==0 and ln<5:continue
                xx=x+xs*(.09+.43*col);yy=y+ys*(.25+.054*ln)
                rect(xx,yy,xx+xs*(.29+.07*r.random()),yy+.011*ys,(105,102,91))
    if i in (0,13):
        if i==0:
            keys(.08,.07,4,5,.21,.10);keys(.36,.62,3,3,.16,.11)
        else:
            rect(.02,.05,.47,.95,(68,69,73));keys(.54,.34,3,4,.135,.095)
    elif i in (4,15,17,25):
        x=.27 if i in (4,25) else .08
        rect(x,.08,.91,.41,dark,metal);rect(x+.055,.13,.74,.32,(71,92,98));txt((x+.79)/2,.21,'BST BANK',.044,(185,206,186))
        rect(.16,.54,.85,.59,(32,37,40),metal);keys(.30,.67,3,3,.13,.068)
        if i==15:
            for j in range(4):
                d.line([(int(w*(.47+q*.05)),int(h*(.21+q*(j-1)*.022+r.uniform(-.016,.016)))) for q in range(5)],fill=(163,164,163),width=max(1,w//140))
    elif i in (5,9,10):
        rect(.17,.28,.80,.34,dark,metal);txt(.49,.51,'CITY MAIL',.088,paper)
        if i!=5:rect(.25,.64,.73,.80,paper);txt(.49,.72,'COLLECTION',.060,navy)
    elif i in (7,20,21):
        if i==7:
            news(.06,.55,.44,.90,0);news(.55,.55,.92,.89,1)
        else:
            for j,pig in enumerate(((180,67,38),(132,54,41),(62,105,93),(191,171,93),(200,140,63))):
                x=j*.2;rect(x,.01,x+.195,.99,pig,dark)
                if i==21:news(x+.020,.11,x+.174,.52,j);rect(x+.056,.72,x+.148,.742,dark)
    elif i in (8,23,24):
        rect(.38,.21,.65,.91,(78,81,82),dark);rect(.41,.27,.62,.38,(158,162,148))
        keys(.48,.49,3,4,.043,.046);rect(.40,.40,.45,.66,dark)
        txt(.5,.10,'Phone',.107,navy)
    elif i==16:
        rect(.04,.05,.96,.64,navy);txt(.50,.35,'24h ATM',.17,paper);txt(.5,.82,'BASTION BANK',.10,navy)
    elif i==26:
        rect(.04,.04,.96,.96,None,paper);txt(.5,.5,'PHONE',.22,paper)
    elif i==27:
        rect(.05,.08,.95,.92,paper,navy);rect(.05,.09,.95,.29,navy);txt(.5,.18,'TICKETS',.12,paper)
        for j,val in enumerate(('SINGLE     $2','RETURN     $4','DAY PASS   $6','WEEK      $24')):
            txt(.50,.40+j*.12,val,.078,navy)
    elif i==32:news(.015,.02,.985,.98,0)
    elif i in (28,29,30,31):
        for y in (.12,.87):rect(.015,y,.984,y+.01,metal)
        if i==31:
            for j in range(22):rect(.07,.12+j*.035,.93,.124+j*.035,(124,125,123))
        if i in (29,30):rect(.0,.83,1,.94,navy if i==29 else (76,115,108))
    return im

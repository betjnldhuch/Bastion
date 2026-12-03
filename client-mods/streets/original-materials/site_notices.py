"""Municipal notices and multi-panel signs laid out in model UV coordinates."""
import numpy as np
from PIL import Image, ImageDraw, ImageFont

def draw_notice(key,s,u,v,r,noise,fine):
    i=s['index'];h,w=u.shape;base=np.array(s['color'],float)
    tone=4*noise(6)+3*noise(37)+2*fine
    if i==10:tone+=16*np.cos(2*np.pi*v*31)
    if i==12:
        base=np.where((((u-.24*v)*4)%1<.48)[...,None],[166,147,67],[48,47,39])
    im=Image.fromarray(np.uint8(np.clip(base+tone[...,None],0,255)));pen=ImageDraw.Draw(im)
    red=(137,63,47);light=(227,221,201);dark=(47,46,41);yellow=(205,165,62);green=(55,111,76)
    def panel(bounds,rows,bg,fg,edge=True):
        x,y,a,b=bounds;l=int(x*w);t=int(y*h);rr=int(a*w)-1;bb=int(b*h)-1
        if bg is not None:pen.rectangle((l,t,rr,bb),fill=bg,outline=fg if edge else bg,width=max(1,min(w,h)//85))
        for j,label in enumerate(rows):
            size=max(5,int(min((bb-t)*.66/len(rows),(rr-l)*1.40/len(label))))
            font=ImageFont.load_default(size=size)
            pen.text(((l+rr)/2,t+(j+.5)*(bb-t)/len(rows)),label,anchor='mm',font=font,fill=fg)
    whole=(.035,.035,.965,.965)
    if i==0:
        panel((.04,.04,.96,.47),['STAFF','ONLY'],red,light)
        panel((.04,.48,.96,.96),['KEEP','OUT'],light,red)
    elif i==1:
        for y,label in ((.04,'EXIT'),(.54,'FIRE EXIT')):
            panel((.04,y,.96,y+.42),[label+'  >'],green,light)
    elif i==2:panel(whole,['NO PARKING','LOADING BAY','30 MIN LIMIT'],light,red)
    elif i==3:panel(whole,['DANGER','BRIDGE CLOSED','NO ACCESS'],yellow,dark)
    elif i==4:
        panel((0,0,1,.18),['WORK ZONE'],yellow,dark)
        panel((.02,.51,.38,.99),['NO','TRAFFIC'],light,dark)
        panel((.65,.58,.98,.98),['STOP'],red,light)
    elif i==5:panel((.30,.53,.70,.67),['NO PARKING'],None,light)
    elif i==6:panel(whole,['NO PARKING','IN THIS AREA'],yellow,dark)
    elif i in (7,13):
        pen.polygon([(w*.50,h*.10),(w*.67,h*.42),(w*.33,h*.42)],fill=yellow,outline=dark,width=max(2,w//115))
        panel((.445,.175,.555,.39),['!'],None,dark)
        panel((.12,.49,.88,.82),['DANGER'],None,yellow)
    elif i==8:panel(whole,['PRIVATE','PROPERTY','NO PARKING'],light,dark)
    elif i==9:panel(whole,['NO PARKING','SERVICE ACCESS','MONDAY - FRIDAY','6 AM TO 6 PM'],light,red)
    elif i==10:panel((.15,.32,.85,.50),['NO ENTRY','DELIVERIES ONLY'],yellow,dark)
    elif i==11:
        panel((.04,.03,.96,.38),['DANGER'],red,light)
        panel((.04,.39,.96,.97),['DEMOLITION','IN PROGRESS'],light,dark)
    elif i==14:panel(whole,['WARNING','HIGH VOLTAGE','STAFF ONLY'],red,light)
    elif i==15:
        for j in range(4):
            x=.25+.5*(j%2);y=.25+.5*(j//2);dx=w*.235;dy=h*.235
            pen.polygon([(w*x,h*y-dy),(w*x+dx,h*y),(w*x,h*y+dy),(w*x-dx,h*y)],fill=yellow,outline=dark,width=max(1,w//100))
            def stroke(points):
                pen.line([(int(w*x+a*dx),int(h*y+b*dy)) for a,b in points],fill=dark,width=max(2,w//35))
            if j==0:stroke([(0,-.58),(0,.64)]);stroke([(0,-.13),(.55,-.13)])
            elif j==1:stroke([(-.55,-.25),(.55,-.25)]);stroke([(0,-.25),(0,.62)])
            elif j==2:stroke([(-.15,.65),(.23,.15),(-.24,-.2),(.12,-.63)])
            else:stroke([(0,-.55),(0,.6)]);stroke([(-.58,0),(.58,0)])
    return im

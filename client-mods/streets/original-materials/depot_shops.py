"""Original depot fittings, workshop surfaces and painted shop notices."""
import numpy as np
from PIL import Image,ImageDraw,ImageFont

SIGN_TEXT={
6:('GIFTS  &  SPIRITS','PAYDAY LOANS'),19:('LIQUOR','CASH LOANS'),
20:('COAST GIFTS','SOUVENIRS  /  FILM'),23:('MOTEL','DAILY   WEEKLY'),
25:('CASH LOANS','CAR TITLES','555-0186'),32:('NOTICE','VIDEO MONITORING'),
43:('LIQUOR',),44:('WAREHOUSE SALE',),46:('ICE COLD','WATER'),
47:('LOCAL GIFTS','SOUVENIRS  /  TOYS','BEVERAGES'),48:('OPEN 7 DAYS','UNTIL MIDNIGHT'),
55:('Restaurant',),59:('MOONLIGHT','BOUTIQUE'),61:('HOT COFFEE','PIER WAFFLES'),
66:('GAMES  /  CARDS','WINE  /  GIFTS','SNACKS  /  SODA','ARCADE'),67:('BANANA BAY','SNACK BAR')}
def draw_depot(key,s,u,v,r,noise,fine):
    i=s['index'];h,w=u.shape;base=np.asarray(s['color'],float)
    rgb=np.broadcast_to(base,(h,w,3)).copy()
    tone=4*noise(7)+3*noise(37)+2*fine
    def box(x,y,a,b):return (u>x)&(u<a)&(v>y)&(v<b)
    def frame(x,y,a,b,col,d=.018):
        rgb[box(x,y,a,b)&~box(x+d,y+d,a-d,b-d)]=col
    def window(x,y,a,b):
        mask=box(x,y,a,b);rgb[mask]=base*.43+[4,11,12]
        frame(x,y,a,b,base*.84)
        tone[mask]+=6*np.cos(u[mask]*5+v[mask]*7)
    def seam(t):return np.minimum(t%1,1-t%1)
    if i in (0,4,7,68):
        shutter=box(.28,.42,.91,.96) if i==7 else box(.025,.025,.975,.975)
        tone[shutter]+=10*np.cos(v[shutter]*2*np.pi*27)
        if i==7:window(.08,.63,.245,.96)
    elif i in (1,8,11,12,16,17,18,22,26,41,45,53,60):
        nx,ny,top={1:(2,1,.14),8:(3,1,.46),11:(4,1,.06),12:(2,1,.20),16:(1,2,.07),17:(2,1,.28),18:(3,1,.06),22:(3,1,.35),26:(1,1,.57),41:(3,1,.11),45:(1,1,.26),53:(2,3,.12),60:(1,1,.29)}[i]
        for row in range(ny):
            for col in range(nx):
                x=(col+.08)/nx;y=(row+top)/ny;a=(col+.92)/nx;b=(row+(.68 if i in (41,45) else .93))/ny
                if i in (26,45):x,a=(.10,.35) if i==26 else (.54,.90)
                if i==53:x+=.09;a-=.09
                window(x,y,a,b)
                rgb[box(x,y+(b-y)*.52,a,y+(b-y)*.54)]=base*.73
        if i==22:rgb[v<.26]=[171,105,131]
    elif i in (2,3,10,13,14,15,24,28,30,31,33,35,36,40,42,49,51,52,54,56,57,58,62,63,64,65):
        if i==2:tone-=18*np.exp(-(np.minimum(u,1-u)/.034)**2)
        if i==3:tone+=7*noise(14)
        if i==10:frame(.62,.55,.92,.92,base*.68);tone+=box(.05,.09,.31,.27)*13*np.cos(u*151)
        if i==13:tone-=19*np.exp(-((v-.54)/.024)**2);tone+=6*np.cos(u*120)*box(0,.30,1,.44)
        if i in (14,24,42,58):
            rows={14:4,24:8,42:8,58:5}[i]
            j=np.minimum(seam(v*rows),seam(u*(rows//2)+.5*np.floor(v*rows)))
            tone-=17*np.exp(-(j/.055)**2)
        if i==15:tone+=22*np.cos(2*np.pi*(v-.12))*(.4+.6*u)
        if i in (28,63):tone-=15*np.exp(-((v-.52)/.024)**2)
        if i in (30,31):
            for row in range(3):frame(.03,.055+row*.31,.47,.33+row*.31,base*.74)
            if i==31:rgb[u>.5]=[122,137,149]
        if i==33:tone+=3*np.cos(2*np.pi*u*45)*np.cos(2*np.pi*v*55)
        if i in (35,57):tone-=12*np.exp(-(seam(u*(5 if i==35 else 14))/.074)**2)
        if i==36:
            phase=v*8%1;tone-=14*(phase<.16)+12*(seam(u*9+v*6)<.075)
        if i==40:
            for y in (.15,.26,.40,.56,.72):rgb[box(.08,y,.92,y+.019)]=[176,165,151]
        if i==49:frame(.36,.17,.73,.71,[177,110,101])
        if i==51:
            x=u*11;y=v*11;slash=np.where((np.floor(x)+np.floor(y))%2,.85,-.85)
            d=np.hypot(((x%1-.5)+slash*(y%1-.5))*5,(y%1-.5)*2.5)
            tone+=np.where(d<.87,16-20*(x%1-.5),0)
        if i==52:tone+=17*np.cos(19*u+8*v+noise(8))
        if i==54:tone+=13*(np.minimum(seam((u+.4*v)*14),seam((u-.4*v)*14))<.07)
        if i==56:frame(.025,.24,.31,.91,base*.80)
        if i==62:rgb[(u-v*.7)*5%1<.44]=[82,122,122]
        if i in (64,65):
            j=np.minimum(seam(u*(5 if i==64 else 4)),seam(v*2))
            tone-=19*np.exp(-(j/.085)**2)
    im=Image.fromarray(np.uint8(np.clip(rgb+tone[...,None],0,255)));pen=ImageDraw.Draw(im)
    def text(label,x,y,sw,sh,ink):
        sz=max(6,int(min(h*sh,w*sw*1.45/len(label))))
        pen.text((x*w,y*h),label,anchor='mm',font=ImageFont.load_default(size=sz),fill=ink)
    if i in SIGN_TEXT:
        labels=SIGN_TEXT[i];ink=(122,62,49);bg=(216,206,184)
        if i in (6,55,67):bg,ink=(66,90,80),(231,215,176)
        if i in (20,23,25,44):bg,ink=(197,161,67),(107,60,47)
        if i in (59,66):bg,ink=(94,75,95),(220,193,195)
        pen.rectangle((1,1,w-2,h-2),fill=bg,outline=ink,width=max(1,min(w,h)//56))
        for j,label in enumerate(labels):text(label,.5,(j+.5)/len(labels),.90,.65/len(labels),ink)
    if i==4:text('LOADING BAY',.50,.53,.83,.13,(178,178,165))
    if i==60:text('CLEANERS',.5,.42,.87,.10,(215,208,191))
    return im

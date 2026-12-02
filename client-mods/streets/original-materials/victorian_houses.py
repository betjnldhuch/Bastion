"""Victorian siding, sash windows, mouldings and hillside signs."""
import numpy as np
from PIL import Image,ImageDraw,ImageFont

def draw_victorian(key,s,u,v,r,noise,fine):
    i=s['index'];h,w=u.shape;base=np.asarray(s['color'],float)
    rgb=np.broadcast_to(base,(h,w,3)).copy()
    grain=noise(33);tone=3*noise(6)+2*grain+1.5*fine
    def region(x,y,a,b):return (u>=x)&(u<=a)&(v>=y)&(v<=b)
    def rect(x,y,a,b,col):rgb[region(x,y,a,b)]=col
    trim=np.clip(base+[19,16,12],0,255)
    wood=np.clip(base-[30,32,32],0,255)
    def frame(x,y,a,b,width,height,col):
        rgb[region(x,y,a,b)&~region(x+width,y+height,a-width,b-height)]=col
    def cornice(y,thick):
        band=region(0,y,1,y+thick);rgb[band]=wood
        t=(v-y)/thick
        tone[band]+=10*np.cos(t[band]*np.pi*5)
    def sash(x,y,a,b,splits=1):
        dx=a-x;dy=b-y
        rect(x,y,a,b,wood)
        frame(x+.025*dx,y+.025*dy,a-.025*dx,b-.025*dy,.055*dx,.04*dy,trim)
        pane=region(x+.10*dx,y+.085*dy,a-.10*dx,b-.085*dy)
        rgb[pane]=np.clip(base*.52+[1,9,15],0,255)
        tone[pane]+=6*np.cos(4*u[pane]+3*v[pane])+3*grain[pane]
        for j in range(1,splits+1):
            cy=y+dy*j/(splits+1)
            rect(x+.07*dx,cy-.014*dy,a-.07*dx,cy+.014*dy,wood*.80)
        rect(x-.022*dx,b-.035*dy,a+.022*dx,b+.013*dy,trim)
    if i not in (0,1,2,3,7,15,21,22,35,36):
        rows=8 if i in (27,28,30) else 22
        phase=v*rows%1
        tone-=np.exp(-(phase/.09)**2)*(20 if rows==8 else 8)
    if i==0:
        for y,t in ((.0,.23),(.37,.38),(.86,.13)):cornice(y,t)
        for x in (.12,.47,.82):rect(x,.42,x+.10,.68,trim)
        tone+=8*np.sin(u*114)*region(0,.77,1,.88)
    elif i in (1,3):
        a,b=(.07,.12) if i==1 else (.12,.26)
        frame(a,b,1-a,.99,.03,.045,wood)
        if i==3:rect(.17,.075,.85,.235,[54,58,55])
        cols=3 if i==1 else 1
        for row in range(4):
            for col in range(cols):
                x=a+.03+col*(1-2*a-.05)/cols;y=b+.043+row*(.95-b)/4
                frame(x,y,x+(1-2*a-.09)/cols,y+(.95-b)/4*.75,.010,.013,wood)
    elif i==7:
        line=(abs(v-.36)<.007)|((v<.36)&(abs(u-.29)<.008))|((v>.36)&(abs(u-.62)<.008))
        tone-=line*12
    elif i in (4,21):
        y=.22 if i==4 else .40
        for x in (.065,.52):sash(x,y,x+.40,.87 if i==4 else .98)
        if i==4:cornice(.015,.12)
    elif i in (10,11,13,14,16,20,24,27,29,31,32,37):
        bounds={10:(.28,.14,.74,.70),11:(.11,.13,.88,.67),13:(.08,.04,.90,.71),14:(.26,.18,.72,.65),16:(.34,.085,.65,.73),20:(.28,.12,.74,.68),24:(.055,.05,.92,.69),27:(.28,.08,.71,.71),29:(.12,.17,.88,.73),31:(.16,.25,.83,.82),32:(.26,.15,.72,.70),37:(.14,.14,.85,.76)}
        x,y,a,b=bounds[i];sash(x,y,a,b,2 if i==20 else 1)
        if i in (11,13,24,37):frame(.11,.77,.89,.91,.022,.018,wood)
        if i in (29,31,32):
            frame(max(.015,x-.065),max(.06,y-.07),min(.985,a+.065),b+.075,.025,.022,wood)
            for cy in (y-.046,b+.035):rect(x-.045,cy,a+.045,cy+.022,trim)
        if i in (31,37):cornice(.01,.085)
    elif i in (8,9,12,15,17,33,34):cornice(.01,.048)
    elif i in (23,25):rect(.01,.02,.05,.99,wood);rect(.95,.02,.99,.99,wood);cornice(.79,.17)
    elif i in (18,19,26):tone-=7*np.exp(-np.minimum(u,1-u)/.10)
    im=Image.fromarray(np.uint8(np.clip(rgb+tone[...,None],0,255)))
    if i in (22,35,36):
        pen=ImageDraw.Draw(im);ink=(53,48,39) if i!=22 else (214,218,191)
        pen.rectangle((2,2,w-3,h-3),outline=ink,width=max(1,min(w,h)//48))
        if i==35:
            pen.polygon([(w*.08,h*.64),(w*.86,h*.32),(w*.86,h*.71)],fill=ink)
            pen.text((w*.48,h*.32),'18%',anchor='mm',fill=ink,font=ImageFont.load_default(size=max(8,int(h*.16))))
        else:
            labels=('WINDING','STREET') if i==22 else ('STEEP GRADE','LOW GEAR','DRIVE SLOWLY')
            for j,label in enumerate(labels):
                font=ImageFont.load_default(size=max(6,int(min(h*.55/len(labels),w*1.44/len(label)))))
                pen.text((w*.5,h*(j+.5)/len(labels)),label,anchor='mm',font=font,fill=ink)
    return im

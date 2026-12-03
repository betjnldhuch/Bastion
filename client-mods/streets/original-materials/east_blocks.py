"""Original storefront inserts, painted signs and masonry in eastern Los Santos."""
import numpy as np
from PIL import Image,ImageDraw,ImageFont

def draw_block(key,s,u,v,r,noise,fine):
    i=s['index'];h,w=u.shape
    rgb=np.broadcast_to(np.asarray(s['color'],float),(h,w,3)).copy()
    tone=4*noise(7)+2*noise(47)+2*fine
    def area(x,y,a,b):return (u>=x)&(u<a)&(v>=y)&(v<b)
    def pane(x,y,a,b):
        mask=area(x,y,a,b);rgb[mask]=[58,65,62]
        rim=mask&~area(x+.015,y+.013,a-.015,b-.013)
        rgb[rim]=[139,134,123]
        tone[mask]+=7*np.cos(u[mask]*8+v[mask]*4)
    def seam(z):return np.minimum(z%1,1-z%1)
    if i in (1,4,6,8,11,13,14,23,26,27,29,33,35,40,46,51,56,58,65,72):
        start={1:.06,4:.03,6:.025,8:.06,11:.12,13:.15,14:.24,23:.11,26:.33,27:.31,29:.31,33:.04,35:.12,40:.22,46:.37,51:.09,56:.36,58:.08,65:.10,72:.08}[i]
        cols={4:4,8:4,35:3,46:3,51:3,56:3}.get(i,2)
        for col in range(cols):
            x=.025+col*.95/cols;pane(x,start,x+.92/cols,.94)
        if i in (4,8,11,13,14,23,46,51):rgb[area(.04,.68,.96,.73)]=[126,110,101]
        if i in (6,26):tone+=area(.025,start,.97,.94)*14*np.cos(u*31*2*np.pi)
    elif i in (10,17,22,34,41,43,50,60,63):
        nx,ny={10:(3,1),17:(3,2),22:(3,2),34:(3,1),41:(3,2),43:(2,3),50:(3,2),60:(2,2),63:(2,2)}[i]
        for row in range(ny):
            for col in range(nx):
                x=(col+.18)/nx;y=(row+(.68 if i==10 else .17))/ny
                pane(x,y,x+.60/nx,(row+.91)/ny)
        if i in (22,43,50):tone+=10*np.cos(v*85)*area(0,.44,1,.56)
    elif i in (3,19,47,52,55,71):
        if i in (3,19,47):
            rgb[:]=[57,61,55]
            phase=np.minimum(seam((u+v*.35)*11),seam((u-v*.35)*11))
            tone+=np.where(phase<.06,29,0)
        else:tone+=6*np.cos(2*np.pi*v*32)
    elif i in (2,12,15,16,18,21,28,31,36,37,39,48,69):
        if i==2:tone+=8*fine+5*noise(81)
        if i in (12,28):
            rows=9 if i==12 else 14
            joint=np.minimum(seam(v*rows),seam(u*(rows//2)+.5*np.floor(v*rows)))
            tone-=14*np.exp(-(joint/.037)**2)
            if i==28:rgb[(np.floor(u*6+.5*np.floor(v*14))+np.floor(v*14)*3)%9==0]=[175,166,144]
        if i==16:tone-=6*np.exp(-(seam(u*6)/.07)**2)
        if i==18:rgb[v<.33]=[153,82,70];rgb[v>.66]=[81,112,91]
        if i==21:tone+=13*np.cos(v*46)+np.cos(u*109)*9*np.sin(v*11)**4
        if i==31:tone+=7*np.cos(u*25);tone-=9*area(0,.10,1,.27)
        if i==37:tone-=17*np.exp(-(seam(v*8)/.045)**2)
        if i==48:rgb[u>.73]=[78,114,98];tone-=9*(u>.73)*np.exp(-(seam(v*7)/.07)**2)
        if i==69:tone+=6*np.cos(v*37)
    im=Image.fromarray(np.uint8(np.clip(rgb+tone[...,None],0,255)));d=ImageDraw.Draw(im)
    def panel(x,y,a,b,labels,bg,fg):
        x0=int(x*w);y0=int(y*h);x1=int(a*w)-1;y1=int(b*h)-1
        d.rectangle((x0,y0,x1,y1),fill=bg,outline=fg,width=max(1,min(w,h)//130))
        for n,label in enumerate(labels):
            sz=max(6,int(min((y1-y0)*.72/len(labels),(x1-x0)*1.49/len(label))))
            d.text(((x0+x1)/2,y0+(y1-y0)*(n+.5)/len(labels)),label,anchor='mm',font=ImageFont.load_default(size=sz),fill=fg)
    cream=(225,215,191);navy=(59,78,90);rust=(146,69,50)
    store={5:('BAY SNACKS','COFFEE  /  SANDWICHES'),7:('AGENCIA DEL ESTE','TRAVEL  /  TOURS'),24:('CASA DE CAMBIO',),30:('PAN DEL BARRIO','BAKERY'),32:('FURNITURE','HOUSEHOLD GOODS'),38:('CORNER MARKET',),42:('DAY SERVICES','OPEN WEEKDAYS'),44:('CORNER  DELI',),45:('SODA POP',),49:('CLEANERS','LOANS','JEWELRY'),53:('CITY MAIL','PARCELS  /  STAMPS'),54:('EASTSIDE','POSTAL SERVICE'),57:('TATTOO','STUDIO'),59:('INDUSTRIAL SUPPLY','TOOLS AND PARTS'),61:('SNACK BAR','HOT DOGS  /  SODA'),62:('ARCADE','VIDEO GAMES'),66:('DRY CLEANING',),67:('LAUNDRY',)}
    if i in store:
        bg,fg=(cream,navy)
        if i in (24,32,38,44,61):bg,fg=([141,101,55] if i!=44 else [182,158,84]),cream
        if i==45:bg,fg=(206,91,160),cream
        panel(.02,.06,.98,.95,store[i],tuple(bg),fg)
    if i in (13,23,26,29,46,52,56):
        word={13:'MARKET',23:'GROCERY',26:'HARDWARE',29:'AUTO BODY',46:'RECORDS',52:'POST OFFICE',56:'FLOWERS'}[i]
        panel(.06,.035,.94,.26 if i in (26,29,46,52,56) else .13,[word],cream,rust)
    return im

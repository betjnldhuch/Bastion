"""Overhead roof layouts, ventilation housings, parapets and roof glazing."""
import numpy as np
from PIL import Image

def draw_deck(key,s,u,v,r,noise,fine):
    i=s['index'];base=np.asarray(s['color'],float)
    rgb=np.broadcast_to(base,(*u.shape,3)).copy()
    coarse=noise(6);grain=noise(39)
    tone=5*coarse+4*grain+3*fine
    def box(x,y,a,b): return (u>x)&(u<a)&(v>y)&(v<b)
    def panel(x,y,a,b):
        width=min(a-x,b-y)*.055
        mask=box(x,y,a,b)
        rgb[mask]*=.80
        tone[mask&~box(x+width,y+width,a-width,b-width)]+=17
    def vent(x,y,w,h):
        panel(x,y,x+w,y+h)
        mask=box(x+.09*w,y+.12*h,x+.91*w,y+.88*h)
        tone[mask]+=9*np.cos((v[mask]-y)/h*52)
        tone[box(x+w,y+.06*h,x+w+.13*w,y+h)]-=9
    if i in (0,1,2,3,4,5,6,13,22,23):
        border=np.minimum.reduce((u,v,1-u,1-v))
        tone-=13*np.exp(-border/.024)
        if i in (0,23):
            for cy in (.45,.65):vent(.135,cy,.083,.115)
        elif i==1:
            for cy in (.22,.35):vent(.07,cy,.115,.11)
            vent(.31,.70,.13,.12);vent(.55,.47,.045,.12)
        elif i==2:
            tone-=19*np.maximum(0,coarse+grain*.4)
            for cy in (.29,.63):vent(.10,cy,.15,.18)
        elif i==3:
            for cy in (.13,.24):vent(.54,cy,.072,.088)
            vent(.66,.52,.12,.29)
        elif i in (4,22):
            for cx in (.57,.80):
                for cy in (.29,.53,.76):vent(cx,cy,.094,.10)
            vent(.14,.68,.13,.16)
        elif i in (5,6):
            joints=(v*(2 if i==5 else 4))%1
            tone-=16*np.exp(-(np.minimum(joints,1-joints)/.029)**2)
            tone+=2*np.cos(2*np.pi*u*5)
        else:
            for cy in (.51,.73):vent(.22,cy,.18,.12)
            vent(.70,.26,.14,.10)
    elif i in (7,9,12,14,20,21):
        periods={7:17,9:4,12:4,14:5,20:8,21:6}[i]
        tone+=7*np.cos(v*2*np.pi*periods)
        if i==7:rgb[(v<.11)|(v>.89)]=[170,167,160]
        if i==9:rgb[v<.33]=[191,188,181]
        if i==12:rgb[v>.66]=[65,68,66]
        if i==21:rgb[(v<.11)|(v>.87)]=[139,112,65]
    elif i==8:
        margin=np.where((v<.22)|(v>.79),.10,.036)
        tone-=17*np.exp(-((np.minimum(u,1-u)-margin)/.010)**2)
        tone-=8*np.exp(-((v*3%1)/.018)**2)
    elif i==10:
        panel(.03,.05,.97,.95)
        for cx in np.arange(.06,.9,.18):panel(cx,.52,cx+.12,.86)
    elif i==11:
        rgb[:]=[112,52,41];top=.28+.052*np.cos(4*np.pi*u)
        rgb[v<top]=[74,139,135];rgb[(v>=top)&(v<top+.13)]=[62,40,37]
        tone+=6*np.cos(4*np.pi*u)
    elif i==15:panel(.26,.30,.63,.79);vent(.30,.52,.29,.18)
    elif i==16:
        rgb[:]=[91,103,107];tone+=3*np.sin(8*np.pi*u+coarse)
        rail=(np.minimum(u*5%1,1-u*5%1)<.041)|(abs(v-.48)<.014)
        rgb[rail]=[54,58,57];rgb[(v<.10)|(v>.91)]=[159,157,149]
    elif i==17:
        rgb[u<.48]=[222,218,200];vent(.58,.13,.25,.22);vent(.63,.39,.15,.15)
    elif i==18:
        row=(v*4).astype(int);col=(u*4).astype(int)
        line=np.where((row+col)%2==0,v,u)*22%1
        tone-=15*np.exp(-(np.minimum(line,1-line)/.09)**2)
    elif i==19:tone+=4*noise(20)
    return Image.fromarray(np.uint8(np.clip(rgb+tone[...,None],0,255)))

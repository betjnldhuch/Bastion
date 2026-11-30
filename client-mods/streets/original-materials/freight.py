"""Paint steel container panels, marine plating and wooden cargo boxes."""
import numpy as np
from PIL import Image, ImageDraw

def draw_freight(spec,u,v,rng,noise,fine):
    kind=spec['finish']
    color=np.asarray(spec['color'],float)
    grain=noise(33)
    weather=noise(5)
    detail=3*fine+6*grain+8*weather
    def seam(t,at,width):
        return np.exp(-((t-at)/width)**2)
    if kind in ('wall','doors','combined'):
        edge=np.minimum(v,1-v)
        door=(u<.30) if kind=='combined' else np.ones_like(u,dtype=bool) if kind=='doors' else np.zeros_like(u,dtype=bool)
        du=u/.30 if kind=='combined' else u
        ribs=np.tanh(2*np.sin(u*2*np.pi*(18 if kind=='combined' else 9)))
        detail+=np.where(door,8*np.cos(v*8*np.pi),13*ribs)
        detail+=np.where(edge<.052,-14+12*seam(edge,.038,.008),0)
        for at in (.015,.25,.49,.51,.75,.985):
            detail+=door*(29*seam(du,at,.009)-18*seam(du,at+.014,.012))
        for at in (.29,.68):
            detail-=door*17*seam(v,at,.012)
        # Raised locking bars, their retaining clips, and the two lever handles.
        for at in (.24,.76):
            for height in (.13,.47,.86):
                clip=(np.abs(du-at)<.031)&(np.abs(v-height)<.013)
                detail+=door*clip*24
            detail+=door*31*((du>at)&(du<at+.15)&(np.abs(v-.72)<.011))
        detail-=12*(v**6)*np.maximum(grain,0)
    elif kind.startswith('wood'):
        across,along=(u,v) if kind=='wood upright' else (v,u)
        plank=(across*5)%1
        detail+=9*np.sin(28*along+weather*9+across*240)+5*np.sin(across*460+grain*2)
        detail-=36*seam(plank,.025,.055)
        border=np.minimum.reduce((u,1-u,v,1-v))<.087
        if kind=='wood brace':
            border|=np.abs(u-v)<.065
        detail=np.where(border,9+4*fine+5*grain,detail)
        for x in (.048,.952):
            for y in (.045,.50,.955):
                detail-=54*np.exp(-((u-x)**2+(v-y)**2)/.00006)
    else:
        detail+=5*seam(v,.45,.007)-13*seam(v,.46,.005)
        detail-=8*seam(u,.51,.005)
        detail-=np.maximum(grain,0)*14*v**3
        if kind=='hull stripe':
            color=np.where((v>.38)[...,None],np.array([57,55,52]),color)
        if kind=='portholes':
            for cx in (.23,.51,.79):
                rad=np.hypot((u-cx)/.069,(v-.44)/.12)
                detail+=24*seam(rad,1,.10)-83*(rad<.84)
    image=Image.fromarray(np.uint8(np.clip(color+detail[...,None],0,255)))
    if kind in ('doors','combined'):
        w,h=image.size
        label=Image.new('RGB',(118,46),'#ded8c7')
        d=ImageDraw.Draw(label)
        d.text((5,4),'BST FREIGHT',fill='#272a2b')
        d.text((5,23),spec['serial'],fill='#292f32')
        label=label.resize((max(1,int(w*(.10 if kind=='combined' else .21))),max(1,int(h*.095))),Image.Resampling.LANCZOS)
        image.paste(label,(int(w*.038),int(h*.17)))
    return image

"""Paint exterior pedestrian and service doors in normalized texture coordinates."""
import numpy as np
from PIL import Image

def draw_city_door(spec,u,v,rng,noise,fine):
    family=spec['finish']; base=np.array(spec['color'],float)
    weather=noise(6);grain=noise(37)
    tone=5*weather+3*grain+2*fine
    paired=family in ('steel pair','glass pair','louver')
    x=(2*u)%1 if paired else u
    inner=np.minimum.reduce((x,1-x,v,1-v))
    tone-=23*np.exp(-(inner/.017)**2)
    tone+=8*np.exp(-((inner-.038)/.007)**2)
    if family=='roller':
        phase=(v*24)%1
        tone+=9*np.cos(2*np.pi*phase)-13*np.exp(-((phase-.06)/.08)**2)
    elif family=='louver':
        slats=(inner>.08)&(v<.9)
        tone+=slats*(17*np.cos(2*np.pi*v*23)-4)
    elif family=='timber':
        phase=(x*6)%1
        tone+=5*np.sin(180*x+5*weather+2*np.sin(7*v))+4*grain-21*np.exp(-(phase/.04)**2)
        rails=(v<.09)|(v>.92)|(abs(v-.53)<.029)
        if spec.get('brace'):rails|=abs(v-x)<.053
        tone=np.where(rails,6+4*grain+2*fine,tone)
    color=np.clip(base+tone[...,None],0,255)
    if family.startswith('glass'):
        bottom=.31 if spec.get('short') else .7
        border=np.minimum.reduce((x-.12,.88-x,v-.095,bottom-v))
        color[border>-.017]=np.clip(base*.62,0,255)
        pane=border>0
        reflection=12*np.cos(5*x+7*v)+8*weather+3*grain
        color[pane]=np.clip((base*.29+[18,25,28])+reflection[pane,None],0,255)
    if family not in ('roller','louver'):
        at=np.where(u<.5,.85,.15) if paired else .84
        handle=(abs(x-at)<.045)&(abs(v-.56)<.009)
        plate=(abs(x-at)<.027)&(abs(v-.56)<.036)
        color[plate]=np.clip(base*.55,0,255);color[handle]=[143,141,129]
    return Image.fromarray(color.astype('uint8'))

"""Original planted borders, garden walks, and parking surfaces."""
import numpy as np
from PIL import Image
from road_network import surface_detail
from pathlib import Path

def draw_garden(key,s,u,v,r,noise,fine,source_dir):
    idx=s['index'];kind=s['finish'];c=np.asarray(s['color'],float)
    weather=noise(5);grain=noise(53)
    x=(u*512).astype(int)%512;y=(v*512).astype(int)%512
    blades=surface_detail(source_dir,'yardgrass1')[y,x]
    tone=6*weather+5*grain+3*fine
    def seam(t):
        return np.minimum(t%1,1-t%1)
    if kind=='grass':
        tone+=.84*blades+5*fine
    elif kind=='earth':
        pos=(u if idx==12 else v)
        threshold=.46+.17*noise(4)+.075*grain
        mask=np.clip((pos-threshold)*9,0,1)
        c=np.array([140,122,101])+mask[...,None]*(np.array([102,117,70])-[140,122,101])
        tone+=mask*blades+(1-mask)*5*fine
    elif kind in ('paved','stone'):
        grass=np.array([102,115,72]);slab=np.array([154,149,137])
        if idx in (18,31,32,37):
            width={18:.105,31:.27,32:.32,37:.45}[idx]
            boundary=width+(.035*weather if kind=='stone' else .004*grain)
            weight=np.clip((boundary-abs(u-.5))*100,0,1)
        else:
            margin={3:.115,5:.047,15:.14,20:.11,25:.115}[idx]
            weight=np.clip((np.minimum(v,1-v)-margin-.005*grain)*95,0,1)
        c=grass+(slab-grass)*weight[...,None]
        tone+=(1-weight)*blades
        if kind=='stone':
            joints=np.minimum(seam(5*u+.4*weather),seam(5*v+.28*weather))
        else:
            joints=np.minimum(seam(u*(4 if idx==18 else 2)),seam(v*(7 if idx==18 else 1)))
        tone-=weight*18*np.exp(-(joints/.032)**2)
    elif kind=='parking':
        tone+=surface_detail(source_dir,'plaintarmac1')[y,x]*.6
        if idx in (1,28,30,53):
            if idx==1:line=(seam(4*u)<.035)&(v<.76)
            elif idx==28:line=(abs(u-.13)<.012)|((u>.61)&(abs(((u+v)*3)%1-.5)<.045))
            elif idx==30:line=((u+v)*2%1<.40)&(v>.12)&(v<.86)
            else:line=(abs(u-.51)<.008)&(v>.48)
            c=np.where(line[...,None],[180,155,68],c)
        elif idx==39:tone-=15*np.exp(-(np.minimum(seam(8*u),seam(8*v))/.025)**2)
    return Image.fromarray(np.uint8(np.clip(c+tone[...,None],0,255)))

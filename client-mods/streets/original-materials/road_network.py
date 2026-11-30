"""Diffuse road surfaces, edge blends and painted parking marks."""
from pathlib import Path
from functools import lru_cache
import numpy as np
from PIL import Image

@lru_cache(maxsize=8)
def surface_detail(source_dir,name):
    with Image.open(Path(source_dir)/(name+'.png')) as im:
        gray=np.asarray(im.convert('L').resize((512,512)),dtype=float)
    return np.clip(gray-np.median(gray),-45,45)

def draw_road_network(spec,u,v,r,noise,fine,source_dir):
    kind=spec['finish']
    coarse=noise(6)
    grain=noise(63)
    flecks=r.normal(0,1,u.shape)
    detail=5*coarse+4*grain+4*fine+9*np.maximum(flecks-1.2,0)
    color=np.asarray(spec['color'],float)
    def stripe(t,at,width):
        return np.clip(1-np.abs(t-at)/width,0,1)
    x=((u*512).astype(int)+r.integers(512))%512
    y=((v*512).astype(int)+r.integers(512))%512
    asphalt=surface_detail(source_dir,'plaintarmac1')[y,x]
    detail+=.75*asphalt
    if kind.startswith('verge'):
        t=u if kind.endswith('x') else v
        band=spec['bands']
        pos=np.clip((t+.021*noise(11)+.009*grain)*len(band)-.5,0,len(band)-1)
        color=np.stack([np.interp(pos,np.arange(len(band)),np.array(band)[:,i]) for i in range(3)],axis=-1)
        organic=np.clip((color[...,1]-color[...,2])/20,0,1)
        detail+=organic*(4*grain+4*fine+5*noise(19)+.75*surface_detail(source_dir,'yardgrass1')[y,x]-.75*asphalt)
    if kind=='patched':
        blotch=np.clip(4*(noise(9)-.25),0,1)
        detail-=14*blotch
        detail-=16*(np.abs(noise(8)+.15*grain)<.024)
    paint=np.zeros_like(u)
    if kind=='parking':
        for at in spec['lines']:
            paint=np.maximum(paint,stripe(u,at,.015))
        if spec.get('ends'):
            paint=np.maximum(paint,stripe(v,.96,.016)*(u<.55))
    elif kind=='hazard':
        color=np.array([111,111,104])
        paint=(np.sin(2*np.pi*(u+v)*3)>0).astype(float)
    elif kind=='crosshatch':
        paint=np.maximum(stripe(((u-v)*2.6)%1,.5,.052),stripe(((u+v)*2.6)%1,.5,.052))
    elif kind=='striping':
        paint=stripe(((u+v)*2.4)%1,.5,.12)
    elif kind in ('curb','shoulder'):
        t=spec['line'];paint=stripe(u,t,.013)
        detail-=14*stripe(u,t+.018,.008)
        if spec.get('opposite'):
            paint=np.maximum(paint,stripe(u,1-t,.013))
        if kind=='shoulder':
            paint=np.maximum(paint,stripe(u,1-t,.013)*(v<.45))
        detail-=8*(np.exp(-((u-.24)/.085)**2)+np.exp(-((u-.76)/.085)**2))
    elif kind=='faded stop':
        paint=np.maximum(stripe(v,.055,.031),stripe(v,.52,.015))
        paint=np.maximum(paint,stripe(u,.5,.014)*(v<.22))
    base=np.clip(color+detail[...,None],0,255)
    if 'paint' in spec:
        wear=np.clip(.86+.17*coarse+.13*grain+.065*fine,0,1)
        a=(paint*wear)[...,None]
        base=base*(1-a)+(np.asarray(spec['paint'])+detail[...,None]*.40)*a
    return Image.fromarray(np.uint8(np.clip(base,0,255)))


"""Draw road markings and sidewalks in the UV orientation of distant meshes."""
import hashlib
import numpy as np
from PIL import Image

COLORS = {
    'asphalt':(93,93,91),'dark':(72,75,73),'pale':(134,131,122),
    'concrete':(155,151,144),'pink':(156,130,125),'stone':(133,131,132),
    'dirt':(127,113,92),'grass':(111,122,78),'red':(147,105,89),
}

def draw_road(key,spec,w,h):
    rng=np.random.default_rng(int.from_bytes(hashlib.sha256(key.encode()).digest()[:8],'little'))
    rows,cols=np.indices((h,w))
    across,along=(cols+.5)/w,(rows+.5)/h
    if spec['axis']=='horizontal':
        across,along=along,across
    shoulder=spec['shoulder']
    road=COLORS[spec['road']]
    side=COLORS[spec['side']]
    in_road=(across>=shoulder)&(across<=1-shoulder)
    cut=spec.get('opening')
    if cut:
        # Curb returns curve back toward the branch street at the junction.
        left=(across<shoulder)
        distance=np.where(left,across,1-across)
        center=np.abs(along-.5)
        radius=.13
        offset=np.clip((distance-shoulder+radius)/radius,0,1)
        opening=center < .23+radius*(1-np.sqrt(1-offset**2))
        enabled=((left & ('left' in cut))|(~left & ('right' in cut)))
        in_road |= opening & enabled
    surface=np.where(in_road[...,None],road,side).astype(float)
    grain=rng.normal(0,2.7,(h,w))
    grain+=1.6*np.sin(2*np.pi*(5*across+3*along))+.9*np.cos(2*np.pi*(21*along-4*across))
    if spec['side'] in ('concrete','stone','pink','red'):
        seam=np.minimum((along*5)%1,1-(along*5)%1)
        grain-=np.where(~in_road,12*np.exp(-(seam/.025)**2),0)
        grain+=np.where(~in_road,2*np.sin(2*np.pi*across*11),0)
    else:
        grain+=np.where(~in_road,rng.normal(0,3,(h,w)),0)
    curb=in_road & (~np.roll(in_road,1,axis=1)|~np.roll(in_road,-1,axis=1)|
                    ~np.roll(in_road,1,axis=0)|~np.roll(in_road,-1,axis=0))
    grain+=np.where(curb,18,0)
    paint=spec['paint']
    lines={'none':(), 'yellow':(.50,), 'double':(.487,.513), 'white':(.50,),
           'highway':(.265,.50,.735),'divided':(.30,.458,.542,.70),
           'edge':(.035,), 'greenmedian':(.459,.541)}
    if paint=='greenmedian':
        surface[np.abs(across-.5)<.04]=COLORS['grass']
    if paint=='divided':
        surface[np.abs(across-.5)<.036]=COLORS['pale']
    for at in lines[paint]:
        coverage=np.clip((.006-np.abs(across-at))*min(w,h)+.5,0,1)
        if (paint=='highway' and at!=.50) or (paint=='divided' and at in (.30,.70)):
            coverage*=((along*4)%1)<.57
        shade=(199,180,112) if (paint in ('yellow','double','edge') or (paint=='highway' and at==.50)) else (199,197,184)
        opacity=(coverage*.78)[...,None]
        surface=surface*(1-opacity)+np.asarray(shade)*opacity
    return Image.fromarray(np.uint8(np.clip(surface+grain[...,None],0,255)))

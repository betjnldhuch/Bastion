"""Generate facade materials from palette, finish and architectural dimensions."""
import numpy as np
from PIL import Image


def joint(coordinate, width):
    frac = coordinate % 1
    return np.exp(-(np.minimum(frac,1-frac)/width)**2)


def draw_facade(spec,u,v,rng,noise,fine):
    kind = spec['type']
    base = np.asarray(spec['color'],dtype=float)
    stain, grit = noise(5),noise(57)
    detail = rng.uniform(3,8)*stain + 4*grit + rng.uniform(1.5,4)*fine
    color = base
    if 'top' in spec:
        upper = np.clip(np.asarray(spec['top'])-base,-66,66)
        lower = np.clip(np.asarray(spec['bottom'])-base,-66,66)
        color = base + (1-v)[...,None]**5*upper + v[...,None]**5*lower
    nx,ny = spec.get('repeat',(0,0))
    if kind in ('render','cast'):
        blemish = np.maximum(noise(13)+.3*grit-.24,0)
        detail += 6*noise(19) - rng.uniform(7,19)*blemish
        detail -= np.where(fine<-1.75,rng.uniform(5,12),0)
        if kind=='cast':
            if nx: detail -= 10*joint(nx*u+.008*grit,.036)
            if ny: detail -= 14*joint(ny*v+.012*grit,.034)
            detail += 3*np.sin(2*np.pi*(37*v+.19*stain))
    elif kind in ('courses','wall_tile'):
        nx,ny = nx or 6,ny or 9
        height,width = u.shape
        if kind=='courses':
            # A high-frequency surface grain can dominate the measured joint spacing.
            # Keep the width of a masonry unit proportionate to its height.
            target = ny*width/height
            nx = max(1,int(np.clip(nx,np.ceil(target/4),max(1,np.floor(target/1.4)))))
        elif spec.get('design') in ('diamond','check'):
            ny = max(2,2*round(ny/2))
            nx = max(2,2*round(ny*width/height/2))
        x,y = u,v
        if spec.get('design')=='diamond':
            x,y = u+v,v-u
        yy = (ny*y+.009*grit)%ny
        row = yy.astype(int)
        xx = (nx*x + (.5*(row%2) if kind=='courses' else 0) + .008*grit)%nx
        col = xx.astype(int)
        detail += rng.uniform(-10,10,(ny,nx))[row,col]
        mortar = np.maximum(joint(xx,.048),joint(yy,.065))
        if spec.get('design') in ('diamond','check'):
            detail += np.where((row+col)%2,29,-34)
        detail += 6*grit if kind=='courses' else -2*grit
        detail -= np.clip(base.mean()*.28,9,35)*mortar
        detail += 6*joint(yy-.078,.045)
    elif kind=='quarry':
        nx,ny = rng.integers(5,10,2)
        ix,iy = (u*nx).astype(int),(v*ny).astype(int)
        centres = rng.uniform(.16,.84,(ny,nx,2))
        tones = rng.uniform(-18,18,(ny,nx))
        first = np.full(u.shape,np.inf)
        second = first.copy()
        stone = np.zeros_like(u)
        for dy in (-1,0,1):
            for dx in (-1,0,1):
                cx,cy = (ix+dx)%nx,(iy+dy)%ny
                centre = centres[cy,cx]
                distance = (nx*u-ix-dx-centre[...,0])**2 + (ny*v-iy-dy-centre[...,1])**2
                stone = np.where(distance<first,tones[cy,cx],stone)
                second = np.minimum(second,np.maximum(first,distance))
                first = np.minimum(first,distance)
        gap = np.maximum(second-first+.045*noise(33),0)
        detail += stone + 9*grit - 31*np.exp(-(gap/.087)**2)
    elif kind=='cladding':
        vertical = spec['vertical']
        axis = u if vertical else v
        count = (nx if vertical else ny) or int(rng.integers(8,17))
        ribs = count*axis+.008*stain
        detail += 7*np.cos(2*np.pi*ribs)-20*joint(ribs,.07)+8*joint(ribs-.10,.06)
    elif kind=='veined':
        phase = 2*np.pi*(2*u+3*v+.83*noise(4)+.18*noise(13))
        veins = np.exp(-(np.sin(phase)/.12)**2)
        detail += 12*noise(15) + (24 if base.mean()<100 else -30)*veins
    elif kind=='paint_band':
        color = np.broadcast_to(base,(*v.shape,3)).copy()
        for start,pigment in spec['bands']:
            color[v>=start] = pigment
        detail += 4*noise(16)
    return Image.fromarray(np.uint8(np.clip(color+detail[...,None],0,255)))

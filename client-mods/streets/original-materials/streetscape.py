"""Procedural street albedo. Markings and verges use normalized game UVs."""
import numpy as np
from PIL import Image


def draw_street(spec, u, v, rng, noise, fine):
    family = spec['type']
    color = np.asarray(spec['color'])
    weather, aggregate = noise(6), noise(67)
    value = 6*weather + 5*aggregate + 3*fine
    if family == 'street_asphalt':
        value += 3*fine + 7*np.maximum(fine-1,0)
        value -= 4*np.cos(4*np.pi*u) + 2*np.cos(8*np.pi*u)
    elif family in ('walk_slab','setts','grass_walk'):
        nx,ny = spec.get('grid',(8,10) if family=='setts' else (1,3))
        if nx and ny:
            yy = (ny*v + .009*noise(23)) % ny
            row = yy.astype(int)
            xx = (nx*u + .009*noise(21) + (row%2)*(.5 if family=='setts' else 0)) % nx
            col = xx.astype(int)
            distance = np.minimum(np.minimum(xx%1,1-xx%1)/nx,np.minimum(yy%1,1-yy%1)/ny)
            width = .006 if family=='setts' else .003
            value += rng.uniform(-8,8,(ny,nx))[row,col]
            value -= 28*np.exp(-(distance/width)**2)
            value += 5*np.exp(-((distance-1.5*width)/width)**2)
    else:
        # Jitter each stone centre and measure the gap to its nearest neighbour.
        cols,rows = 5,6
        ix,iy = (u*cols).astype(int),(v*rows).astype(int)
        offset = rng.uniform(.15,.85,(rows,cols,2))
        distances = []
        for dy in (-1,0,1):
            for dx in (-1,0,1):
                centre = offset[(iy+dy)%rows,(ix+dx)%cols]
                distances.append(np.hypot(u*cols-ix-dx-centre[...,0],v*rows-iy-dy-centre[...,1]))
        nearest = np.partition(distances,1,axis=0)
        gap = nearest[1]-nearest[0]+.04*noise(42)
        value += 9*aggregate - 34*np.exp(-(gap/.065)**2)
    rgb = color + value[...,None]
    if family=='grass_walk':
        direction = v if spec['axis']=='y' else u
        t = (direction+.003*noise(47))%1
        grass = np.zeros_like(t,dtype=bool)
        for lo,hi in spec['grass']:
            grass |= (t>=lo)&(t<hi)
        if spec['crossing']:
            grass &= np.abs(v-.5)>.34
        blades = 10*noise(87) + 8*fine + 11*weather
        rgb = np.where(grass[...,None],np.array(spec['grass_color'])+blades[...,None],rgb)
    pigments = {'yellow':[194,160,73], 'white':[211,207,191], 'red':[138,55,45],
                'joint':np.maximum(color-38,0),'curb':np.minimum(color+25,250)}
    for axis,position,width,pigment in spec.get('lines',[]):
        t = u if axis=='x' else v
        distance = np.abs((t-position+.5)%1-.5)
        edge = np.clip((width/2-distance)*min(u.shape)+.5,0,1)
        wear = np.clip(.84+.15*aggregate+.09*fine,.15,1)
        alpha = (edge*wear)[...,None]
        rgb = rgb*(1-alpha)+(pigments[pigment]+(.65*value)[...,None])*alpha
    return Image.fromarray(np.uint8(np.clip(rgb,0,255)))

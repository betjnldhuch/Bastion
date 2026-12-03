"""Periodic flooring patterns drawn in the texture's UV coordinates."""
import numpy as np
from PIL import Image
from facades import joint, draw_facade


def draw_floor(name, spec, u, v, rng, noise, fine):
    finish = spec['finish']
    base = np.asarray(spec['base'], dtype=float)
    if finish == 'flagstones':
        return draw_facade({'type':'quarry','color':base},u,v,rng,noise,fine)
    nx = spec.get('across',6)
    ny = max(1, round(nx*u.shape[0]/u.shape[1]))
    if finish=='checker':
        ny = max(2,2*round(ny/2))
    x,y = nx*u,ny*v
    col,row = x.astype(int),y.astype(int)
    grit,weather = noise(75),noise(6)
    value = 2*fine+3*grit+4*weather
    if finish in ('ground_transition','garden_path','inlay'):
        other = np.asarray(spec['second'],dtype=float)
        if finish=='ground_transition':
            mix = np.clip((v-.23+.13*weather+.05*grit)/.55,0,1)
            value += 8*fine + 10*noise(28) + 7*grit
        elif finish=='garden_path':
            mix = (np.abs(u-.5)<.17+.005*weather).astype(float)
            value += (1-mix)*(8*fine+9*grit)
            value -= mix*30*joint(3*v+.025*weather,.04)
            value -= 22*np.exp(-((np.abs(u-.5)-.17)/.009)**2)
        else:
            mix = (u>.13+1.90*np.abs(v-.5)).astype(float)
            value += mix*8*noise(12)
        base = base+(other-base)*mix[...,None]
        return Image.fromarray(np.uint8(np.clip(base+value[...,None],0,255)))
    if finish in ('ceramic','checker','octagon','tessera'):
        variation = rng.normal(0,5,(ny,nx))[row,col]
        edges = np.maximum(joint(x,.042),joint(y,.042))
        if finish in ('checker','octagon','tessera'):
            light,dark = np.array(spec['light']),np.array(spec['dark'])
            if finish=='checker':
                base = np.where(((col+row)%2)[...,None],light,dark)
            elif finish=='octagon':
                distance = np.minimum(x%1,1-x%1)+np.minimum(y%1,1-y%1)
                base = np.where((distance<.28)[...,None],dark,light)
                edges = np.maximum(edges*(distance>.28),np.exp(-((distance-.28)/.036)**2))
            else:
                mix = rng.random((ny,nx))[row,col,None]
                base = dark + mix*(light-dark)
        value += variation - 26*edges + 4*joint(y-.064,.04)
    elif finish=='boards' or finish=='block_parquet':
        along,across = (v,u) if spec.get('vertical') else (u,v)
        if finish=='block_parquet':
            alternate = ((2*u).astype(int)+(2*v).astype(int))%2==1
            along,across = np.where(alternate,v,u), np.where(alternate,u,v)
            value -= 18*np.maximum(joint(2*u,.025),joint(2*v,.025))
        phase = 2*np.pi*(58*across+.38*noise(4)+.13*np.sin(2*np.pi*along))
        board = (8*across).astype(int)
        value += 6*np.cos(phase)-5*np.cos(phase)**8 + rng.normal(0,6,8)[board]
        value -= 29*joint(8*across,.034)
    elif finish=='leaf_litter':
        dark,light = np.array(spec['dark']),np.array(spec['light'])
        mix = np.clip(.45+.36*noise(18)+.28*grit,0,1)
        base = dark+(light-dark)*mix[...,None]
        value += 7*fine+7*noise(100)
        for _ in range(3):
            xx = (u*64+.30*noise(24))%1-.5
            yy = (v*64+.30*noise(28))%1-.5
            value += 10*np.exp(-((xx+.5*yy)/.12)**2-(yy/.3)**2)
    elif finish=='reed':
        value += 9*np.cos(2*np.pi*32*u) - 12*joint(4*u,.026)
    elif finish=='pile':
        value += 3*np.cos(2*np.pi*96*u)*np.sin(2*np.pi*80*v)+4*fine+4*noise(49)
        if name=='triadcarpet2':
            value += 12*np.cos(2*np.pi*(6*u+6*v))*np.cos(2*np.pi*(6*u-6*v))
    elif finish=='tread':
        dx,dy = (10*u+.5*(row%2))%1-.5,(6*v)%1-.5
        value += 25*np.exp(-((dx-.05)/.18)**2-((dy-.05)/.16)**2)
        value -= 28*np.exp(-((dx+.05)/.18)**2-((dy+.05)/.16)**2)
    else:
        value += 6*noise(19)+5*grit+3*fine
        value -= 12*np.maximum(0,weather+.35*noise(12)-.3)
    return Image.fromarray(np.uint8(np.clip(base+value[...,None],0,255)))

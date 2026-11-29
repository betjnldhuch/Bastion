"""Decorative printed finishes for the existing game prop UVs."""
import numpy as np
from PIL import Image


def draw_livery(u,v,rng,cloud,grain,fine):
    palettes = [
        ((46,52,61),(86,101,115),(239,150,61)),
        ((49,64,68),(81,114,114),(219,171,87)),
        ((55,54,65),(103,93,109),(207,122,93)),
        ((59,62,68),(111,118,124),(223,189,100)),
    ]
    dark, mid, accent = map(np.asarray,palettes[rng.integers(len(palettes))])
    axis = (u+v+rng.random())%1
    zig = np.abs((2*v+rng.random())%1-.5)
    stripe = (axis-.36*zig)%1
    plate = ((3*u+2*v)%1 < .36)[...,None]
    color = np.where(plate,mid,dark)
    color = np.where(((stripe>.08)&(stripe<.12))[...,None],accent,color)
    color = np.where(((stripe>.14)&(stripe<.15))[...,None],mid+30,color)
    print_wear = np.clip((grain+.16*fine-.59)*2,0,1)[...,None]
    color = (1-print_wear)*color+print_wear*(mid+12)
    brushing = 2.4*np.cos(2*np.pi*(126*v+.19*cloud))
    detail = brushing+4*cloud+3*grain+1.8*fine
    return Image.fromarray(np.uint8(np.clip(color+detail[...,None],0,255)))

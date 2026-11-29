"""Draw timber, profiled metal and fasteners to fit architectural material slots."""
import numpy as np
from PIL import Image


def draw_workshop(spec, u, v, rng, noise, fine):
    kind = spec["finish"]
    along, across = (v, u) if spec["vertical"] else (u, v)
    color = np.asarray(spec["color"], dtype=float)
    stain, rough = noise(6), noise(27)
    detail = 5*stain + 3*rough + 2*fine
    if kind in ("plank", "wood", "veneer"):
        bend = .45*noise(4) + .17*rough
        for _ in range(7):
            dx = (along-rng.random()+.5)%1-.5
            dy = (across-rng.random()+.5)%1-.5
            knot = np.exp(-((dx/.09)**2+(dy/.025)**2))
            bend += 1.6*knot
            detail -= 24*knot**4
        rings = 2*np.pi*(spec["pitch"]*across + bend + .22*np.sin(2*np.pi*along))
        detail += 6*np.cos(rings)-8*np.cos(rings)**8+2*np.sin(3*rings)
        if kind=="plank":
            strips = spec["courses"]*across+.008*rough
            idx = np.floor(strips).astype(int)%spec["courses"]
            detail += rng.uniform(-12,12,spec["courses"])[idx]
            gap = np.minimum(strips%1,1-strips%1)
            detail -= 30*np.exp(-(gap/.034)**2)
    elif kind=="endgrain":
        r = np.hypot((u-.49)*1.04,v-.51)
        detail += 16*np.cos(2*np.pi*(r*34+.35*stain+.15*rough))
        detail -= 25*np.exp(-((r-.46)/.021)**2)
    else:
        detail += 2*np.sin(2*np.pi*(124*across+.42*rough))
        phase = spec["courses"]*across
        gap = np.minimum(phase%1,1-phase%1)
        if kind=="rib":
            detail += 14*np.cos(2*np.pi*phase)-10*np.exp(-(gap/.055)**2)
        if kind in ("band","rivet"):
            detail -= 18*np.exp(-(gap/.06)**2)
            detail += 9*np.exp(-((phase%1-.10)/.06)**2)
        if kind=="rivet":
            xx=(u*4)%1-.5
            yy=(v*7)%1-.5
            radius=np.hypot(xx,yy)
            detail += 25*np.exp(-(radius/.093)**2)-18*np.exp(-((radius-.11)/.025)**2)
        if kind in ("rust","rivet"):
            oxide=np.clip((.65*stain+.33*noise(19)+.16*fine-.18)*2.4,0,1)
            color=color+(np.array([137,69,40])-color)*oxide[...,None]
    return Image.fromarray(np.clip(color+detail[...,None],0,255).astype("uint8"))

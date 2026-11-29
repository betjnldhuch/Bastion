"""Original ground cover, with boundary palettes for adjoining terrain tiles."""
import numpy as np
from PIL import Image


def draw_ground(spec, u, v, rng, noise, fine):
    # Preserve the direction of the terrain transition and flatten its ends.
    def blend(t):
        t = np.clip((t - .14) / .72, 0, 1)
        return t*t*(3-2*t)

    sway = noise(6)
    detail = noise(35)
    x = blend(u + .055*sway)[..., None]
    y = blend(v + .055*noise(7))[..., None]
    nw, ne, sw, se = np.array(spec["corners"], dtype=float)
    pigment = (1-y)*((1-x)*nw+x*ne) + y*((1-x)*sw+x*se)
    broad = noise(9)
    granular = noise(93)
    kind = spec["finish"]
    relief = 7*broad + 8*detail + 5*fine + 5*granular
    if kind in ("turf", "scrub"):
        # Individual tufts vary in length and orientation around broad patches.
        a = 2*np.pi*(u*113 + v*71 + 1.8*detail + broad)
        b = 2*np.pi*(v*102 - u*58 + 1.7*granular)
        blades = np.maximum(np.cos(a),0)**6 * np.maximum(np.cos(b),0)
        cover = np.clip(.58 + .80*broad + .28*detail, .10, 1)
        relief += cover*(25*blades + 8*granular - 3)
        pigment += cover[...,None]*np.array([-3,2,-5])
    if kind in ("gravel","scrub","stone"):
        # Rounded chips with an independently lit rim; all cells wrap at the edges.
        rows, cols = 46, max(12,round(46*u.shape[1]/u.shape[0]))
        xx, yy = u*cols, v*rows
        ix, iy = xx.astype(int), yy.astype(int)
        centers = rng.uniform(.23,.77,(rows,cols,2))[iy,ix]
        radius = rng.uniform(.10,.27,(rows,cols))[iy,ix]
        dx, dy = xx-ix-centers[...,0], yy-iy-centers[...,1]
        dist = (dx*dx+1.7*dy*dy)**.5/radius
        relief += np.maximum(1-dist,0)*(22-45*dy/radius)
    if kind=="stone":
        strata = np.sin(2*np.pi*(7*v+u+.63*broad+.12*detail))
        relief += 13*noise(18) - 20*np.exp(-(strata/.16)**2)
    if kind=="sand":
        relief += 4*np.sin(2*np.pi*(18*v+3*u+.61*broad)) + 3*granular
    return Image.fromarray(np.clip(pigment+relief[...,None],0,255).astype("uint8"))

"""Render one repeating, transparent diamond of galvanised wire."""
from pathlib import Path
import numpy as np
from PIL import Image


def draw_wire(width, height):
    v, u = np.mgrid[:height,:width]
    u, v = (u+.5)/width, (v+.5)/height
    # Both wire centres cross at the middle and meet at all four tile corners.
    a = (u-v+.5)%1-.5
    b = (u+v+.5)%1-.5
    distance = np.minimum(abs(a),abs(b))
    radius = .033
    alpha = np.clip((radius-distance)*min(width,height)+.5,0,1)
    section = np.where(abs(a)<abs(b),a,b)/radius
    profile = 65*np.sqrt(np.maximum(0,1-section**2))-27*section
    with Image.open(Path(__file__).with_name("wire-master.png")) as master:
        sample = master.convert("L").crop((99,132,148,162)).resize((width,height))
    patina = np.asarray(sample,dtype=float)
    shade = 74+profile+.18*(patina-patina.mean())
    rgba = np.stack((shade+6,shade+7,shade+8,255*alpha),axis=-1)
    return Image.fromarray(np.uint8(np.clip(rgba,0,255)))

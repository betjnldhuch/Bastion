"""Color and fit original bark and hedge swatches to vegetation models."""
from pathlib import Path
from functools import lru_cache
import numpy as np
from PIL import Image


@lru_cache(maxsize=2)
def swatch(finish):
    with Image.open(Path(__file__).with_name(finish + "-master.png")) as im:
        return np.asarray(im.convert("RGB").resize((768,768),Image.Resampling.LANCZOS))


def draw_plant(spec,width,height,rng):
    tile = swatch(spec["finish"])
    # Crossfade only the outer edges before wrapping the photography.
    a = tile.astype(float)
    edge = 48
    for axis in (0,1):
        s = a.swapaxes(axis,0)
        ends = (s[:edge] + s[-edge:][::-1])*.5
        weight = np.linspace(1,0,edge)[:,None,None]
        s[:edge] = s[:edge]*(1-weight)+ends*weight
        s[-edge:] = s[-edge:]*(1-weight[::-1])+ends[::-1]*weight[::-1]
    if rng.integers(2):
        a=a[:,::-1]
    a=np.roll(a,tuple(rng.integers(0,768,2)),axis=(0,1))
    if spec["finish"]=="hedge":
        a=np.rot90(a,int(rng.integers(4)))
    a=a-np.median(a,axis=(0,1))+spec["color"]
    im=Image.fromarray(np.uint8(np.clip(a,0,255)))
    # Keep leaf size consistent on wide rectangles.
    nx=max(1,round(width/height))
    ny=max(1,round(height/width))
    return Image.fromarray(np.tile(np.asarray(im),(min(ny,4),min(nx,4),1))).resize((width,height),Image.Resampling.LANCZOS)

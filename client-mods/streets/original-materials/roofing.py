"""Draw periodic roof coverings in normalized UV coordinates."""
import numpy as np
from PIL import Image


def render_roof(name, spec, x, y, rng, noise, fine):
    family = spec['type']
    color = np.asarray(spec['color'])
    weather = noise(6)
    tone = 6 * weather + 3 * noise(31) + 2.5 * fine
    tau = 2 * np.pi
    if family == 'membrane':
        tone += 7 * noise(13) + 5 * noise(83)
        if name in ('ws_rooftarmac1', 'garage_roof'):
            tone += 11 * weather + 7 * fine
        else:
            seam = (3*x + .004*noise(8)) % 1
            tone -= 5*np.exp(-(seam/.019)**2)
    elif family == 'slate':
        rows = int(rng.integers(7,12))
        cols = int(rng.integers(4,9))
        v = (rows*y + .021*noise(22)) % rows
        row = v.astype(int)
        u = (cols*x + .5*(row%2) + .014*noise(26)) % cols
        col = u.astype(int)
        tone += rng.normal(0,8,(rows,cols))[row,col]
        tone += 7*(v%1) - 30*np.exp(-(np.minimum(v%1,1-v%1)/.072)**2)
        tone -= 20*np.exp(-(np.minimum(u%1,1-u%1)/.032)**2)
        tone += (7 if name=='sw_cabinroof' else 3)*noise(55)
    elif family == 'pantile':
        # Round pans repeat across the slope. Each course shades the one below it.
        cols = {'sl_clayroof01':7,'lasjmroof':5,'roof11new':9,'rooftoprd128':5}.get(name,3)
        rows = {'sl_clayroof01':7,'lasjmroof':6,'roof11new':4,'rooftoprd128':4}.get(name,2)
        u = (cols*x+.012*noise(8)) % 1
        ridge = .5+.5*np.cos(tau*u)
        v = (rows*y - .19*ridge + .015*noise(9)) % rows
        tone += 29*(ridge**2-.38) + 13*np.sin(tau*u)
        tone += rng.normal(0,4,(rows,cols))[v.astype(int),(cols*x).astype(int)]
        tone -= 34*np.exp(-(np.minimum(v%1,1-v%1)/.072)**2)
        tone += 9*np.exp(-((v%1-.12)/.08)**2)
    else:
        count = int(rng.integers(14,24)) if family=='corrugated' else int(rng.integers(3,7))
        phase = (count*x + .008*noise(6)) % 1
        if family=='corrugated':
            tone += 13*np.cos(tau*phase)+4*np.sin(2*tau*phase)
        else:
            tone -= 25*np.exp(-((phase-.07)/.045)**2)
            tone += 18*np.exp(-((phase-.15)/.05)**2)
        tone += 4*np.cos(tau*(46*x+.22*weather))
    return Image.fromarray(np.uint8(np.clip(color + tone[...,None],0,255)))

"""Render exterior doors from a painted steel swatch and normalized joinery layouts."""
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw


def draw_door(spec, width, height):
    style = spec["layout"]
    color = np.asarray(spec["color"], dtype=float)
    with Image.open(Path(__file__).with_name("roller-steel.png")) as master:
        swatch = master.convert("L").resize((width, height), Image.Resampling.LANCZOS)
    grain = np.asarray(swatch, dtype=float)
    y, x = np.mgrid[:height, :width]
    u, v = (x + .5) / width, (y + .5) / height
    detail = (grain - np.median(grain)) * (.65 if style in ("roller","bare","paired") else .14)
    # Shallow relief and dirt collect under the lintel and along the side tracks.
    detail -= 16 * np.exp(-v * 22) + 9 * np.exp(-np.minimum(u, 1-u) * 65)
    if style in ("section","vents","window","glazed","band","sign"):
        row = (v * spec["rows"]) % 1
        detail += 7*np.exp(-((row-.045)/.04)**2) - 24*np.exp(-(np.minimum(row,1-row)/.024)**2)
    rgb = np.clip(color + detail[...,None], 0, 255)
    result = Image.fromarray(rgb.astype("uint8"))
    draw = ImageDraw.Draw(result)
    def box(a,b,c,d,fill):
        draw.rectangle((round(a*(width-1)),round(b*(height-1)),round(c*(width-1)),round(d*(height-1))),fill=fill)
    def tint(delta):
        return tuple(np.clip(color+delta,0,255).astype(int))
    if style != "bare":
        for left in (0,.975):
            box(left,0,left+.025,1,tint(-28))
            box(left+.011,0,left+.014,1,tint(8))
        box(0,0,1,.018,tint(-31))
    if style in ("window","paired","band","glazed"):
        cols = 4 if style in ("band","glazed") else 2
        bands = [.08,.32,.56,.80] if style=="glazed" else [.31 if style=="window" else .53]
        for top in bands:
            for i in range(cols):
                left = .05+i*(.92/cols)
                right = left+.87/cols
                tall = .14 if style!="paired" else .06
                box(left,top,right,top+tall,tint(12))
                box(left+.007,top+.005,right-.007,top+tall-.009,(36,43,46))
                box(left+.015,top+.012,right-.016,top+.024,(71,80,81))
    if style=="vents":
        for left in (.09,.77):
            for i in range(4):
                box(left,.78+i*.018,left+.12,.787+i*.018,tint(-40))
    if style in ("roller","section","sign"):
        box(.473,.60,.527,.621,tint(-53))
        box(.48,.604,.52,.609,tint(19))
    if style=="sign":
        box(.40,.23,.60,.33,(225,214,188))
        box(.416,.248,.584,.27,(149,58,47))
        box(.438,.287,.562,.297,(85,78,70))
    return result

"""Seeded, periodic wood and metal albedo textures."""
import numpy as np
from PIL import Image, ImageDraw


def draw_surface(name, spec, x, y, rng, noise, fine):
    family, color, vertical = spec
    along, across = (y, x) if vertical else (x, y)
    tau = 2 * np.pi
    base = np.array(color)
    value = 5 * noise(5) + 3 * noise(19) + 2 * fine
    tint = np.zeros(3)
    if name in ('sa_wood04_128', 'sa_wood03_128', 'sa_wood01_128'):
        # Alternating over-and-under strips, with diagonal cane on the pale weave.
        u,v = (x+y,y-x) if name=='sa_wood01_128' else (x,y)
        u,v = 8*u,8*v
        horizontal = (np.floor(u)+np.floor(v)) % 2 == 0
        strip = np.where(horizontal,v%1,u%1)
        value += 16*np.sin(np.pi*strip) - 28*(np.abs(strip-.5)>.46)
        value += 4*np.cos(tau*7*strip)
    elif name=='woodfloor1':
        u,v = x*2,y*2
        strip = np.where((u.astype(int)+v.astype(int))%2==0, u, v)*5
        value += 6*np.cos(tau*(8*strip+.24*noise(6))) - 28*np.exp(-((strip%1)/.04)**2)
        value += rng.uniform(-12,12,(2,2,5))[v.astype(int),u.astype(int),strip.astype(int)%5]
    elif family in ('boards', 'grainwood'):
        count = int(rng.integers(4, 8))
        warp = .55 * noise(4) + .16 * noise(8)
        # Bend growth rings locally around knots, wrapping at the UV boundary.
        for _ in range(count):
            dx = (along - rng.random() + .5) % 1 - .5
            dy = (across - rng.random() + .5) % 1 - .5
            knot = np.exp(-((dx/.075)**2 + (dy/.026)**2))
            warp += 1.9 * knot
            value -= 20 * knot**3
        phase = tau * (across * rng.integers(24, 48) + warp)
        value += 5 * np.sin(phase) - 6 * np.cos(phase)**8
        value += 3 * np.sin(3*phase + noise(9))
        if family == 'boards':
            plank = (count*across + .008*noise(12)) % count
            value += rng.uniform(-9, 9, count)[plank.astype(int)]
            gap = np.minimum(plank % 1, 1-plank % 1)
            value -= 36 * np.exp(-(gap/.024)**2)
    elif family == 'steel':
        value += 2 * np.sin(tau*(117*across + .35*noise(6)))
        if name in ('bluemetal02','bluemetal05','greymetal','ws_greymetal_small','redmetal','metalox64'):
            chips = np.clip((noise(9)+.58*noise(45)+.16*fine-.30)*2.6,0,1)
            primer = np.array([127,112,94]) if 'grey' not in name else np.array([180,177,170])
            tint = chips[...,None]*(primer-base)
        for _ in range(28):
            u,v = rng.random(2)
            cx,cy = (v,u) if vertical else (u,v)
            height,width = value.shape
            rx,ry = (.007,.09) if vertical else (.09,.007)
            cols = np.arange(int((cx-rx)*width)-1,int((cx+rx)*width)+2) % width
            rows = np.arange(int((cy-ry)*height)-1,int((cy+ry)*height)+2) % height
            region = np.ix_(rows,cols)
            dx = (along[region]-u+.5) % 1 - .5
            dy = (across[region]-v+.5) % 1 - .5
            scratch = np.exp(-((dy-.025*dx)/.0018)**2 - (dx/.048)**4)
            value[region] += rng.uniform(-15,18)*scratch
    elif family == 'oxidized':
        corrosion = noise(6) + .52*noise(19) + .22*noise(72)
        oxide = np.clip(corrosion*2+.18, 0, 1)
        tint = (oxide-oxide.mean())[...,None]*np.array([32, -5, -24])
        value += 14*corrosion + oxide*(6*fine-7)
    if name in ('metalic128','ap_metal1','metal3_128','sa_wood05_128','ws_chipboard2'):
        coord = x+y if name=='ws_chipboard2' else across
        count = 5 if name=='ws_chipboard2' else 4
        value += 22*np.cos(tau*count*coord) + 9*np.sin(2*tau*count*coord)
    if name=='a51_metal1':
        for seam in (.14,.73):
            value -= 45*np.exp(-((y-seam)/.015)**2)
            radius = ((x*6+.5)%1-.5)**2 + ((y-seam-.045)*6)**2
            value += np.where(radius<.012, -28+24*np.sin(y*90), 0)
    if name=='sw_barnwood3':
        tint = np.where(((y>.30)&(y<.60))[...,None], np.array([25,30,52]), 0)
    if name=='buoyrust_128':
        tint = tint + (y<.48)[...,None]*np.array([47,-8,-9])
    if name in ('woodboards1','gs_wood1'):
        frame = (y<.11) if name=='woodboards1' else (np.minimum(x,1-x)<.07)
        value = np.where(frame, 7*noise(12)+5*np.sin(tau*65*(y if name=='woodboards1' else x)),value)
        value -= 16*(np.abs(y-.11)<.008 if name=='woodboards1' else np.abs(np.minimum(x,1-x)-.07)<.008)
    rgb = np.clip(base + value[...,None] + tint, 0, 255).astype('uint8')
    image = Image.fromarray(rgb)
    if name=='yellowmetal':
        draw = ImageDraw.Draw(image)
        w,h = image.size
        triangle = [(int(w*a),int(h*b)) for a,b in ((.62,.05),(.47,.36),(.77,.36))]
        draw.polygon(triangle,fill=(216,179,57),outline=(40,38,30),width=max(1,w//130))
        draw.line((int(w*.62),int(h*.15),int(w*.62),int(h*.26)),fill=(40,38,30),width=max(1,w//75))
        draw.ellipse((w*.61,h*.29,w*.63,h*.31),fill=(40,38,30))
    if family == 'pressed' and name!='ws_chipboard2':
        draw = ImageDraw.Draw(image)
        width, height = image.size
        for _ in range(width*height//15):
            px, py = rng.integers(width), rng.integers(height)
            dx, dy = rng.integers(-6, 7, 2)
            points = [(px-dx, py-dy), (px+dx, py+dy), (px+dy//2, py-dx//2)]
            shade = tuple(np.clip(base + rng.normal(0, 15), 0, 255).astype(int))
            for ox in ([0,width] if px<7 else [0,-width] if px>=width-7 else [0]):
                for oy in ([0,height] if py<7 else [0,-height] if py>=height-7 else [0]):
                    draw.polygon([(a+ox,b+oy) for a,b in points], fill=shade)
    return image

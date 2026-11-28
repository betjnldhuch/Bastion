# Мини-карта и карта в меню паузы в стиле Bastion (ПК).
# Карта в игре собрана из 144 тайлов radar00..radar143.txd (12x12, по 128 px) в models/gta3.img.
# Геометрию берём из оригинальных тайлов игрока, а цвета переносим с образца, который ChatGPT
# перекрасил (../map/src/style_sample.png = кусок SAMPLE_BOX оригинальной карты). Дороги, берега и
# кварталы остаются на своих местах, поэтому метки и GPS не съезжают.
# Рамка, «N» и стрелка игрока — в hud.txd (build_radar.py, HUD_ART).
#   python build_map.py [папка с оригинальными radarNN.txd]
# Без аргумента используется сохранённая геометрия карты Bastion.
# Пишет launcher/client-pack/pack/models/gta3.img/radarNN.txd и ../map/preview.png.
# Одновременно пишет BTX для телефона. Затем обновить манифест make-client-pack.ps1.
import os, sys
import numpy as np
from PIL import Image, ImageFilter, ImageOps
HERE = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, HERE)
import rw, txdpatch
import build_mobile
SRC = os.path.join(HERE, '..', 'map', 'src')
SAMPLE_BOX = (880, 960, 1392, 1472)   # кусок карты 1536x1536, который отдавали в ChatGPT
DESERT = (156, 133, 115)              # пустыня в оригинале; в образце её нет, цвет из промпта
DESERT_TO = np.array([58, 51, 38])

def is_road(a): return a.max(-1) < 75

def load_tiles(d):
    full = Image.new('RGB', (1536, 1536)); names = []
    for i in range(144):
        b = open(os.path.join(d, 'radar%02d.txd' % i), 'rb').read()
        name, im = next(iter(rw.txd_images(b).items()))
        names.append(name)
        full.paste(im.convert('RGB').resize((128, 128)), ((i % 12) * 128, (i // 12) * 128))
    return full, names

def restyle(full):
    O = np.asarray(full).astype(np.int32)
    x0, y0, x1, y1 = SAMPLE_BOX
    oc = O[y0:y1, x0:x1]
    G = np.asarray(Image.open(os.path.join(SRC, 'style_sample.png')).convert('RGB')
                   .resize((x1 - x0, y1 - y0), Image.LANCZOS)).astype(np.int32)
    Q = 16
    key = lambda a: (a[..., 0] // Q) * 256 + (a[..., 1] // Q) * 16 + (a[..., 2] // Q)
    cen = lambda k: np.stack([(k // 256) * Q + 8, (k // 16 % 16) * Q + 8, (k % 16) * Q + 8], 1)
    rm = is_road(oc)
    k, g = key(oc)[~rm], G[~rm]
    keys, vals = [], []
    for kk in np.unique(k):
        sel = g[k == kk]
        if len(sel) >= 20: keys.append(kk); vals.append(np.median(sel, 0))
    keys, vals = np.array(keys), np.array(vals)
    road_c = np.median(G[rm & (G.min(-1) > 120)], 0)
    fk = key(O)
    uk, inv = np.unique(fk, return_inverse=True)
    near = ((cen(uk)[:, None, :] - cen(keys)[None]) ** 2).sum(-1).argmin(1)
    out = vals[near][inv.reshape(fk.shape)]
    R = is_road(O)
    des = (np.abs(O - np.array(DESERT)).max(-1) < 22) & ~R
    out[des] = (DESERT_TO * (O.mean(-1, keepdims=True) / np.mean(DESERT)))[des]
    out[R] = road_c
    return Image.fromarray(out.clip(0, 255).astype(np.uint8))

PACK = os.path.join(HERE, '..', '..', 'launcher', 'client-pack', 'pack', 'models', 'gta3.img')

def engrave(geography):
    # Take the terrain engraving from the illustration. Streets,
    # bridges, water and land boundaries come from the registered radar tiles.
    art = Image.open(os.path.join(SRC, 'engraving.png')).convert('RGB')
    rgb = np.asarray(geography.convert('RGB')).astype(np.int16)
    r, g, b = rgb.transpose(2, 0, 1)
    size = (3072, 3072)
    def mask(a):
        return Image.fromarray(a.astype(np.uint8) * 255).resize(size, Image.Resampling.BICUBIC)

    # Transfer the illustration's actual local relief, excluding its bright
    # road ink. Keep a flat base wherever the two maps classify land differently.
    red, green, blue = np.asarray(art, dtype=np.int16).transpose(2, 0, 1)
    light = np.asarray(ImageOps.grayscale(art), dtype=np.float32)
    road_ink = (red > 160) & (green > 145) & (blue > 102)
    no_ink = Image.fromarray((~road_ink).astype(np.uint8) * 255).filter(ImageFilter.MinFilter(5))
    no_ink = np.asarray(no_ink) > 0

    def material(base, matching, mid, strength):
        tone = np.clip((light - mid) * strength, -28, 39)
        detail = np.where(matching & no_ink, tone, 0).astype(np.float32)
        tint = np.asarray(Image.fromarray(detail).resize(size, Image.Resampling.BICUBIC))
        return Image.fromarray(np.uint8(np.clip(np.array(base) + tint[..., None], 0, 255)))

    urban = (np.abs(red - green) < 15) & (np.abs(green - blue) < 14)
    city = material((43, 55, 65), urban, 51, .59)
    for region, base, matching, mid, strength in (
        ((b > g + 9) & (g > r + 12), (9, 48, 61), (green > red + 16) & (blue > green), 33, .65),
        ((g > b + 4) & (g > r + 4), (53, 75, 52), (green > blue + 7) & (red < green + 16), 53, .56),
        ((r > b + 6) & (r >= g - 2), (113, 86, 50), (red > green + 10) & (green > blue + 12), 84, .68),
    ):
        city.paste(material(base, matching, mid, strength), mask=mask(region))

    # Small differences in the game's terrain palette still distinguish parks,
    # building footprints and airfields inside each material.
    shade = np.clip((r + g + b) / 3 - 47, -17, 21)
    relief = np.asarray(Image.fromarray(shade.astype(np.float32)).resize(size, Image.Resampling.BICUBIC))
    city = Image.fromarray(np.uint8(np.clip(np.asarray(city) + relief[..., None] * .68, 0, 255)))
    roads = mask((r > 150) & (g > 150) & (b > 150)).filter(ImageFilter.GaussianBlur(.52))
    line = np.asarray(roads, dtype=np.float32)
    roads = Image.fromarray(np.uint8(np.clip((line - 55) * 255 / 145, 0, 255)))
    city.paste((36, 39, 39), mask=roads.filter(ImageFilter.MaxFilter(3)))
    city.paste((231, 211, 165), mask=roads)
    return city

def main():
    tiles_dir = sys.argv[1] if len(sys.argv) > 1 else PACK
    if len(sys.argv) > 1:
        full, _ = load_tiles(tiles_dir)
        geography = restyle(full)
    else:
        geography = Image.open(os.path.join(SRC, 'geography.png'))
    styled = engrave(geography)
    styled.save(os.path.join(SRC, '..', 'preview.png'))
    for i in range(144):
        filename = 'radar%02d.txd' % i
        template = os.path.join(tiles_dir, filename)
        name, = txdpatch.read(template)
        x, y = (i % 12) * 256, (i // 12) * 256
        tile = styled.crop((x, y, x + 256, y + 256))
        txdpatch.patch(template, os.path.join(PACK, filename), {name: tile})
        with open(os.path.join(build_mobile.OUT, 'tex', name.lower() + '.btx'), 'wb') as mobile:
            mobile.write(build_mobile.btx(tile))
    build_mobile.write_version()
    print('готово: 144 тайла в', os.path.normpath(PACK))

if __name__ == '__main__': main()

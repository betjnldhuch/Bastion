# Переносит нашу графику из ПК-пака лаунчера в APK телефона.
#   python build_mobile.py            (из любой папки)
# Берёт launcher/client-pack/pack/models (то, что ставит ПК-лаунчер) и пишет
# mobile/launcher/app/src/main/assets/bastion-mods/:
#   tex/<имя>.btx  — наши текстуры (и значки оружия из ../weapons/src): 'BTX1', ширина, высота, размер, zlib(RGBA)
#   img/gta3/*.dff — модели маркеров (лаунчер телефона дописывает их в gta3.img)
#   version.txt    — хэш содержимого: по нему лаунчер понимает, что пора обновить файлы
# На телефоне текстуры GTA лежат в texdb, а не в txd, поэтому клиент подменяет их по имени
# (samp-mobile-patches/cpp/bastion_textures.cpp). Запускать после каждой сборки txd для ПК.
import hashlib, json, os, shutil, struct, sys, zlib
from pathlib import Path
HERE = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, HERE)
import rw, txdpatch
from PIL import Image
from build_radar import MAP as RADAR_MAP, HUD_ART
from build_weapons import WEAPONS, SRC as WEAPON_SRC
from build_streets import mobile_images as street_images
from transport_textures import mobile_transport

ROOT = os.path.normpath(os.path.join(HERE, '..', '..'))
PACK = os.path.join(ROOT, 'launcher', 'client-pack', 'pack', 'models')
OUT = os.path.join(ROOT, 'mobile', 'launcher', 'app', 'src', 'main', 'assets', 'bastion-mods')

def ours(path):
    """Имена текстур, которые записал txdpatch.native (A8R8G8B8 с мипмапами), — это наши."""
    b = open(path, 'rb').read(); names = []
    for t, s, e in rw.chunks(b, 0, len(b)):
        if t != 0x16: continue
        for ct, cs, ce in rw.chunks(b, s, e):
            if ct != 0x15: continue
            ss = next(x for x in rw.chunks(b, cs, ce) if x[0] == 1)[1]
            name = b[ss + 8:ss + 40].split(b'\0')[0].decode('latin1')
            fmt, d3d = struct.unpack_from('<II', b, ss + 72)
            if (fmt == 0x8500 and d3d == 21) or name.startswith('bst_v_'):
                names.append(name)
    return names

# The client retains override textures in memory. Cap character atlases on Android.
SKIN_TEXTURES = frozenset((
    "lapd1 sfpd1 lvpd1 csher dsher tenpenny fbi wmomib bmymib "
    "army wmysgrd laemt lvemt sfemt wmosci fam1 fam2 fam3 "
    "sweet ballas1 ballas2 ballas3 vla1 vla2 vla3 omyst ofyst "
    "male01 wmybmx wmydrug hmyri swmyhp1 bfyri hfyri wfyst "
).split())

def btx(im, key=None):
    im = im.convert('RGBA')
    if (key in SKIN_TEXTURES or (key or '').startswith('bst_v_')) and max(im.size) > 512:
        im.thumbnail((512, 512), Image.Resampling.LANCZOS)
    raw = im.tobytes()
    z = zlib.compress(raw, 9)
    return b'BTX1' + struct.pack('<III', im.width, im.height, len(z)) + z

def write_version():
    h = hashlib.sha256()
    for directory, suffix in (('tex', '.btx'), (os.path.join('img', 'gta3'), '.dff')):
        path = os.path.join(OUT, directory)
        for f in sorted(f for f in os.listdir(path) if f.endswith(suffix)):
            key = f[:-4] if suffix == '.btx' else f
            with open(os.path.join(path, f), 'rb') as asset:
                h.update(key.encode() + asset.read())
    with open(os.path.join(OUT, 'version.txt'), 'w', newline='\n') as stamp:
        stamp.write(h.hexdigest()[:16] + '\n')

def ped_textures(pack):
    rules = pack.parent.parent / 'ped-textures.json'
    if not rules.is_file():
        return
    for filename, keys in json.loads(rules.read_bytes()).items():
        images = txdpatch.read_bcn((pack / 'gta3.img' / filename).read_bytes())
        images = {name.lower(): image for name, image in images.items()}
        for key in keys:
            image = images[key].copy()
            image.thumbnail((256, 256), Image.Resampling.LANCZOS)
            yield key, image

def main():
    shutil.rmtree(OUT, ignore_errors=True)
    os.makedirs(os.path.join(OUT, 'tex')); os.makedirs(os.path.join(OUT, 'img', 'gta3'))
    radar = {tex.lower() for _, tex, _ in RADAR_MAP} | {tex.lower() for tex, _ in HUD_ART}
    textures = {}
    for dirpath, _, files in os.walk(PACK):
        for f in sorted(files):
            p = os.path.join(dirpath, f)
            if f.endswith('.dff'):
                shutil.copy(p, os.path.join(OUT, 'img', 'gta3', f)); continue
            if not f.endswith('.txd'): continue
            names = ours(p)
            if f == 'hud.txd': names = [n for n in names if n.lower() in radar]
            if not names: continue
            imgs = txdpatch.read(p)
            for n in names:
                key = n.lower()
                if key in textures: continue          # одна и та же картинка в двух txd (24/7)
                textures[key] = imgs[n]
    # значки оружия: на ПК лаунчер вписывает их в txd оружия (build_weapons.py), здесь — по имени текстуры
    for model in WEAPONS:
        textures.setdefault((model + 'icon').lower(), Image.open(os.path.join(WEAPON_SRC, model + '.png')).convert('RGBA'))
    textures.update(street_images())
    for additions in (ped_textures(Path(PACK)), mobile_transport(PACK)):
        for key, image in additions:
            if key in textures:
                raise ValueError(f'Texture name is already in use: {key}')
            textures[key] = image
    vehicle_models = Path(ROOT) / 'client-mods' / 'transport' / 'android-models'
    for model in sorted(vehicle_models.glob('*.dff')):
        shutil.copyfile(model, Path(OUT) / 'img' / 'gta3' / model.name)
    for key in sorted(textures):
        data = btx(textures[key], key)
        open(os.path.join(OUT, 'tex', key + '.btx'), 'wb').write(data)
    write_version()
    print('готово:', len(textures), 'текстур,', len(os.listdir(os.path.join(OUT, 'img', 'gta3'))), 'dff ->', OUT)

if __name__ == '__main__': main()

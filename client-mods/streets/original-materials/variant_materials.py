"""Build dictionary-specific PC entries and model-routed mobile entries."""
import io
import json
import re
import struct
import zlib

from PIL import Image


def package(root, inventory, archive, encoder, native_rgba, entries):
    manifest = json.loads((root / 'variants.json').read_bytes())
    slots = manifest['slots']
    if set(manifest['files']) != {row['id'] for ds in slots.values() for row in ds.values()}:
        raise ValueError('Unbound variant')
    archive.write(root / 'variants.json', 'source/variants.json')
    archive.write(root / 'variant_materials.py', 'source/variant_materials.py')
    for key, dictionaries in slots.items():
        if (root / 'png' / (key + '.png')).exists():
            raise ValueError(f'Global override shadows variants of {key}')
        if set(dictionaries) != {slot[1] for slot in inventory[key]}:
            raise ValueError(f'Incomplete dictionary mapping for {key}')
        cache = {}
        for name, dictionary, w, h, alpha in inventory[key]:
            row = dictionaries[dictionary]
            token, mask = row['id'], row['mask']
            spec = manifest['files'][token]
            if not re.fullmatch('bv_[0-9a-f]{16}', token) or token in inventory or spec['name'] != key:
                raise ValueError(token)
            if spec['alpha'] != bool(alpha) or spec['aspect'] != w / h:
                raise ValueError((token, dictionary))
            if token not in cache:
                source = (root / 'variants' / (token + '.png')).read_bytes()
                im = Image.open(io.BytesIO(source)).convert('RGBA')
                if (im.width * h != im.height * w or
                        (im.getchannel('A').getextrema()[0] < 255) != bool(alpha)):
                    raise ValueError((token, im.size, im.getextrema()))
                cache[token] = im
                archive.writestr('source/variants/' + token + '.png', source)
                mobile = im.copy()
                mobile.thumbnail((256, 256), Image.Resampling.LANCZOS)
                body = zlib.compress(mobile.tobytes(), 9)
                archive.writestr('Android/SAMP/bastion/tex/' + token + '.btx',
                                 struct.pack('<4sIII', b'BTX1', *mobile.size, len(body)) + body)
            im = cache[token]
            if alpha:
                native = native_rgba(name, mask, im, 0x1106, encoder.RW_VERSION)
            else:
                native = encoder.encode_street_image(name, im.convert('RGB'))
                native = native[:64] + mask.encode('ascii').ljust(32, b'\0') + native[96:]
            archive.writestr(f'PC/pack/models/gta3.img/{dictionary}.txd/{name}.tex', native)
            entries.append([key, dictionary])

    # Some ordinary textures have a shared fallback but need a different
    # resolution or opacity for specific models, including distant buildings.
    extra = json.loads((root / 'mobile-variants.json').read_bytes())
    archive.write(root / 'mobile-variants.json', 'source/mobile-variants.json')
    limits = json.loads((root / 'bastion-world-assets.json').read_bytes())['alpha_maxima']
    if set(extra['files']) != {token for ds in extra['slots'].values() for token in ds.values()}:
        raise ValueError('Unbound mobile variant')
    for token, spec in extra['files'].items():
        key = spec['key']
        width, height = spec['size']
        cap = spec['peak']
        if (not re.fullmatch('bv_[0-9a-f]{16}', token) or token in inventory
                or token in manifest['files'] or not 0 < min(width, height) <= max(width, height) <= 256):
            raise ValueError(token)
        with Image.open(root / 'png' / (key + '.png')) as source:
            image = source.copy()
        if image.size != (width, height):
            image = image.resize((width, height), Image.Resampling.LANCZOS)
        mobile = image.convert('RGBA')
        channel = mobile.getchannel('A')
        peak = channel.getextrema()[1]
        if not 0 < cap <= peak:
            raise ValueError((key, cap, peak))
        if cap < peak:
            mobile.putalpha(channel.point([min(255, round(v * cap / peak)) for v in range(256)]))
        body = zlib.compress(mobile.tobytes(), 9)
        archive.writestr('Android/SAMP/bastion/tex/' + token + '.btx',
                         struct.pack('<4sIII', b'BTX1', width, height, len(body)) + body)
    for key, dictionaries in extra['slots'].items():
        sizes = {d: (w, h) for _, d, w, h, _ in inventory[key]}
        for dictionary, token in dictionaries.items():
            w, h = sizes[dictionary]
            spec = extra['files'][token]
            width, height = spec['size']
            if (spec['key'] != key or width * h != height * w
                    or spec['peak'] != limits.get(key, {}).get(dictionary, 255)):
                raise ValueError((key, dictionary, token))

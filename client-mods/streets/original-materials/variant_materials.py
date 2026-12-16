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

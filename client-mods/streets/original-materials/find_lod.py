"""Print distant materials that can reuse a completed PNG. Takes a local gta3.img."""
import argparse
from collections import defaultdict
import hashlib
import json
from pathlib import Path
import re
import struct
import sys

import numpy as np
from PIL import Image

ROOT = Path(__file__).resolve().parent
sys.path.insert(0, str(ROOT.parents[1] / 'tools'))
from rw import chunks


def images(data):
    for kind, start, end in chunks(data, 0, len(data)):
        if kind != 22:
            continue
        for kind, a, b in chunks(data, start, end):
            if kind != 21:
                continue
            for kind, pos, stop in chunks(data, a, b):
                if kind != 1:
                    continue
                name = data[pos+8:pos+40].partition(b'\0')[0].decode('latin1')
                fmt, w, h = struct.unpack_from('<IHH', data, pos+76)
                size = struct.unpack_from('<I', data, pos+88)[0]
                pixels = data[pos+92:min(stop,pos+92+size)]
                decoders = {b'DXT1':1, b'DXT3':2, b'DXT5':3}
                decoder = decoders.get(fmt.to_bytes(4,'little'))
                if decoder:
                    yield name, Image.frombytes('RGBA',(w,h),pixels,'bcn',decoder)
                elif fmt in (21,22) and size in (3*w*h,4*w*h):
                    layout = 'BGRA' if fmt==21 and size==4*w*h else 'BGRX' if size==4*w*h else 'BGR'
                    mode = 'RGBA' if layout=='BGRA' else 'RGB'
                    yield name, Image.frombytes(mode,(w,h),pixels,'raw',layout).convert('RGBA')
                break


def family(name):
    return re.sub(r'lod|128|256|512|64|_', '', name)


def scan(path):
    inventory = json.loads((ROOT/'inventory.json').read_bytes())
    ready = {p.stem.lower() for p in (ROOT/'png').glob('*.png')} & inventory.keys()
    existing = json.loads((ROOT/'material-aliases.json').read_bytes())
    ready.difference_update(existing)
    eligible = {k for k,v in inventory.items() if not any(row[4] for row in v)}
    names = ready | {k for k in eligible if 'lod' in k}
    dictionaries = {row[1]+'.txd' for k in names for row in inventory[k]}
    fingerprints = defaultdict(set)
    samples = {}
    seen = defaultdict(set)
    with path.open('rb') as f:
        if f.read(4)!=b'VER2':
            raise ValueError('Expected a GTA IMG v2 archive')
        count, = struct.unpack('<I',f.read(4))
        table = f.read(count*32)
        for sector,length,allocated,raw in struct.iter_unpack('<IHH24s',table):
            dictionary = raw.partition(b'\0')[0].decode('latin1').lower()
            if dictionary not in dictionaries:
                continue
            f.seek(sector*2048)
            for name,image in images(f.read((length or allocated)*2048)):
                k = name.lower()
                if k not in names:
                    continue
                seen[k].add((name,dictionary[:-4]))
                digest = (image.size,hashlib.sha256(image.tobytes()).digest())
                fingerprints[k].add(digest)
                if digest not in samples:
                    size = (min(32,image.width), min(32,image.height))
                    samples[digest] = np.array(image.convert('RGB').resize(size,Image.Resampling.BOX),float)
    valid = {k for k in names & eligible if seen[k]=={(r[0],r[1]) for r in inventory[k]} and len(fingerprints[k])==1}
    by_digest, by_family = defaultdict(list), defaultdict(list)
    for k in ready & valid:
        by_digest[next(iter(fingerprints[k]))].append(k)
        if 'lod' not in k:
            by_family[family(k)].append(k)
    result = {}
    for k in sorted(valid-ready):
        digest, = fingerprints[k]
        exact = by_digest[digest]
        if len(exact)==1:
            result[k] = exact[0]
            continue
        candidates = by_family[family(k)]
        if len(candidates)!=1:
            continue
        master, = candidates
        ref, = fingerprints[master]
        (w,h),(mw,mh) = digest[0], ref[0]
        a,b = samples[digest],samples[ref]
        if w>mw or w*mh!=h*mw or a.shape!=b.shape:
            continue
        la,lb = a.mean(2).ravel(),b.mean(2).ravel()
        if min(la.std(),lb.std())>=3 and np.abs(a-b).mean()<=6 and np.corrcoef(la,lb)[0,1]>=.90:
            result[k] = master
    return result


if __name__=='__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('archive',type=Path)
    print(json.dumps(scan(parser.parse_args().archive),indent=2,sort_keys=True))

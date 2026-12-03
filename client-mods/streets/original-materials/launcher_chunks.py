"""Make reproducible launcher downloads, keeping each texture dictionary together."""
import argparse
import hashlib
import shutil
from collections import defaultdict
from pathlib import Path
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo


def build(source, directory, revision):
    groups = defaultdict(list)
    directory.mkdir(parents=True, exist_ok=True)
    with ZipFile(source) as archive:
        for path in archive.namelist():
            if path.startswith('PC/pack/models/gta3.img/') and path.endswith('.tex'):
                platform, name = 'pc', path.removeprefix('PC/pack/models/gta3.img/')
            elif path.startswith('Android/SAMP/bastion/tex/') and path.endswith('.btx'):
                platform, name = 'android', path.removeprefix('Android/SAMP/bastion/tex/')
            else:
                continue
            bucket = hashlib.sha256(name.split('/')[0].encode()).digest()[0] % 64
            groups[platform, bucket].append((name, path))
        manifest = ['bastion-textures-v1 ' + revision]
        for (platform, bucket), members in sorted(groups.items()):
            target = directory / f'auto-{platform}-{bucket:02}.zip'
            with ZipFile(target, 'w') as bundle:
                for name, path in sorted(members):
                    info = ZipInfo(name)
                    info.compress_type = ZIP_DEFLATED
                    with archive.open(path) as src, bundle.open(info, 'w') as dst:
                        shutil.copyfileobj(src, dst, 1024 * 1024)
            with target.open('rb') as stream:
                digest = hashlib.file_digest(stream, 'sha256').hexdigest()
            manifest.append(f'{platform} {target.name} {digest} {target.stat().st_size}')
    if {p for p, _ in groups} != {'pc', 'android'}:
        raise ValueError('Missing platform')
    (directory/'current.txt').write_text('\n'.join(manifest)+'\n', encoding='ascii')


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('source', type=Path)
    parser.add_argument('directory', type=Path)
    parser.add_argument('revision')
    build(**vars(parser.parse_args()))

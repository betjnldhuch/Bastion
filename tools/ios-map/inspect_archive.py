"""Count map-related entries without extracting the mobile installation or logging names."""
import argparse
from collections import Counter
import json
from pathlib import Path, PurePosixPath
import struct
from zipfile import ZipFile

EXTENSIONS = {"dff", "col", "ipl", "ide", "img", "dir", "txd"}
MAX_ENTRIES = 262144
ENTRY = struct.Struct("<IHH24s")


def normalized(name):
    return PurePosixPath(name.replace("\\", "/").lower())


def inspect(archive, *, read_extensions=(), visit=None):
    loose, packed = Counter(), Counter()
    containers = Counter()
    with ZipFile(archive) as package:
        members = {normalized(x.filename): x for x in package.infolist() if not x.is_dir()}
        for name, info in members.items():
            ext = name.suffix[1:]
            if ext in EXTENSIONS:
                loose[ext] += 1
            if ext in read_extensions and 0 < info.file_size <= 64 * 1024 * 1024:
                visit(ext, package.read(info))
            if ext != "img":
                continue
            with package.open(info) as stream:
                header = stream.read(8)
                if len(header) == 8 and header[:4] == b"VER2":
                    count = struct.unpack_from("<I", header, 4)[0]
                    if not 0 < count <= MAX_ENTRIES or 8 + count * ENTRY.size > info.file_size:
                        containers["invalid"] += 1
                        continue
                    table = stream.read(ENTRY.size * count)
                    minimum_offset = 8 + len(table)
                    version = "ver2"
                else:
                    sidecar = members.get(name.with_suffix(".dir"))
                    if sidecar is None:
                        containers["unrecognized"] += 1
                        continue
                    if not 0 < sidecar.file_size <= MAX_ENTRIES * ENTRY.size or sidecar.file_size % ENTRY.size:
                        containers["invalid"] += 1
                        continue
                    table = package.read(sidecar)
                    minimum_offset = 0
                    version = "ver1"
            entries = Counter()
            wanted = []
            for offset, streaming, archive_size, raw in ENTRY.iter_unpack(table):
                sectors = (archive_size or streaming) if version == "ver2" else (streaming + (archive_size << 16))
                if not sectors or offset * 2048 < minimum_offset or (offset + sectors) * 2048 > info.file_size:
                    containers["invalid_entries"] += 1
                    continue
                ext = normalized(raw.split(b"\0", 1)[0].decode("ascii", "replace")).suffix[1:]
                if ext in EXTENSIONS:
                    entries[ext] += 1
                if ext in read_extensions and sectors <= 32768:
                    wanted.append((offset * 2048, sectors * 2048, ext))
            if wanted:
                with package.open(info) as content:
                    for start, length, kind in sorted(wanted):
                        content.seek(start)
                        visit(kind, content.read(length))
            containers[version] += 1
            packed.update(entries)
    return {"zip": dict(sorted(loose.items())), "inside_img": dict(sorted(packed.items())),
            "img_directories": dict(sorted(containers.items()))}


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("archive", type=Path)
    args = parser.parse_args()
    print(json.dumps(inspect(args.archive), sort_keys=True))

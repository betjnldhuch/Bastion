"""Prepare individually extractable release ZIPs while preserving installer paths."""
import argparse
from collections import defaultdict
from pathlib import Path
import shutil
from zipfile import ZIP_DEFLATED, ZipFile

# Leave space below the host asset limit for all file headers and metadata.
DEFAULT_LIMIT = 1_950_000_000

def prepare(archive, destination, limit=DEFAULT_LIMIT):
    if destination.exists() and any(destination.iterdir()):
        raise ValueError("Release output directory must be empty")
    destination.mkdir(parents=True, exist_ok=True)
    if archive.stat().st_size <= limit:
        shutil.copyfile(archive, destination / archive.name)
        return

    with ZipFile(archive) as source:
        groups = defaultdict(list)
        for member in source.infolist():
            platform = member.filename.split("/", 1)[0]
            if platform not in {"PC", "Android", "source"}:
                raise ValueError(f"Unexpected release member: {member.filename}")
            groups[platform].append(member)
        for platform, members in sorted(groups.items()):
            part = 0
            output = None
            try:
                for member in members:
                    # Use the uncompressed size as a conservative upper bound for the
                    # next write, including deflate expansion and both ZIP headers.
                    size = member.file_size
                    reserve = size + size // 1000 + 256 + 2 * len(member.filename.encode())
                    if reserve + 22 > limit:
                        raise ValueError(f"Member exceeds release size limit: {member.filename}")
                    if output is None or output.fp.tell() + directory_bytes + reserve + 22 > limit:
                        if output is not None:
                            output.close()
                        part += 1
                        path = destination / f"Bastion-{platform}-{part:03d}.zip"
                        output = ZipFile(path, "x", ZIP_DEFLATED, compresslevel=3)
                        directory_bytes = 0
                    with source.open(member) as reader, output.open(member.filename, "w") as writer:
                        shutil.copyfileobj(reader, writer, 1024 * 1024)
                    directory_bytes += 64 + len(member.filename.encode())
            finally:
                if output is not None:
                    output.close()
        expected = {entry.filename: (entry.CRC, entry.file_size) for entry in source.infolist()}
        seen = {}
        for path in destination.glob("*.zip"):
            if path.stat().st_size > limit:
                raise ValueError(f"Part exceeds size limit: {path.name}")
            with ZipFile(path) as package:
                for entry in package.infolist():
                    if entry.filename in seen:
                        raise ValueError(f"Duplicate member: {entry.filename}")
                    seen[entry.filename] = (entry.CRC, entry.file_size)
        if seen != expected:
            raise ValueError("Release parts do not contain the complete original archive")

if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", type=Path)
    parser.add_argument("destination", type=Path)
    args = parser.parse_args()
    prepare(args.archive, args.destination)

"""Import a directory of original opaque map PNGs for the next launcher build."""
import argparse
import json
import re
from pathlib import Path
from shutil import copyfileobj

from PIL import Image


def import_batch(root, name, directory):
    if not re.fullmatch(r"[a-z0-9]+(?:-[a-z0-9]+)*", name):
        raise ValueError("Use a lowercase batch name, for example western-houses.")
    manifest = root / "batches" / (name + ".json")
    inventory = json.loads((root / "inventory.json").read_bytes())
    sources = sorted(directory.glob("*.png"))
    if not sources:
        raise ValueError(f"No PNGs in {directory}")
    keys = [source.stem for source in sources]
    if manifest.exists():
        existing = json.loads(manifest.read_bytes())
        if sorted(existing) == keys and all(
            (root / "png" / p.name).read_bytes() == p.read_bytes() for p in sources
        ):
            return len(keys)
        raise ValueError(f"Batch already exists: {name}")
    for source in sources:
        slots = inventory.get(source.stem)
        if not slots or (root / "png" / source.name).exists():
            raise ValueError(f"Unknown or previously registered material: {source.name}")
        with Image.open(source) as image:
            image.load()
            if image.format != "PNG" or image.mode != "RGB" or "transparency" in image.info or any(
                alpha or image.width * h != image.height * w for _, _, w, h, alpha in slots
            ):
                raise ValueError(f"Incompatible opaque map texture: {source.name}")
    manifest.parent.mkdir(exist_ok=True)
    created = []
    try:
        for source in sources:
            destination = root / "png" / source.name
            with source.open("rb") as src, destination.open("xb") as dst:
                created.append(destination)
                copyfileobj(src, dst)
        with manifest.open("x", encoding="utf-8", newline="\n") as stream:
            created.append(manifest)
            stream.write(json.dumps(keys, indent=2) + "\n")
    except BaseException:
        for path in reversed(created):
            path.unlink(missing_ok=True)
        raise
    return len(keys)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("name")
    parser.add_argument("directory", type=Path)
    args = parser.parse_args()
    count = import_batch(Path(__file__).resolve().parent, args.name, args.directory)
    print(f"{args.name}: {count} PNGs ready")

"""Audit a built PC/Android release against the full map material inventory."""
import argparse
import json
from pathlib import Path
from zipfile import ZipFile


def main():
    root = Path(__file__).resolve().parent
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--archive", type=Path, default=root / "Bastion-original-materials.zip")
    parser.add_argument("--remaining", type=Path, help="Write missing materials and their dictionaries as JSON.")
    args = parser.parse_args()
    inventory = json.loads((root / "inventory.json").read_bytes())
    with ZipFile(args.archive) as archive:
        files = set(archive.namelist())
    missing = {}
    partial = 0
    for key, slots in inventory.items():
        pc = {f"PC/pack/models/gta3.img/{dictionary}.txd/{name}.tex" for name,dictionary,*_ in slots}
        mobile = f"Android/SAMP/bastion/tex/{key}.btx"
        if mobile in files and pc <= files:
            continue
        missing[key] = {"android_missing": mobile not in files, "pc_missing": sorted(pc-files),
                        "uses_alpha": any(slot[4] for slot in slots)}
        partial += int(mobile in files or bool(pc & files))
    print(f"Map materials on both platforms: {len(inventory)-len(missing)} / {len(inventory)}")
    print(f"Remaining: {len(missing)} (partial: {partial})")
    if args.remaining:
        args.remaining.write_text(json.dumps(missing, ensure_ascii=False, indent=2)+"\n", encoding="utf-8")


if __name__ == "__main__":
    main()

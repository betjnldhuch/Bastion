"""Audit a built PC/Android release against the full map material inventory."""
import argparse
import csv
import json
from math import gcd
from pathlib import Path
from zipfile import ZipFile


def main():
    root = Path(__file__).resolve().parent
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--archive", type=Path, default=root / "Bastion-original-materials.zip")
    parser.add_argument("--remaining", type=Path, help="Write missing materials and their dictionaries as JSON.")
    parser.add_argument("--queue", type=Path, help="Group outstanding work by texture dictionary in a TSV file.")
    args = parser.parse_args()
    inventory = json.loads((root / "inventory.json").read_bytes())
    variants = json.loads((root / "variants.json").read_bytes())["slots"]
    extra = json.loads((root / "mobile-variants.json").read_bytes())["slots"]
    opacity = json.loads((root / "opacity-ranges.json").read_bytes())
    with ZipFile(args.archive) as archive:
        files = set(archive.namelist())
    missing = {}
    partial = 0
    for key, slots in inventory.items():
        pc = {f"PC/pack/models/gta3.img/{dictionary}.txd/{name}.tex" for name,dictionary,*_ in slots}
        ids = {variants[key][d]["id"] for _, d, *_ in slots} if key in variants else {key}
        ids.update(extra.get(key, {}).values())
        if key in opacity:
            ids.update(opacity[key]["overrides"].values())
        mobile = {f"Android/SAMP/bastion/tex/{token}.btx" for token in ids}
        if mobile <= files and pc <= files:
            continue
        missing[key] = {"android_missing": not mobile <= files, "pc_missing": sorted(pc-files),
                        "uses_alpha": any(slot[4] for slot in slots)}
        partial += int(bool(mobile & files) or bool(pc & files))
    print(f"Map materials on both platforms: {len(inventory)-len(missing)} / {len(inventory)}")
    print(f"Remaining: {len(missing)} (partial: {partial})")
    if args.remaining:
        args.remaining.write_text(json.dumps(missing, ensure_ascii=False, indent=2)+"\n", encoding="utf-8")
    if args.queue:
        rows = []
        for key in missing:
            slots = inventory[key]
            dictionaries = sorted({slot[1] for slot in slots})
            masks = {bool(slot[4]) for slot in slots}
            ratios = {(w // gcd(w, h), h // gcd(w, h)) for _, _, w, h, _ in slots}
            if len(masks) > 1:
                group = "mixed-alpha"
            elif len(ratios) > 1:
                group = "mixed-aspect"
            else:
                group = "cutout" if True in masks else "opaque"
            rows.append((dictionaries[0], key, group, ",".join(dictionaries),
                         ",".join(f"{w}:{h}" for w, h in sorted(ratios)), len(slots)))
        with args.queue.open("w", encoding="utf-8", newline="") as stream:
            writer = csv.writer(stream, delimiter="\t")
            writer.writerow(("first_dictionary", "material", "group", "all_dictionaries", "aspect_ratios", "slots"))
            writer.writerows(sorted(rows))


if __name__ == "__main__":
    main()

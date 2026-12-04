"""List outdoor object origins near the RP spawn for visual scene import."""
import argparse
import json
import math
from pathlib import Path

from inspect_archive import inspect
from spawn_surface import placements, sections, spawn_point


def station_objects(archive, spawn, radius):
    if not math.isfinite(radius) or radius <= 0:
        raise ValueError("radius must be finite and positive")
    definitions = {}
    instances = []

    def collect(kind, data):
        if kind == "ide":
            for section, row in sections(data):
                if section in ("objs", "tobj", "anim") and len(row) >= 3 and row[0].isdigit():
                    definitions[int(row[0])] = (row[1], row[2])
        else:
            for model, position, rotation in placements(data):
                if math.dist(position, spawn) <= radius and 0.99 < math.hypot(*rotation) < 1.01:
                    instances.append((model, position, rotation))

    inspect(archive, read_extensions={"ide", "ipl"}, visit=collect)
    dictionaries = dict(definitions.values())
    objects = []
    for model, position, rotation in instances:
        if isinstance(model, int):
            name, dictionary = definitions.get(model, (None, None))
        else:
            name, dictionary = model, dictionaries.get(model)
        objects.append({"model": name, "ipl_model": model, "texture_dictionary": dictionary,
                        "position": position, "ipl_quaternion": rotation})
    return {"spawn": spawn, "radius": radius, "objects": objects}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", type=Path)
    parser.add_argument("pawn_config", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--radius", type=float, default=150)
    args = parser.parse_args()
    scene = station_objects(args.archive, spawn_point(args.pawn_config.read_bytes()), args.radius)
    args.output.write_text(json.dumps(scene, indent=2, allow_nan=False) + "\n", encoding="utf-8")

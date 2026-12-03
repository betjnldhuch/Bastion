"""Probe triangle surfaces below the default outdoor spawn without exporting map assets."""
import argparse
from collections import defaultdict
import json
import math
from pathlib import Path
import re
import struct

from inspect_archive import inspect

INSTANCE = struct.Struct("<7f3i")
FACE = struct.Struct("<3H2B")
VERTEX = struct.Struct("<3h")


def spawn_point(config):
    definitions = dict(re.findall(rb"(?m)^\s*#define\s+SPAWN_([XYZ])\s+(-?[\d.]+)\b", config))
    return tuple(float(definitions[axis]) for axis in (b"X", b"Y", b"Z"))


def sections(data):
    section = ""
    for line in data.rstrip(b"\0").decode("latin1").splitlines():
        line = line.partition("#")[0].partition(";")[0].strip().lower()
        if not line:
            continue
        if "," not in line:
            section = "" if line == "end" else line
        else:
            yield section, [s.strip() for s in line.split(",")]


def placements(data):
    if data.startswith(b"bnry"):
        if len(data) < 32:
            return
        count, start = struct.unpack_from("<I20xI", data, 4)
        if start < 32 or count > (len(data) - start) // INSTANCE.size:
            return
        for pos, py, pz, qx, qy, qz, qw, model, interior, _ in INSTANCE.iter_unpack(data[start:start+count*INSTANCE.size]):
            if interior & 255 == 0:
                yield model, (pos, py, pz), (qx, qy, qz, qw)
    else:
        for section, row in sections(data):
            if section != "inst" or len(row) != 11:
                continue
            try:
                if int(row[2]) & 255 == 0:
                    yield row[1], tuple(map(float, row[3:6])), tuple(map(float, row[6:10]))
            except ValueError:
                continue


def world_vertex(point, origin, rotation):
    x, y, z = point
    a, b, c, w = rotation  # IPL stores the conjugate of the local-to-world rotation.
    tx, ty, tz = 2*(b*z-c*y), 2*(c*x-a*z), 2*(a*y-b*x)
    return (origin[0]+x-w*tx+b*tz-c*ty, origin[1]+y-w*ty+c*tx-a*tz,
            origin[2]+z-w*tz+a*ty-b*tx)


def floor_z(a, b, c, x, y):
    ux, uy, uz = (b[i]-a[i] for i in range(3))
    vx, vy, vz = (c[i]-a[i] for i in range(3))
    det = ux*vy-uy*vx
    if det < 1e-8 or math.hypot(uy*vz-uz*vy, uz*vx-ux*vz) > det:  # upward, at most 45 degrees
        return None
    dx, dy = x-a[0], y-a[1]
    u, v = (dx*vy-dy*vx)/det, (ux*dy-uy*dx)/det
    if u < -1e-7 or v < -1e-7 or u+v > 1+1e-7:
        return None
    return a[2]+u*uz+v*vz


def col_models(data):
    pos = 0
    while pos + 32 <= len(data):
        version, size, name = struct.unpack_from("<4sI22s", data, pos)
        if version not in (b"COLL", b"COL2", b"COL3", b"COL4") or size < 24 or pos+8+size > len(data):
            return
        end = pos+8+size
        if version != b"COLL" and end-pos >= 108:
            yield name.split(b"\0", 1)[0].decode("ascii", "replace").lower(), memoryview(data)[pos:end]
        pos = end


def triangles(model):
    count, = struct.unpack_from("<H", model, 76)
    verts, faces = (4+n for n in struct.unpack_from("<2I", model, 96))
    if not count or not 108 <= verts < faces or faces+count*FACE.size > len(model):
        return
    for i, j, k, _, _ in FACE.iter_unpack(model[faces:faces+count*FACE.size]):
        if verts+(max(i,j,k)+1)*VERTEX.size <= faces:
            yield tuple(tuple(n/128 for n in VERTEX.unpack_from(model, verts+v*VERTEX.size)) for v in (i,k,j))


def visit_nearby(archive, spawn, reach, visit):
    names, items = {}, []
    def read_placement(ext, data):
        if ext == "ipl":
            items.extend(placements(data))
        else:
            for section, row in sections(data):
                if section in ("objs", "tobj", "anim") and len(row) >= 2 and row[0].isdigit():
                    names[int(row[0])] = row[1]
    inspect(archive, read_extensions={"ide", "ipl"}, visit=read_placement)
    instances = defaultdict(list)
    for model, origin, rot in items:
        name = names.get(model) if isinstance(model, int) else model
        norm = math.hypot(*rot)
        if name and 0.99 < norm < 1.01 and all(map(math.isfinite, origin)):
            instances[name].append((origin, tuple(v/norm for v in rot)))
    x, y, z = spawn
    def read_collision(_, data):
        for name, model in col_models(data):
            center = struct.unpack_from("<3f", model, 56)
            radius, = struct.unpack_from("<f", model, 68)
            for origin, rotation in instances.get(name, ()):
                cx, cy, _ = world_vertex(center, origin, rotation)
                if math.hypot(cx-x, cy-y) <= radius+reach:
                    visit(model, origin, rotation)
    inspect(archive, read_extensions={"col"}, visit=read_collision)


def probe(archive, spawn):
    x, y, z = spawn
    probes = [(x,y),(x+1,y),(x-1,y),(x,y+1),(x,y-1)]
    heights = [None] * len(probes)
    def visit(model, origin, rotation):
        for tri in triangles(model):
            a, b, c = (world_vertex(v, origin, rotation) for v in tri)
            for n, (px, py) in enumerate(probes):
                h = floor_z(a,b,c,px,py)
                if h is not None and z-3 <= h <= z+0.02 and (heights[n] is None or h > heights[n]):
                    heights[n] = h
    visit_nearby(archive, spawn, 1, visit)
    return {"spawn": spawn, "surface_z_center_east_west_north_south": [round(v, 3) if v is not None else None for v in heights],
            "supported_samples": sum(v is not None for v in heights), "sample_count": len(probes)}


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("archive", type=Path)
    parser.add_argument("pawn_config", type=Path)
    args = parser.parse_args()
    print("SPAWN_SURFACE", json.dumps(probe(args.archive, spawn_point(args.pawn_config.read_bytes()))))

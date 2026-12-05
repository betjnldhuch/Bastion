"""Generate a small, server-only sampling grid around the configured outdoor spawn."""
import argparse
import itertools
import json
import math
from pathlib import Path
import struct
from spawn_surface import floor_z, spawn_point, triangles, visit_nearby, world_vertex

STEP = 0.25
SIDE = 128


def clip(poly, axis, bound, sign):
    result = []
    if not poly:
        return result
    prev = poly[-1]
    for cur in poly:
        before = sign * (prev[axis] - bound)
        after = sign * (cur[axis] - bound)
        if (before < 0) != (after < 0):
            t = before / (before - after)
            result.append(tuple(a + (b-a)*t for a, b in zip(prev, cur)))
        if after >= 0:
            result.append(cur)
        prev = cur
    return result


def make_sector(archive, spawn, side=SIDE):
    if not 2 <= side <= 256:
        raise ValueError("Walk sector must have 2 to 256 cells per side")
    sx, sy, sz = spawn
    x0, y0 = sx - side*STEP/2, sy - side*STEP/2
    pieces = [[] for _ in range(side*side)]
    def cell_range(lo, hi, base):
        return range(max(0, math.floor((lo-base)/STEP)-1), min(side, math.floor((hi-base)/STEP)+1))
    def add(tri):
        if not all(math.isfinite(v) for point in tri for v in point):
            return
        xs, ys, zs = zip(*tri)
        if max(zs) < sz-3 or min(zs) > sz+2:
            return
        for j in cell_range(min(ys), max(ys), y0):
            y = y0 + j*STEP
            row = clip(clip(tri, 1, y, 1), 1, y+STEP, -1)
            for i in cell_range(min(xs), max(xs), x0):
                x = x0+i*STEP
                poly = clip(clip(row, 0, x, 1), 0, x+STEP, -1)
                if poly:
                    pieces[j*side+i].append((tri, min(v[2] for v in poly), max(v[2] for v in poly)))
    def visit(model, origin, rotation):
        for tri in triangles(model):
            add(tuple(world_vertex(v, origin, rotation) for v in tri))
        # Boxes and spheres are conservative blockers, never synthetic floors.
        for count_at, offset_at, stride, sphere in [(72,84,20,True),(74,88,28,False)]:
            count, = struct.unpack_from("<H", model, count_at)
            offset = 4+struct.unpack_from("<I", model, offset_at)[0]
            if count and (offset < 108 or offset+stride*count > len(model)):
                raise ValueError("Invalid COL primitive table")
            for n in range(count):
                pos = offset+n*stride
                if sphere:
                    x,y,z,r = struct.unpack_from("<4f",model,pos)
                    cx,cy,cz = world_vertex((x,y,z), origin, rotation)
                    lo,hi = (cx-r,cy-r,cz-r),(cx+r,cy+r,cz+r)
                else:
                    bounds = struct.unpack_from("<6f",model,pos)
                    corners = [world_vertex(v,origin,rotation) for v in itertools.product(*zip(bounds[:3],bounds[3:]))]
                    lo,hi = tuple(map(min,zip(*corners))),tuple(map(max,zip(*corners)))
                for j in cell_range(lo[1],hi[1],y0):
                    for i in cell_range(lo[0],hi[0],x0):
                        pieces[j*side+i].append((None,lo[2],hi[2]))
    visit_nearby(archive,spawn,math.sqrt(2)*side*STEP/2,visit)
    cells, obstacles = [], []
    for index, parts in enumerate(pieces):
        x, y = x0+(index%side)*STEP, y0+(index//side)*STEP
        samples = []
        for dx,dy in [(0,0),(1,0),(0,1),(1,1),(.5,.5)]:
            heights = [h for tri,_,_ in parts if tri for h in [floor_z(*tri,x+STEP*dx,y+STEP*dy)] if h is not None and sz-3 <= h <= sz+.02]
            if heights:
                samples.append(max(heights))
        supported = len(samples)==5 and max(samples)-min(samples) <= .25
        if supported:
            low_ground, high_ground = min(samples), max(samples)
            for tri, low, high in parts:
                if high <= low_ground+.12 or low >= high_ground+1.85:
                    continue
                if tri:
                    center_x, center_y = (sum(v[k] for v in tri)/3 for k in (0,1))
                    if floor_z(*tri, center_x, center_y) is not None and high <= high_ground+.12:
                        continue
                # Unlike a missing floor, an intersecting COL primitive or face
                # is positive evidence of an obstruction in the standing volume.
                obstacles.append(index)
                supported = False
                break
        cells.append([round(h,4) for h in samples[:4]] if supported else None)
    return dict(version=1,x=x0,y=y0,side=side,step=STEP,world=0,interior=0,cells=cells,obstacles=obstacles)


if __name__ == "__main__":
    parser=argparse.ArgumentParser()
    parser.add_argument("archive", type=Path)
    parser.add_argument("config", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--width", type=int, choices=(32, 64), default=32, help="sector width in metres")
    args=parser.parse_args()
    grid=make_sector(args.archive,spawn_point(args.config.read_bytes()), int(args.width / STEP))
    args.output.write_text(json.dumps(grid, allow_nan=False),encoding="utf-8")
    print("Station walk sector:", sum(c is not None for c in grid["cells"]), "supported cells of",len(grid["cells"]))

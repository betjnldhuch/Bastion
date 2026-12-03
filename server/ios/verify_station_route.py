"""Plan integration-test inputs on a local collision grid and classify blocked edges."""
from collections import deque
from math import floor, hypot

STRIDE = .375
DIRECTIONS = ((1,0),(0,1),(-1,0),(0,-1))


def station_route(grid, sx, sy, sz):
    side, step = grid["side"], grid["step"]
    obstacles = set(grid["obstacles"])
    def coords(node):
        return sx+node[0]*STRIDE, sy+node[1]*STRIDE
    def in_grid(a, b):
        return (a-grid["x"])/step, (b-grid["y"])/step
    def elevation(node):
        if node == (0,0):
            return sz-1
        fx, fy = in_grid(*coords(node))
        i,j = floor(fx), floor(fy)
        a,b,c,d = grid["cells"][j*side+i]
        u,v = fx-i,fy-j
        return (1-v)*((1-u)*a+u*b)+v*((1-u)*c+u*d)
    def edge_reason(src,dst,h):
        ax,ay = coords(src)
        bx,by = coords(dst)
        left,bottom = in_grid(min(ax,bx)-.28,min(ay,by)-.28)
        right,top = in_grid(max(ax,bx)+.28,max(ay,by)+.28)
        if min(left,bottom)<0 or max(right,top)>=side:
            return "boundary"
        cells = [j*side+i for j in range(floor(bottom),floor(top)+1) for i in range(floor(left),floor(right)+1)]
        if any(c in obstacles for c in cells):
            return "obstacle"
        for c in cells:
            heights = grid["cells"][c]
            if not heights or max(abs(z-h) for z in heights)>.32:
                return "unsupported"
        return "clear"
    origin=(0,0)
    previous={origin:None}
    queue=deque([origin])
    obstructions=[]
    edges=[]
    while queue:
        node=queue.popleft()
        h=elevation(node)
        for dx,dy in DIRECTIONS:
            nxt=(node[0]+dx,node[1]+dy)
            if nxt in previous:
                continue
            reason=edge_reason(node,nxt,h)
            if reason=="clear":
                previous[nxt]=node
                queue.append(nxt)
            elif reason=="obstacle":
                obstructions.append((node,nxt))
            elif reason=="boundary":
                edges.append((node,nxt))
    def path(node):
        nodes=[]
        while node is not None:
            nodes.append(node)
            node=previous[node]
        return nodes[::-1]
    if not obstructions:
        raise AssertionError("No accessible obstruction backed by a COL face or primitive")
    # Prefer a route at least four metres from spawn and with a change in elevation.
    def score(edge):
        distance=hypot(*edge[0])*STRIDE
        return (distance>=4, abs(elevation(edge[0])-elevation(origin)), -abs(distance-6))
    wall, blocked=max(obstructions,key=score)
    route=path(wall)
    if max(hypot(*node)*STRIDE for node in route)<4:
        far=min((n for n in previous if hypot(*n)*STRIDE>=4),key=lambda n:hypot(*n))
        outward=path(far)
        route=outward+outward[-2::-1]+route[1:]
    return route, blocked, len(previous), bool(edges)

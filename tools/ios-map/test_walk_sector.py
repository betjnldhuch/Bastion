import struct
import unittest
from unittest.mock import patch
from walk_sector import make_sector, SIDE, STEP


def geometry():
    verts = [(-3,-3,0),(3,-3,0),(3,3,0),(-3,3,0),
             (-2,.6,0),(2,.6,0),(-2,.6,2),(2,.6,2)]
    faces = [(0,2,1),(0,3,2),(4,5,6),(5,7,6)]
    start = 120
    face_start = start+len(verts)*6
    model = bytearray(face_start+8*len(faces))
    struct.pack_into("<H", model, 76, len(faces))
    struct.pack_into("<II",model,96,start-4,face_start-4)
    for i,vertex in enumerate(verts):
        struct.pack_into("<3h", model, start+i*6, *(round(v*128) for v in vertex))
    for i,face in enumerate(faces):
        struct.pack_into("<3H2B", model, face_start+i*8, *face,0,0)
    return model


class WalkSectorTests(unittest.TestCase):
    def test_wall_crossing_is_blocked_without_hiding_clear_floor(self):
        def visit(archive,spawn,reach,callback):
            callback(geometry(),(100,200,5),(0,0,0,1))
        with patch("walk_sector.visit_nearby", visit):
            sector=make_sector(None,(100,200,6))
        i = SIDE//2
        self.assertEqual(sector["cells"][i*SIDE+i], [5]*4)
        self.assertIsNone(sector["cells"][(i+int(.6/STEP))*SIDE+i])
        self.assertEqual(sector["cells"][(i+6)*SIDE+i],[5]*4)

    def test_no_ground_blocks_every_cell(self):
        with patch("walk_sector.visit_nearby"):
            self.assertTrue(all(c is None for c in make_sector(None,(0,0,1))["cells"]))

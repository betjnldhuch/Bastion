from io import BytesIO
import math
import struct
import unittest
from zipfile import ZipFile

from inspect_archive import ENTRY
from spawn_surface import floor_z, probe, spawn_point, world_vertex


class SpawnSurfaceTests(unittest.TestCase):
    def test_reads_pawn_and_rejects_vertical_or_downward_faces(self):
        self.assertEqual(spawn_point(b"#define SPAWN_X 4.0\n#define SPAWN_Y -2.0\n#define SPAWN_Z 10.1"), (4, -2, 10.1))
        self.assertIsNone(floor_z((0,0,0), (0,1,0), (1,0,0), 0.1, 0.1))
        self.assertIsNone(floor_z((0,0,0), (1,0,0), (1,0,2), 0.1, 0))
        self.assertAlmostEqual(floor_z((0,0,0), (4,0,1), (0,4,0), 1, 1), 0.25)

    def test_ipl_rotation(self):
        point = world_vertex((1,0,0), (10,10,10), (0,0,math.sqrt(0.5), math.sqrt(0.5)))
        self.assertAlmostEqual(point[0], 10)
        self.assertAlmostEqual(point[1], 9)

    def test_real_layout_binary_placement_and_packed_collision(self):
        model = bytearray(120+18+8)
        struct.pack_into("<4sI22s", model, 0, b"COL3", len(model)-8, b"test_platform")
        struct.pack_into("<4f", model, 56, 0,0,0,8)
        struct.pack_into("<H", model, 76, 1)
        struct.pack_into("<II", model, 96, 116,134)
        struct.pack_into("<9h", model, 120, -512,-512,0, 0,512,0, 512,-512,0)
        struct.pack_into("<3H2B", model, 138, 0,1,2,0,0)
        instance = struct.pack("<7f3i", 30,40,5, 0,0,0,1, 215,0,-1)
        header = struct.pack("<4s7I", b"bnry", 1,0,0,0,0,0,32)
        row = ENTRY.pack(1,1,0,b"test.col")
        img = (b"VER2"+struct.pack("<I",1)+row).ljust(2048,b"\0")+model.ljust(2048,b"\0")
        with BytesIO() as data:
            with ZipFile(data, "w") as archive:
                archive.writestr("a.img", img)
                archive.writestr("placements.ipl",header+instance)
                archive.writestr("test.ide","objs\n215,test_platform,tex,100,0\nend")
            result = probe(data,(30,40,6))
            self.assertEqual(result["surface_z_center_east_west_north_south"], [5.0]*5)
            self.assertEqual(probe(data,(60,40,6))["supported_samples"],0)

from io import BytesIO
import struct
import unittest
from zipfile import ZipFile

from inspect_archive import ENTRY, inspect


class ArchiveInventoryTests(unittest.TestCase):
    def test_loose_and_packed_resources(self):
        blob = BytesIO()
        with ZipFile(blob, "w") as archive:
            row = ENTRY.pack(1, 1, 0, b"pier.dff")
            archive.writestr("Models/Port.IMG", (b"VER2" + struct.pack("<I", 1) + row).ljust(4096, b"\0"))
            archive.writestr("Models/Old.img", bytes(2048))
            archive.writestr("Models/Old.DIR", ENTRY.pack(0, 1, 0, b"pier.col"))
            archive.writestr("Data/Port.IPL", "inst\nend")
            archive.writestr("Data/Port.IDE", "objs\nend")
            archive.writestr("Unknown.img", b"OTHER")
            archive.writestr("Broken.img", b"VER2" + bytes.fromhex("ffffffff"))
        report = inspect(blob)
        self.assertEqual(report["inside_img"], {"col": 1, "dff": 1})
        self.assertEqual(report["zip"], {"dir": 1, "ide": 1, "img": 4, "ipl": 1})
        self.assertEqual(report["img_directories"], {"ver1": 1, "ver2": 1, "invalid": 1, "unrecognized": 1})

    def test_out_of_bounds_entry(self):
        blob = BytesIO()
        with ZipFile(blob, "w") as archive:
            row = ENTRY.pack(20, 1, 0, b"pier.col")
            archive.writestr("Port.img", (b"VER2" + struct.pack("<I", 1) + row).ljust(4096, b"\0"))
        self.assertEqual(inspect(blob)["inside_img"], {})
        self.assertEqual(inspect(blob)["img_directories"]["invalid_entries"], 1)

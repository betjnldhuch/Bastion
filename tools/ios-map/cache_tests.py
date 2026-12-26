"""Synthetic cache fixtures. No game data or network access required."""
import io
from pathlib import Path
import struct
import subprocess
import sys
import tempfile
import unittest
import zipfile


PROBE = Path(sys.argv.pop(1)).resolve()


class Streaming(io.BytesIO):
    def seekable(self):
        return False

    def seek(self, *args):
        raise io.UnsupportedOperation


def fixture(name="data/test.ipl", contents=b"sample", stream=False, link=False):
    dest = Streaming() if stream else io.BytesIO()
    with zipfile.ZipFile(dest, "w") as archive:
        archive.comment = b"cache"
        item = zipfile.ZipInfo(name)
        # Preserve backslashes in this negative fixture even on Windows.
        item.filename = name
        if link:
            item.create_system = 3
            item.external_attr = 0o120777 << 16
        archive.writestr(item, contents)
    return bytearray(dest.getvalue())


class CacheTests(unittest.TestCase):
    def setUp(self):
        root = tempfile.TemporaryDirectory()
        self.addCleanup(root.cleanup)
        self.archive = Path(root.name) / "cache.zip"
        self.dest = self.archive.parent / "new"

    def run_probe(self, data, *args, valid=False):
        self.archive.write_bytes(data)
        result = subprocess.run([PROBE, self.archive, self.dest, *args], capture_output=True)
        self.assertEqual(result.returncode, 0 if valid else 1, result)
        return result

    def test_mobile_layout_and_methods(self):
        dest = io.BytesIO()
        payload = bytes(range(256)) * 2048
        with zipfile.ZipFile(dest, "w", zipfile.ZIP_DEFLATED) as archive:
            archive.writestr("game/", b"")
            archive.writestr("game/data/manual.ipl", b"sample", zipfile.ZIP_STORED)
            archive.writestr("game/texdb/gta3/gta3.dxt.dat", payload)
            archive.writestr("game/TEXDB/GTA3/GTA3.TXT", b"")
            archive.writestr("__MACOSX/._debug.dff", b"junk")
            archive.writestr("config.ini", b"ignored")
        result = self.run_probe(dest.getvalue(), valid=True)
        self.assertEqual(int(result.stdout), len(payload) + 6)
        self.assertEqual((self.dest / "game/data/manual.ipl").read_bytes(), b"sample")
        self.assertEqual((self.dest / "game/texdb/gta3/gta3.dxt.dat").read_bytes(), payload)
        self.assertTrue((self.dest / "game/texdb/gta3/gta3.txt").exists())
        self.assertFalse((self.dest / "config.ini").exists())
        self.assertFalse((self.dest / "__MACOSX").exists())

    def test_data_descriptor(self):
        self.run_probe(fixture(stream=True), valid=True)
        self.assertEqual((self.dest / "data/test.ipl").read_bytes(), b"sample")

    def test_crc_and_truncation(self):
        data = fixture()
        self.run_probe(data[:-1])
        self.assertFalse(self.dest.exists())
        data[data.index(b"sample")] ^= 1
        self.run_probe(data)

    def test_local_header_mismatch(self):
        data = fixture()
        data[30] ^= 1
        self.run_probe(data)
        self.assertFalse(self.dest.exists())

    def test_path_escape_and_special_files(self):
        for name in ("../escape.ipl", "/escape.ipl", r"data\escape.ipl", "C:/file.ipl",
                     "data/../bad.ipl", "data//bad.ipl", "/etc/config.ini"):
            self.run_probe(fixture(name))
            self.assertFalse(self.dest.exists())
        self.run_probe(fixture(link=True))
        self.assertFalse((self.dest.parent / "escape.ipl").exists())
        self.assertFalse(self.dest.exists())

    def test_encrypted_and_oversize(self):
        for flag, size in [(1, 6), (0, 2**31 + 1)]:
            data = fixture()
            cd = data.index(b"PK\x01\x02")
            struct.pack_into("<H", data, cd + 8, flag)
            struct.pack_into("<II", data, cd + 20, size, size)
            self.run_probe(data)
            self.assertFalse(self.dest.exists())

    def test_cancel_during_file(self):
        result = self.run_probe(fixture(contents=b"a" * 200000), "65536")
        self.assertIn(b"archive error 7", result.stderr)
        self.assertLess((self.dest / "data/test.ipl").stat().st_size, 200000)

    def test_never_overwrite_active_directory(self):
        self.dest.mkdir()
        (self.dest / "old").write_bytes(b"keep")
        self.run_probe(fixture())
        self.assertEqual(list(self.dest.iterdir()), [self.dest / "old"])

    def test_space_reserve(self):
        subprocess.run([PROBE, "--space"], check=True)

    def test_file_cannot_be_a_parent_directory(self):
        data = io.BytesIO()
        with zipfile.ZipFile(data, "w") as archive:
            archive.writestr("data.ipl", b"sample")
            archive.writestr("data.ipl/child.ipl", b"sample")
        self.run_probe(data.getvalue())

    def test_case_aliases_rejected(self):
        data = io.BytesIO()
        with zipfile.ZipFile(data, "w") as archive:
            archive.writestr("data/test.ipl", b"sample")
            archive.writestr("DATA/TEST.IPL", b"duplicate")
        self.run_probe(data.getvalue())
        self.assertFalse(self.dest.exists())


if __name__ == "__main__":
    unittest.main()

"""Generate original triangles in portable and Android packed vertex formats."""
from pathlib import Path
import math
import struct
import subprocess
import sys
import tempfile

VERSION = 0x1803FFFF


def chunk(kind, payload, missing_length=0):
    return struct.pack("<III", kind, len(payload) - missing_length, VERSION) + payload


def sample_model(native=False, missing_length=0, breakable=False):
    points = [(0., 0., 0.), (2., 0., 0.), (0., 1., 0.)]
    uv = [(0., 0.), (1., 0.), (0., 1.)]
    tex = chunk(6, chunk(1, bytes(4)) + chunk(2, b"brick\0") + chunk(2, b"\0"))
    mat = chunk(7, chunk(1, struct.pack("<I4BII3f", 0, 255, 255, 255, 255, 0, 1, 1, 1, 1)) + tex)
    mats = chunk(8, chunk(1, struct.pack("<Ii", 1, -1)) + mat)
    if native:
        st = struct.pack("<4I4f2I", 0x01000000, 1, 3, 1, 0, 0, 0, 3, 0, 0)
        desc = struct.pack("<I", 2) + struct.pack("<6I", 0, 0, 0, 3, 16, 0)
        desc += struct.pack("<6I", 1, 3, 0, 2, 16, 12)
        desc += b"".join(struct.pack("<3f2h", *point, int(u*512), int(v*512)) for point,(u,v) in zip(points, uv))
        indices = struct.pack("<5I3H", 1, 1, 3, 3, 0, 0, 1, 2)
        ext = chunk(0x50e, indices) + chunk(0x510, desc, missing_length)
        if breakable:
            header = struct.pack("<13I", 0, 1, 3, 0, 0, 0, 1, 0, 0, 1, 0, 0, 0)
            payload = header + bytes(4 + 3 * 24 + 8 + 76)
            ext += chunk(0x253f2fd, payload, len(payload) - len(header))
            missing_length += len(payload) - len(header)
    else:
        st = struct.pack("<4I", 0x10006, 1, 3, 1)
        st += b"".join(struct.pack("<2f", *pair) for pair in uv)
        st += struct.pack("<4H4f2I", 1, 0, 0, 2, 0, 0, 0, 3, 1, 0)
        st += b"".join(struct.pack("<3f", *p) for p in points)
        ext = b""
    geo = chunk(15, chunk(1, st) + mats + chunk(3, ext, missing_length), missing_length)
    frm = chunk(14, chunk(1, struct.pack("<I12fiI", 1, 1,0,0, 0,1,0, 0,0,1, 0,0,0, -1,0)))
    geometries = chunk(26, chunk(1, struct.pack("<I", 1)) + geo, missing_length)
    return chunk(16, chunk(1, struct.pack("<3I",1,0,0)) + frm + geometries
                 + chunk(20,chunk(1,struct.pack("<4I",0,0,5,0))), missing_length)


def make_fixture(root):
    root.mkdir(exist_ok=True)
    (root/"objects.ide").write_text("objs\n101, sign, station, 100, 0\n102, step, station, 100, 0\n"
                                   "103, shortsize, station, 100, 0\n104, truncated, station, 100, 0\nend\n")
    (root/"site.ipl").write_text("inst\n101, sign, 0, 4, 5, 6, 0, 0, 0, 1, -1\n"
                                 "101, sign, 0, 900, 5, 6, 0, 0, 0, 1, -1\n"
                                 "101, sign, 1, 4, 5, 6, 0, 0, 0, 1, -1\n"
                                 "101, sign, 269, 4, 7, 6, 0, 0, 0, 1, -1\n"
                                 "103, shortsize, 0, 5, 5, 6, 0, 0, 0, 1, -1\n"
                                 "104, truncated, 0, 6, 5, 6, 0, 0, 0, 1, -1\nend\n")
    (root/"sign.dff").write_bytes(sample_model())
    shortsize = sample_model(True, missing_length=19, breakable=True)
    (root/"truncated.dff").write_bytes(shortsize[:-19])
    (root/"station").mkdir()
    # A two by two RGBA PNG for rendering the fixture in SceneKit as well.
    import zlib
    def png_chunk(tag, body):
        return struct.pack(">I",len(body))+tag+body+struct.pack(">I",zlib.crc32(tag+body))
    pixels = (b"\x00\xff\x20\x20\xff\xff\xff\x20\xff" +
              b"\x00\x20\x20\xff\xff\x20\xff\x20\xff")
    (root/"station"/"brick.png").write_bytes(b"\x89PNG\r\n\x1a\n" +
        png_chunk(b"IHDR",struct.pack(">2I5B",2,2,8,6,0,0,0)) +
        png_chunk(b"IDAT",zlib.compress(pixels))+png_chunk(b"IEND",b""))
    q=math.sqrt(.5)
    ipl=b"bnry" + struct.pack("<I20xI",3,32) + b"".join(
        struct.pack("<7f3i",4,6,6,0,0,q,q,102,area,-1) for area in (0, 13, 258))
    models=[("STEPS.IPL",ipl),("step.dff",sample_model(True)),("shortsize.dff",shortsize)]
    table=b"".join(struct.pack("<IHH24s",i+1,1,1,name.encode()) for i,(name,_) in enumerate(models))
    (root/"visual.img").write_bytes((b"VER2"+struct.pack("<I",len(models))+table).ljust(2048,b"\0") +
                                   b"".join(data.ljust(2048,b"\0") for _,data in models))


if __name__ == "__main__":
    subprocess.run([sys.argv[1], "--check-models"], check=True)
    with tempfile.TemporaryDirectory() as stage:
        root=Path(stage)
        make_fixture(root)
        result=subprocess.run([sys.argv[1],str(root),"4","5","6",str(root/"station")],
                              check=True,stdout=subprocess.PIPE,text=True)
        if ("area_placements=6 decoded_placements=5 triangles_in_models=3 textured_materials=1 resolved_materials=1"
                not in result.stdout or "rejected_unique_models=1" not in result.stdout):
            raise SystemExit(result.stdout)
        print(result.stdout.strip())
        for interior, count in [(1, 3), (2, 3), (3, 2), (13, 2)]:
            output = subprocess.check_output([sys.argv[1],str(root),"4","5","6",str(root/"station"),
                                              str(interior)], text=True)
            if f"area_placements={count} decoded_placements={count} " not in output:
                raise SystemExit(output)

        # A missing base dictionary or damaged optional one must not shadow
        # a valid texture from another group. Use a single 4x4 BC1 block.
        (root/"station"/"brick.png").unlink()
        data = struct.pack("<4HII8x", 0, 0x83f0, 4, 4, 12, 0)
        for group in ("gta3", "gta_int", "txd", "samp"):
            directory = root/"texdb"/group
            directory.mkdir(parents=True)
            (directory/(group+".txt")).write_text('"brick" width=4 height=4\n')
            (directory/(group+".dxt.dat")).write_bytes(data)
            table = directory/(group+".dxt.toc")
            table.write_bytes(struct.pack("<II", len(data), 0))
            output = subprocess.check_output([sys.argv[1],str(root),"4","5","6",str(root/"station")], text=True)
            if "resolved_materials=1" not in output:
                raise SystemExit(group + " failed")
            table.write_bytes(struct.pack("<II", len(data) + 1, 0))

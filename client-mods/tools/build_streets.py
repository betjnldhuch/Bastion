"""Build Los Santos street and facade textures for PC and Android."""
import hashlib
import io
import json
import struct
import zlib
from pathlib import Path

from PIL import Image

from txdpatch import hdr

ROOT = Path(__file__).resolve().parents[2]
SOURCE = ROOT / "client-mods/streets/src"
PACK = ROOT / "launcher/client-pack"
RW_VERSION = 0x1803FFFF

# Each PC dictionary needs a patch. Android looks up each material by name.
DICTIONARIES = {
    "jeffers4_lae": ("browntin1", "comptwall10", "greenwall2", "shitydoor1_256", "ws_cargoshipdoor"),
    "lanroad": ("crossing_law", "easykerb", "sidelatino1_LAe", "sl_pavebutt1",
                "snpedtest1", "tarmacplain_bank"),
    "union_las": ("crazypave", "easykerb", "snpedtest1", "tarmacplain_bank",
                  "lasjmroof", "lasunion1", "lasunion2", "lasunion5", "lasunion7",
                  "lasunion95", "lasunion96", "lasunion98", "lasunion995"),
    "railway_las": ("concretenewb256", "lasjmroof", "lasunion2", "lasunion5", "lasunion7"),
    "civic06_lan": ("tarmacplain_bank",),
    "idlewood3_lae": ("FastFood1_LAe", "pizzasign_LAe", "pizzasign2LA", "comptwall36",
                      "brickred2", "sjmhoodlawn41"),
    "idlewood6_lae": ("reeces_LAe", "barberpole1", "barbershop1", "LoadingDoorClean"),
    "paynspray_lae": ("laspryshpsig1", "bigblue2", "bigblue3"),
    "laeroads2s": ("snpedtest1", "crossing_law", "sjmhoodlawn41", "trainground1"),
    "idlewood6_detail": ("snpedtest1", "crossing_law"),
    "lasroads_las2": ("snpedtest1", "sjmhoodlawn41"),
    "contachou1_lae2": ("alleydoor9b", "brickred2", "comptwall26", "comptwall27",
                        "gangwin1_LAe", "gangwin5_LAe", "shingles5", "shingles6",
                        "woodwarewall1", "ws_garagedoor2_green"),
    "landhub": ("grasspatch_64HV", "sidewgrass4", "sidewgrass_fuked", "yardgrass1"),
    "lae2roadshub": ("crossing_law", "dt_road", "dt_road_stoplinea", "kbpavement_test",
                     "plaintarmac1", "sidewgrass1", "sidewgrass2", "sidewgrass3",
                     "sidewgrass_fuked", "sjmhoodlawn41", "snpedtest1", "sidewgrass5",
                     "trainground1", "trainground3"),
    "lae2roads": ("LAroad_offroad1", "crossing_law", "dt_road", "dt_road_stoplinea",
                  "kbpavement_test", "macbrij2_LAe", "sidewgrass1", "sjmhoodlawn41",
                  "snpedtest1", "tarmacplain_bank"),
    "ganton01_lae2": ("alleydoor4", "alleydoor8", "decoacwallbtmb21_256", "g_256",
                      "snpdwingrat1", "ws_white_wall1", "yelloplaster1"),
    "templae2land": ("LAstripmall1", "LAstripmall2", "barberpole1", "bincoslae2_128",
                     "bincowin", "bluapartwall1_256", "shopdoors1_LAe", "sidewgrass5"),
    "railtracklae": ("trainground2", "ws_traingravel", "ws_traintrax1"),
}
MASK_NAMES = {"pizzasign2LA": "pizzasign2LA_m"}
NAMES = sorted({name for names in DICTIONARIES.values() for name in names})


def mobile_images():
    for name in NAMES:
        with Image.open(SOURCE / (name + ".png")) as image:
            image.thumbnail((512, 512), Image.Resampling.LANCZOS)
            yield name.lower(), image.convert("RGBA")


def street_native(name):
    with Image.open(SOURCE / (name + ".png")) as source:
        return encode_street_image(name,source)


def encode_street_image(name, source):
    mask = MASK_NAMES.get(name, "")
    pixel_format = "DXT5" if mask else "DXT1"
    image = source.convert("RGBA" if mask else "RGB")
    size = image.size
    levels = []
    while True:
        dds = io.BytesIO()
        image.save(dds, format="DDS", pixel_format=pixel_format)
        block = dds.getvalue()[128:]
        block_bytes = 16 if mask else 8
        expected = ((image.width + 3) // 4) * ((image.height + 3) // 4) * block_bytes
        if len(block) != expected:
            raise ValueError(f"Invalid {pixel_format} mip size for {name}")
        levels.append(struct.pack("<I", len(block)) + block)
        if image.size == (1, 1):
            break
        image = image.resize((max(1, image.width // 2), max(1, image.height // 2)),
                             Image.Resampling.LANCZOS)
    header = struct.pack("<II32s32sI4sHH4B", 9, 0x1106, name.encode("ascii"), mask.encode("ascii"),
                         0x8300 if mask else 0x8200, pixel_format.encode("ascii"),
                         *size, 16, len(levels), 4, 9 if mask else 8)
    body = hdr(1, header + b"".join(levels), RW_VERSION) + hdr(3, b"", RW_VERSION)
    return hdr(21, body, RW_VERSION)


def main():
    from build_mobile import OUT, btx, write_version

    rasters = {name: street_native(name) for name in NAMES}
    manifest = PACK / "client-pack.json"
    data = json.loads(manifest.read_bytes())
    entries = {entry["url"]: entry for entry in data["files"]}
    changed = False
    for dictionary, names in DICTIONARIES.items():
        for name in names:
            url = f"pack/models/gta3.img/{dictionary}.txd/{name}.tex"
            payload = rasters[name]
            dest = PACK / url
            dest.parent.mkdir(parents=True, exist_ok=True)
            if not dest.exists() or dest.read_bytes() != payload:
                dest.write_bytes(payload)
            entry = dict(path="models/gta3.img", name=dictionary + ".txd", texture=name,
                         url=url, size=len(payload), sha256=hashlib.sha256(payload).hexdigest())
            if entries.get(url) != entry:
                changed = True
                entries[url] = entry
    if changed:
        data["version"] += 1
        data["files"] = list(entries.values())
        pending = manifest.with_suffix(".json.tmp")
        pending.write_bytes((json.dumps(data, ensure_ascii=False, indent=2) + "\n").encode())
        pending.replace(manifest)

    for key, image in mobile_images():
        dest = Path(OUT) / "tex" / (key + ".btx")
        if dest.exists():
            previous = dest.read_bytes()
            header = struct.pack("<4sIII", b"BTX1", *image.size, max(0, len(previous) - 16))
            if previous[:16] == header:
                try:
                    if zlib.decompress(previous[16:]) == image.tobytes():
                        continue
                except zlib.error:
                    pass
        dest.write_bytes(btx(image, key))
    write_version()


if __name__ == "__main__":
    main()

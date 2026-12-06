"""Package the server's station-grid generator with the active gamemode spawn."""
import argparse
from pathlib import Path
import shutil
import tempfile
import zipapp

from spawn_surface import spawn_point


ENTRY = '''import argparse
import json
from pathlib import Path
import tempfile
from walk_sector import make_sector

parser = argparse.ArgumentParser(description="Build Bastion's server-side station walking grid.")
parser.add_argument("archive", type=Path, help="local mobile game ZIP")
parser.add_argument("output", nargs="?", type=Path, default=Path("station-walk.json"))
args = parser.parse_args()
grid = make_sector(args.archive, SPAWN)
side = grid["side"]
if grid["cells"][(side // 2) * side + side // 2] is None:
    parser.exit(1, "The selected archive has no supporting ground at the station spawn.\\n")
target = args.output.resolve()
with tempfile.NamedTemporaryFile(mode="w", encoding="utf-8", dir=target.parent, delete=False) as out:
    temp = Path(out.name)
    try:
        json.dump(grid, out, separators=(",", ":"), allow_nan=False)
    except BaseException:
        out.close()
        temp.unlink(missing_ok=True)
        raise
try:
    temp.replace(target)
finally:
    temp.unlink(missing_ok=True)
print(target)
'''


def build(config, output):
    spawn = spawn_point(config.read_bytes())
    base = Path(__file__).parent
    with tempfile.TemporaryDirectory() as directory:
        stage = Path(directory)
        for name in ("walk_sector.py", "spawn_surface.py", "inspect_archive.py"):
            shutil.copyfile(base / name, stage / name)
        (stage / "__main__.py").write_text(f"SPAWN = {spawn!r}\n" + ENTRY, encoding="utf-8")
        zipapp.create_archive(stage, output, compressed=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("config", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    build(args.config, args.output)

"""Exercise the same C++ directory/IMG/DFF readers that run on iPhone, in runner temp."""
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path, PurePosixPath
from zipfile import ZipFile

from spawn_surface import spawn_point


def probe(archive, config, executable, textures):
    spawn = spawn_point(config.read_bytes())
    # Only local map inputs are needed. Do not copy accounts, settings, or other game data.
    with tempfile.TemporaryDirectory(dir=archive.parent) as tmp, ZipFile(archive) as package:
        for info in package.infolist():
            name = PurePosixPath(info.filename.replace("\\", "/"))
            group = name.parent.name.lower()
            world_db = (name.parent.parent.name.lower() == "texdb" and group in {"gta3", "gta_int", "txd", "samp"}
                        and name.name.lower() in {group+".txt", group+".dxt.dat", group+".dxt.toc"})
            if info.is_dir() or not world_db and name.suffix.lower() not in {".ide", ".ipl", ".img", ".dir", ".dff", ".btx", ".png"}:
                continue
            if name.is_absolute() or any(p in {"..", "."} or ":" in p for p in name.parts):
                raise ValueError("Invalid archive member")
            out = Path(tmp).joinpath(*name.parts)
            out.parent.mkdir(parents=True, exist_ok=True)
            with package.open(info) as src, out.open("wb") as dst:
                shutil.copyfileobj(src, dst, 1024 * 1024)
        subprocess.run([str(executable.resolve()), tmp, *map(str, spawn), str(textures.resolve())], check=True)


if __name__ == "__main__":
    probe(*map(Path, sys.argv[1:]))

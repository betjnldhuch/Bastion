"""Embed a prepared Bastion game cache in an unsigned IPA before signing it."""

import argparse
import hashlib
from pathlib import Path
import shutil
import tempfile
from zipfile import ZIP_DEFLATED, ZipFile


APP = "Payload/Bastion.app/"
CACHE = APP + "BastionGameCache/"
FORMATS = {".ide", ".ipl", ".img", ".dir", ".dff", ".png", ".btx", ".txd", ".toc", ".dat", ".txt"}


def bundle(ipa, cache, output):
    if output.exists():
        raise FileExistsError(output)
    with ipa.open("rb") as app_file, cache.open("rb") as cache_file:
        digest = hashlib.file_digest(cache_file, "sha256").hexdigest()
        with ZipFile(app_file) as app, ZipFile(cache_file) as assets:
            names = app.namelist()
            if APP + "Info.plist" not in names or any(
                name.startswith(CACHE) or "/_CodeSignature/" in name or name.endswith(".mobileprovision")
                for name in names
            ):
                raise ValueError("Expected an unsigned Bastion IPA without bundled game data")
            with tempfile.TemporaryDirectory(dir=output.parent) as temporary:
                staging = Path(temporary) / "Bastion.ipa"
                with ZipFile(staging, "w", compression=ZIP_DEFLATED, compresslevel=3) as result:
                    for entry in app.infolist():
                        with app.open(entry) as source, result.open(entry, "w") as target:
                            shutil.copyfileobj(source, target)
                    seen = set()
                    for entry in assets.infolist():
                        if entry.is_dir():
                            continue
                        parts = entry.filename.split("/")
                        suffix = Path(parts[-1]).suffix.lower()
                        if (any(p in {"", ".", ".."} or ":" in p or "\\" in p for p in parts)
                                or suffix not in FORMATS or entry.filename.casefold() in seen):
                            raise ValueError(f"Unexpected cache entry: {entry.filename}")
                        seen.add(entry.filename.casefold())
                        with assets.open(entry) as source, result.open(CACHE + entry.filename, "w") as target:
                            shutil.copyfileobj(source, target)
                    if not any(name.endswith(".ipl") for name in seen):
                        raise ValueError("Missing map placements")
                    result.writestr(CACHE + "archive.sha256", digest)
                staging.rename(output)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for argument in ("ipa", "cache", "output"):
        parser.add_argument(argument, type=Path)
    args = parser.parse_args()
    bundle(args.ipa, args.cache, args.output)

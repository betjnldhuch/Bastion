"""Exercise the direct client on an isolated Windows open.mp release, never a live server."""
import argparse
import json
import os
from pathlib import Path
import shutil
import socket
import subprocess
import tempfile
import time
import zipfile
import xml.etree.ElementTree as ET


def playmode(editor, library, port, stage):
    lab = Path(__file__).resolve().parent
    project = stage / "Unity"
    source = lab.parents[1] / "unity"
    shutil.copytree(source / "Assets", project / "Assets")
    (project / "Assets/csc.rsp").write_text("-define:BASTION_DIRECT_LAB\n")
    shutil.copytree(source / "ProjectSettings", project / "ProjectSettings")
    packages = project / "Packages"
    packages.mkdir()
    manifest = json.loads((source / "Packages/manifest.json").read_text())
    manifest["dependencies"]["com.unity.test-framework"] = "1.8.0"
    (packages / "manifest.json").write_text(json.dumps(manifest))
    plugins = project / "Assets/Plugins/x86_64"
    plugins.mkdir(parents=True, exist_ok=True)
    shutil.copy2(library, plugins / "BastionDirect.dll")
    tests = project / "Assets/DirectTests"
    tests.mkdir()
    shutil.copy2(lab / "DirectWalkTests.cs", tests)
    (tests / "DirectTests.asmdef").write_text(json.dumps({
        "name": "Bastion.DirectTests", "optionalUnityReferences": ["TestAssemblies"]
    }))
    result = Path.cwd() / "direct-results.xml"
    log = Path.cwd() / "direct-playmode.log"
    subprocess.run([editor, "-batchmode", "-nographics", "-projectPath", project,
                    "-runTests", "-testPlatform", "PlayMode",
                    "-testFilter", "DirectWalkTests", "-testResults", result, "-logFile", log],
                   check=True, timeout=420, env=dict(os.environ, BASTION_LAB_PORT=str(port)))
    cases = ET.parse(result).findall(".//test-case")
    if len(cases) != 1 or cases[0].get("result") != "Passed":
        raise AssertionError("Unity did not pass DirectWalkTests")


def verify(archive, executable, unity=None):
    with tempfile.TemporaryDirectory(prefix="bastion-direct-") as stage:
        with zipfile.ZipFile(archive) as package:
            package.extractall(stage)
        root = Path(stage) / "Server"
        qawno = root / "qawno"
        subprocess.run([qawno / "pawncc.exe", Path(__file__).with_name("walk.pwn").resolve(),
                        "-i" + str(qawno / "include"), "-o" + str(root / "gamemodes" / "walk.amx"),
                        "-d3", "-;+", "-(+"], cwd=root, check=True)
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
            sock.bind(("127.0.0.1", 0))
            port = sock.getsockname()[1]
        config = root / "config.json"
        settings = json.loads(config.read_text(encoding="utf8"))
        settings.update(announce=False, enable_query=False, max_players=1)
        settings["network"].update(port=port, bind="127.0.0.1")
        settings["artwork"]["enable"] = False
        settings["pawn"].update(main_scripts=["walk 1"], side_scripts=[], legacy_plugins=[])
        settings["rcon"]["enable"] = False
        config.write_text(json.dumps(settings), encoding="utf8")
        log = root / "fixture.log"
        with log.open("wb") as output:
            server = subprocess.Popen([root / "omp-server.exe"], cwd=root, stdout=output,
                                      stderr=subprocess.STDOUT)
            try:
                for _ in range(100):
                    if server.poll() is not None:
                        raise RuntimeError("open.mp exited")
                    if b"LAB_READY" in log.read_bytes():
                        break
                    time.sleep(.1)
                else:
                    raise TimeoutError("Pawn did not start")
                time.sleep(.3)
                if unity:
                    playmode(unity, executable, port, Path(stage))
                else:
                    subprocess.run([executable, str(port)], cwd=root, check=True, timeout=20)
                result = log.read_bytes()
                for event in (b"CONNECT", b"REQUEST", b"SPAWN", b"FORWARD", b"TURN", b"STOP"):
                    _, marker, result = result.partition(b"LAB_" + event)
                    if not marker:
                        raise AssertionError(event)
                    print(marker.decode())
            except Exception:
                print(log.read_text(encoding="utf8", errors="replace")[-1300:])
                raise
            finally:
                if server.poll() is None:
                    server.terminate()
                server.wait(timeout=5)
                if unity:
                    # Let the package manager release the temporary project on Windows.
                    time.sleep(3)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("archive", type=Path)
    parser.add_argument("executable", type=Path)
    parser.add_argument("--unity", type=Path, help="Unity editor path; pass the DLL instead of the probe")
    args = parser.parse_args()
    verify(args.archive.resolve(), args.executable.resolve(), args.unity)

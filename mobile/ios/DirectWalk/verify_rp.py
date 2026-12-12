"""Two real RakNet sessions and disposable RP accounts. Never points at a live server."""
import argparse
from contextlib import contextmanager
import ctypes as ct
import json
from pathlib import Path
import secrets
import shutil
import socket
import subprocess
import tempfile
import time
import zipfile

HERE = Path(__file__).resolve().parent


def compile_test(root, modes, temp):
    shutil.copytree(modes, temp)
    source = temp / "rp.pwn"
    # Edit only this temporary CP1251 copy. Keep all normal auth and spawn checks.
    data = source.read_bytes()
    data = data.replace(b"\r\n", b"\n")
    for anchor, replacement in [
        (b"public OnGameModeInit()", b'#include "rp_walk.inc"\npublic OnGameModeInit()'),
        (b"Kidnap_OnSpawn(playerid);", b"Kidnap_OnSpawn(playerid);\n\tLabSpawn(playerid);"),
        (b"Fps_OnUpdate(playerid);", b"LabWalk(playerid);\n\tFps_OnUpdate(playerid);"),
        (b"public OnPlayerDisconnect(playerid, reason)\n{",
         b"public OnPlayerDisconnect(playerid, reason)\n{\n\tlabSpawned[playerid] = false;"),
    ]:
        if data.count(anchor) != 1:
            raise RuntimeError("Unexpected Pawn callback: " + anchor.decode())
        data = data.replace(anchor, replacement)
    source.write_bytes(data)
    shutil.copyfile(HERE / "rp_walk.inc", temp / "rp_walk.inc")
    subprocess.run([root / "qawno/pawncc.exe", "rp.pwn", "-i" + str(root / "qawno/include"),
                    "-i.", "-o" + str(root / "gamemodes/rp.amx"), "-d3", "-;+", "-(+"],
                   cwd=temp, check=True)


@contextmanager
def server(archive, modes, expected_spawns=3):
    with tempfile.TemporaryDirectory(prefix="direct-rp-") as stage:
        root = Path(stage) / "Server"
        with zipfile.ZipFile(archive) as package:
            package.extractall(stage)
        compile_test(root, modes, Path(stage) / "test-modes")
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
            sock.bind(("127.0.0.1", 0))
            port = sock.getsockname()[1]
        config = root / "config.json"
        settings = json.loads(config.read_text(encoding="utf-8-sig"))
        # Use the normal server capacity. This is not a last-slot admission test.
        settings.update(announce=False, enable_query=False)
        settings["network"].update(port=port, bind="127.0.0.1")
        settings["artwork"]["enable"] = False
        settings["pawn"].update(main_scripts=["rp 1"], side_scripts=[], legacy_plugins=[])
        settings["rcon"]["enable"] = False
        config.write_text(json.dumps(settings), encoding="utf8")
        log = root / "test.log"
        with log.open("wb") as output:
            proc = subprocess.Popen([root / "omp-server.exe"], cwd=root,
                                    stdout=output, stderr=subprocess.STDOUT)
            try:
                for _ in range(450):
                    if proc.poll() is not None:
                        raise RuntimeError("open.mp failed to start")
                    if b" loaded  |" in log.read_bytes():
                        break
                    time.sleep(.1)
                else:
                    raise TimeoutError("RP initialization did not finish")
                time.sleep(.5)
                yield port
                if expected_spawns and log.read_bytes().count(b"LAB_RP_SPAWN") != expected_spawns:
                    raise AssertionError("Unexpected number of RP spawns")
            finally:
                if proc.poll() is None:
                    proc.terminate()
                proc.wait(timeout=5)


def load(path):
    dll = ct.CDLL(str(path.resolve()))
    ptr, num, val = ct.c_void_p, ct.c_int32, ct.c_float
    xyz = [ct.POINTER(val)] * 3
    for name, result, arguments in [
        ("bastion_rp_open", ptr, [ct.c_uint16, num]),
        ("bastion_walk_tick", num, [ptr, val, val, *xyz]),
        ("bastion_peer", num, [ptr, *xyz]),
        ("bastion_dialog", num, [ptr, ct.POINTER(num), ptr, num]),
        ("bastion_respond", num, [ptr, num, num, ct.c_char_p, num]),
        ("bastion_walk_close", None, [ptr]),
    ]:
        func = getattr(dll, name)
        func.restype, func.argtypes = result, arguments
    return dll


class Player:
    def __init__(self, dll, port, observer, password):
        self.dll, self.password = dll, password
        self.handle = dll.bastion_rp_open(port, int(observer))
        if not self.handle:
            raise RuntimeError("Failed to open RP client")
        self.dialogs = []
        self.body = ct.create_string_buffer(8192)
        self.next_reply = 0
        self.position = self.peer = None
        self.ready = False

    def close(self):
        if self.handle:
            self.dll.bastion_walk_close(self.handle)
            self.handle = None

    def tick(self, right=0, forward=0):
        xyz = [ct.c_float() for _ in range(3)]
        status = self.dll.bastion_walk_tick(self.handle, right, forward, *xyz)
        if status < 0:
            raise RuntimeError(f"RP client disconnected after styles {self.dialogs}")
        if status == 1:
            self.position = tuple(v.value for v in xyz)
        self.peer = (tuple(v.value for v in xyz)
                     if self.dll.bastion_peer(self.handle, *xyz) else None)
        style = ct.c_int32()
        revision = self.dll.bastion_dialog(self.handle, style, self.body, len(self.body))
        if revision < 0:
            raise RuntimeError("Invalid dialog")
        self.ready = status == 1 and not revision
        if not revision or time.monotonic() < self.next_reply:
            return
        if len(self.dialogs) >= 16:
            raise RuntimeError("Too many dialogs")
        self.dialogs.append(style.value)
        text = self.password if style.value == 3 else b""
        item = 0 if style.value in (2, 4, 5) else -1
        reply = self.dll.bastion_respond
        assert not reply(self.handle, revision-1, item, text, len(text))
        if item == 0:
            assert not reply(self.handle, revision, 32767, b"", 0)
        if not reply(self.handle, revision, item, text, len(text)):
            raise RuntimeError(f"Dialog failed, styles {self.dialogs}")
        assert not reply(self.handle, revision, item, text, len(text))
        self.next_reply = time.monotonic() + .2


def pump(players, duration, direction=(0, 0), until=None):
    start = time.monotonic()
    while time.monotonic() - start < duration:
        for i, player in enumerate(players):
            player.tick(*(direction if i == 0 else (0, 0)))
        if until and until():
            return
        time.sleep(.008)
    if until:
        raise AssertionError([(p.dialogs, p.position, p.peer) for p in players])


def verify(dll, port):
    password = secrets.token_hex(8).encode()
    player = Player(dll, port, False, password)
    observer = None
    try:
        pump([player], 15, until=lambda: player.ready)
        assert 3 in player.dialogs and 2 in player.dialogs
        print("RP registration and spawn", player.dialogs, player.position, flush=True)
        pump([player], 2)
        observer = Player(dll, port, True, secrets.token_hex(8).encode())
        pair = [player, observer]
        pump(pair, 15, until=lambda: all(p.ready and p.peer for p in pair))
        pump(pair, .5)
        start = player.position
        pump(pair, .65, (0, 1))
        pump(pair, .65, (1, 0))
        pump(pair, .4)
        end = player.position
        assert all(.5 < end[i] - start[i] < 2.5 for i in (0, 1)), (start, end)
        assert observer.peer and all(abs(a-b) < .05 for a, b in zip(end, observer.peer))
        pump(pair, .35)
        assert player.position == end and observer.peer == end
        print("RP walk and stop confirmed by second client", observer.peer, flush=True)
        player.close()
        pump([observer], 1.5)
        assert observer.peer is None
        player = Player(dll, port, False, password)
        pump([player, observer], 15, until=lambda: player.ready and observer.peer)
        assert player.dialogs[0] == 3
        print("RP re-login and stream-in", player.dialogs, flush=True)
    finally:
        player.close()
        if observer:
            observer.close()


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("archive", type=Path)
    parser.add_argument("dll", type=Path)
    parser.add_argument("modes", type=Path)
    args = parser.parse_args()
    with server(args.archive.resolve(), args.modes.resolve()) as port:
        verify(load(args.dll), port)

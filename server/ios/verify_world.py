"""Start a disposable Windows open.mp server with Bastion's real Pawn gamemode."""
from verify_station_route import STRIDE, station_route
import argparse
import hashlib
import http.client
import json
import os
from pathlib import Path
import secrets
import shutil
import socket
import ssl
import struct
import subprocess
import tempfile
import time
import uuid
import zipfile


def free_port(kind):
    with socket.socket(socket.AF_INET, kind) as sock:
        sock.bind(("127.0.0.1", 0))
        return sock.getsockname()[1]


class Client:
    def __init__(self, port, cert):
        self.port = port
        self.ssl = ssl.create_default_context(cafile=str(cert))
        self.token = ""
        self.state = None

    def call(self, op, data=None, expected=200):
        headers = {"Content-Type": "application/json"}
        if self.token:
            headers["Authorization"] = "Bearer " + self.token
        conn = http.client.HTTPSConnection("127.0.0.1", self.port, context=self.ssl, timeout=8)
        try:
            conn.request("POST", "/bastion/v1/" + op, json.dumps(data or {}).encode(), headers)
            response = conn.getresponse()
            body = json.loads(response.read())
            assert response.status == expected, (op, response.status, body.get("error"))
            return body
        finally:
            conn.close()

    def join(self, nickname, server_password):
        reply = self.call("join", {"nick": nickname, "installation": str(uuid.uuid4()), "serverPassword": server_password})
        self.token = reply["token"]
        self.state = reply["state"]
        assert len(self.token) == 64 and self.state["nick"] == nickname

    def respond(self, password):
        dialog = self.state["dialog"]
        list_mode = dialog["style"] in (2, 4, 5)
        rows = dialog["body"].splitlines()
        text = password if dialog["style"] == 3 else ""
        if list_mode:
            title = rows[1 if dialog["style"] == 5 else 0]
            text = title.split("\t")[0]
        data = {"id": dialog["id"], "revision": dialog["revision"], "accepted": True,
                "row": 0 if list_mode else -1, "text": text, "sequence": self.state["sequence"] + 1}
        time.sleep(0.19)
        self.state = self.call("dialog", data)

    def to_spawn(self, password):
        for _ in range(32):
            if self.state["spawned"]:
                return
            if self.state["dialog"]:
                self.respond(password)
            else:
                time.sleep(0.2)
                self.state = self.call("state")
        raise AssertionError("The real gamemode did not spawn the player")

    def close(self):
        self.call("leave")
        self.call("state", expected=401)
        self.token = ""


def reported_count(port):
    octets = socket.inet_aton("127.0.0.1")
    header = b"SAMP" + octets + struct.pack("<H", port) + b"i"
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
        sock.settimeout(2)
        sock.sendto(header, ("127.0.0.1", port))
        data, _ = sock.recvfrom(4096)
    assert data[:11] == header
    return int.from_bytes(data[12:14], "little")


def verify_vehicle_visibility(client):
    """The disposable gamemode places nearby, distant and other-world vehicles."""
    for _ in range(40):
        time.sleep(0.25)
        client.state = client.call("state")
        markers = [line for line in client.state["messages"] if line.startswith("IOS_VEHICLE_FIXTURE ")]
        if not markers:
            continue
        visible, far, hidden = map(int, markers[-1].split()[1:])
        vehicles = client.state["vehicles"]
        ids = {car["id"] for car in vehicles}
        distances = [sum((car[k] - client.state[k]) ** 2 for k in ("x", "y", "z")) for car in vehicles]
        assert all(a <= b + 0.02 for a, b in zip(distances, distances[1:])), "Closest vehicles must be sent first"
        assert far not in ids and hidden not in ids, "Vehicle snapshot must not leak other-world or distant vehicles"
        if visible not in ids:
            continue
        car = next(car for car in vehicles if car["id"] == visible)
        assert car["model"] == 411 and all(isinstance(car[k], (int, float)) for k in ("x", "y", "z", "angle"))
        assert len(vehicles) <= 48
        assert isinstance(car["occupied"], bool) and isinstance(car["health"], (int, float))
        return
    raise AssertionError(("Expected fixture vehicle did not stream", markers, client.state.get("vehicles"),
                          {k: client.state[k] for k in ("x", "y", "z")}))


def verify_drive(client):
    # The route must remain unavailable on the normal RP map.
    time.sleep(0.65)
    client.state = client.call("state")
    client.call("drive", {"action": "enter", "sequence": client.state["sequence"] + 1}, expected=403)
    time.sleep(0.2)
    client.state = client.call("chat", {"text": "/ios_drive_fixture", "sequence": client.state["sequence"] + 1})
    for _ in range(40):
        time.sleep(0.25)
        client.state = client.call("state")
        if client.state["testDrive"]["canEnter"]:
            break
    assert client.state["virtualWorld"] == 987654 and client.state["testDrive"]["canEnter"], client.state
    before = client.state
    client.state = client.call("drive", {"action": "enter", "sequence": client.state["sequence"] + 1})
    # The incoming driver packet carries health and armour as separate bytes.
    assert abs(client.state["health"] - before["health"]) < 1.01, (before["health"], client.state["health"])
    assert abs(client.state["armour"] - before["armour"]) < 1.01, (before["armour"], client.state["armour"])
    car_id = client.state["testDrive"]["vehicleID"]
    assert isinstance(car_id, int) and client.state["testDrive"]["canControl"], client.state
    assert not client.state["testWalking"]
    start = next(car for car in client.state["vehicles"] if car["id"] == car_id)
    time.sleep(0.3)
    client.call("drive", {"action": "step", "dx": 5, "dy": 0, "sequence": client.state["sequence"] + 1}, expected=400)
    time.sleep(0.3)
    action = {"action": "step", "dx": 1, "dy": 0, "sequence": client.state["sequence"] + 1}
    client.state = client.call("drive", action)
    car = next(car for car in client.state["vehicles"] if car["id"] == car_id)
    assert abs(car["x"] - start["x"] - 0.35) < 0.05 and car["occupied"], car
    assert abs(client.state["x"] - car["x"]) < 0.01
    assert abs(car["health"] - start["health"]) < 0.01, car
    assert abs(client.state["health"] - before["health"]) < 1.01
    assert abs(client.state["armour"] - before["armour"]) < 1.01
    replay = client.call("drive", action)
    assert abs(replay["x"] - client.state["x"]) < 0.01
    time.sleep(0.3)
    client.state = client.call("drive", {"action": "exit", "sequence": client.state["sequence"] + 1})
    assert client.state["testDrive"]["vehicleID"] is None, client.state
    car = next(car for car in client.state["vehicles"] if car["id"] == car_id)
    assert not car["occupied"], car
    print("PASS: reserved-world vehicle entry, driver sync, replay rejection and exit")


def visible_position(observer, nick, target):
    for _ in range(25):
        state = observer.call("state")
        for peer in state["nearby"]:
            if peer["name"] == nick and all(abs(peer[k]-target[k]) < .02 for k in ("x", "y", "z")):
                return
        time.sleep(.2)
    raise AssertionError(("Observer did not receive player position", nick, state["nearby"]))


def floor_at(grid, x, y):
    gx,gy = (x-grid["x"])/grid["step"], (y-grid["y"])/grid["step"]
    i,j = int(gx), int(gy)
    a,b,c,d = grid["cells"][j*grid["side"]+i]
    u,v = gx-i, gy-j
    return (1-v)*((1-u)*a+u*b)+v*((1-u)*c+u*d)


def verify_station_controls(client):
    def command(text):
        time.sleep(.65)
        client.state = client.call("chat", {"text": text, "sequence": client.state["sequence"] + 1})

    command("/ios_station_car")
    for _ in range(24):
        time.sleep(.25)
        before = client.call("state")
        if any(car["model"] == 411 and abs(car["x"]-before["x"]-1.5) < .1 and
               abs(car["y"]-before["y"]) < .1 for car in before["vehicles"]):
            break
    else:
        raise AssertionError("Station obstacle vehicle did not stream")
    denied = client.call("move", {"dx": 1, "dy": 0, "sequence": before["sequence"]+1}, expected=403)
    assert denied["error"] == "Путь перекрыт транспортом.", denied
    after = client.call("state")
    assert all(after[k] == before[k] for k in ("sequence","x","y","z"))
    command("/ios_station_freeze")
    assert not client.state["stationWalking"]
    time.sleep(.3)
    client.call("move", {"dx": 1, "dy": 0, "sequence": client.state["sequence"]+1}, expected=403)
    command("/ios_station_clear")
    assert client.state["stationWalking"] and not client.state["testWalking"]
    print("PASS station mode: vehicle obstruction and Pawn freeze respected")


def verify(client, udp, server_password, observer, grid, station):
    walk = "stationWalking" if station else "testWalking"
    nick = "Test_Docker"
    account_password = "Port" + secrets.token_hex(4)
    client.call("join", {"nick": nick, "installation": str(uuid.uuid4()), "serverPassword": "wrong"}, expected=403)
    time.sleep(2.2)
    client.join(nick, server_password)
    assert not client.state["spawned"] and client.state["dialog"]
    client.call("move", {"dx": 1, "dy": 0, "sequence": 1}, expected=403)
    time.sleep(0.2)
    client.call("chat", {"text": "/stats", "sequence": 1}, expected=403)
    client.to_spawn(account_password)
    assert reported_count(udp) == 1, "The ordinary open.mp query should see the native player"
    assert sum(abs(client.state[k]) for k in ("x", "y", "z")) > 1
    assert isinstance(client.state["virtualWorld"], int) and isinstance(client.state["interior"], int)
    assert isinstance(client.state["skin"], int) and isinstance(client.state["heading"], (int, float))
    for _ in range(20):
        time.sleep(0.25)
        client.state = client.call("state")
        if client.state.get(walk):
            break
        if client.state["dialog"]:
            client.respond(account_password)
    assert client.state.get(walk), "Walking should be available after spawn"
    assert client.state["testWalking"] != client.state["stationWalking"]
    verify_vehicle_visibility(client)
    print("PASS: actual vehicle streaming, hidden world filtering and nearest-first ordering")
    # Quest_Intro is scheduled by the real mod three seconds after registration.
    # Consume its explicit welcome window before testing unrelated commands.
    deadline = time.monotonic() + 5.0
    while time.monotonic() < deadline:
        time.sleep(0.25)
        client.state = client.call("state")
        dialog = client.state["dialog"]
        if dialog:
            assert dialog["style"] == 0 and dialog["title"] == "\u041f\u0435\u0440\u0432\u044b\u0435 \u0448\u0430\u0433\u0438", dialog
            client.respond(account_password)
    assert client.state["dialog"] is None, client.state["dialog"]
    assert client.state["gps"] is not None, "The existing introductory quest must send a GPS marker"
    assert all(isinstance(client.state["gps"][k], (int, float)) for k in ("x", "y", "z"))
    if station:
        verify_station_controls(client)
    observer.join("Port_Observer", server_password)
    observer.to_spawn("Observer" + secrets.token_hex(4))
    start = client.call("state")
    visible_position(observer, nick, start)
    seq = start["sequence"] + 1
    client.call("move", {"dx": 10, "dy": 0, "sequence": seq}, expected=400)
    time.sleep(0.3)
    move = {"dx": 1, "dy": 0, "sequence": seq}
    client.state = client.call("move", move)
    assert abs(client.state["x"] - start["x"] - 0.45) < 0.06
    assert abs(client.state["y"] - start["y"]) < 0.01
    assert abs(client.state["z"] - 1 - floor_at(grid,client.state["x"],client.state["y"])) < .002
    visible_position(observer, nick, client.state)
    assert abs((client.state["heading"] - 270 + 180) % 360 - 180) < 2.0
    replay = client.call("move", move)
    assert replay["sequence"] == seq and abs(replay["x"] - client.state["x"]) < 0.01
    def step(dx,dy,expected=200):
        time.sleep(.28)
        return client.call("move", {"dx":dx, "dy":dy, "sequence":client.state["sequence"]+1}, expected=expected)
    client.state = step(-1,0)
    sx,sy,sz = (client.state[k] for k in ("x","y","z"))
    route, blocked, reached, touches_edge = station_route(grid,sx,sy,sz)
    heights=[sz]
    max_distance=0
    for src,dst in zip(route,route[1:]):
        client.state=step((dst[0]-src[0])*STRIDE/.45,(dst[1]-src[1])*STRIDE/.45)
        x,y,z = (client.state[k] for k in ("x","y","z"))
        assert abs(x-sx-dst[0]*STRIDE)<.01 and abs(y-sy-dst[1]*STRIDE)<.01
        assert abs(z-1-floor_at(grid,x,y))<.002
        visible_position(observer,nick,client.state)
        max_distance=max(max_distance,((x-sx)**2+(y-sy)**2)**.5)
        heights.append(z)
    assert max_distance>=3.99
    wall=route[-1]
    before=client.state
    denied=step((blocked[0]-wall[0])*STRIDE/.45,(blocked[1]-wall[1])*STRIDE/.45,403)
    assert denied["error"] == "Проход закрыт или нет опоры."
    after=client.call("state")
    assert all(after[k]==before[k] for k in ("sequence","x","y","z"))
    visible_position(observer,nick,after)
    observer.close()
    print(f"PASS station route: steps={len(route)-1} length_m={(len(route)-1)*STRIDE:.2f} "
          f"max_distance_m={max_distance:.2f} height_range_m={max(heights)-min(heights):.3f} "
          f"reachable_nodes={reached} observable_obstacle_rejection=true")
    time.sleep(0.3)
    client.state = client.call("state")
    assert 0 <= client.state["health"] <= 100
    assert 0 <= client.state["armour"] <= 100
    previous_messages = client.state["messages"]
    client.state = client.call("chat", {"text": "/invlist", "sequence": client.state["sequence"] + 1})
    dialog = client.state["dialog"]
    if dialog:
        assert dialog["style"] == 5 and dialog["title"].startswith("\u0421\u0443\u043c\u043a\u0430"), dialog
        assert "\t" in dialog["body"] and "\u0412\u043e\u0434\u0430" in dialog["body"], dialog
        time.sleep(0.2)
        answer = {"id": dialog["id"], "revision": dialog["revision"], "row": -1,
                  "text": "", "sequence": client.state["sequence"] + 1}
        client.call("dialog", dict(answer, accepted=True), expected=409)
        time.sleep(0.2)
        client.state = client.call("dialog", dict(answer, accepted=False))
        assert client.state["dialog"] is None, "Cancelling the inventory must close it"
    else:
        raise AssertionError(("Fixture water must be visible in inventory", previous_messages, client.state["messages"]))
    # The real Pawn gamemode limits commands to one every 500 ms.
    time.sleep(0.65)
    action = {"text": "/help", "sequence": client.state["sequence"] + 1}
    result = client.call("chat", action)
    assert result["dialog"], "The normal Bastion /help command should open its dialog"
    assert client.call("chat", action)["sequence"] == result["sequence"]
    client.close()
    time.sleep(2.3)
    assert reported_count(udp) == 0
    client.join(nick, server_password)
    assert client.state["dialog"]["style"] == 3, "Returning player should get a password dialog"
    client.respond("WrongPass")
    assert not client.state["spawned"] and client.state["dialog"]["style"] == 3
    client.to_spawn(account_password)
    assert reported_count(udp) == 1
    if station:
        time.sleep(.65)
        client.state = client.call("chat", {"text": "/ios_drive_fixture", "sequence": client.state["sequence"]+1})
        time.sleep(.35)
        client.state = client.call("state")
        assert client.state["virtualWorld"] == 987654 and not client.state["stationWalking"]
        assert not client.state["testDrive"]["canEnter"]
        client.call("move", {"dx": 1, "dy": 0, "sequence": client.state["sequence"]+1}, expected=403)
        time.sleep(.3)
        client.call("drive", {"action": "enter", "sequence": client.state["sequence"]+1}, expected=403)
        print("PASS station mode: other world rejected and fixture driving disabled")
    else:
        verify_drive(client)
    client.close()
    print("PASS: server password, registration, actual Pawn spawn, UDP player count, /help, repeat action, logout, incorrect and correct account password")


def run(archive, module, gamemodes, openssl, sector=None, station=False):
    expected = "db44b6cedc78e79fa4c7470ec81186ad9e880ad34529ae78fddfea70ec603223"
    assert hashlib.sha256(archive.read_bytes()).hexdigest() == expected, "Unexpected open.mp distribution"
    with tempfile.TemporaryDirectory(prefix="bastion-ios-test-") as directory:
        stage = Path(directory)
        with zipfile.ZipFile(archive) as package:
            package.extractall(stage)
        root = stage / "Server"
        shutil.copy2(module, root / "components" / "BastionIOS.dll")
        compiler = root / "qawno" / "pawncc.exe"
        # Compile a disposable copy of the real gamemode with a fixture timer.
        # Avoid relying on side-script spawn callback ordering or changing production Pawn files.
        test_modes = stage / "test-gamemodes"
        shutil.copytree(gamemodes, test_modes)
        source = test_modes / "rp.pwn"
        raw = source.read_bytes()
        anchor = b"public OnPlayerSpawn(playerid)"
        assert raw.count(anchor) == 1
        raw = raw.replace(anchor, b"new IOSStationCar = INVALID_VEHICLE_ID;\nforward IOSFixtureVehicles(playerid);\n" + anchor, 1)
        hook = b"AC_OnSpawn(playerid);"
        assert raw.count(hook) == 1
        raw = raw.replace(hook, b'SetTimerEx("IOSFixtureVehicles", 1000, false, "i", playerid);\n\t' + hook, 1)
        command = b"public OnPlayerCommandText(playerid, cmdtext[])"
        assert raw.count(command) == 1
        # The command exists only in this temporary compiled test copy.
        start = raw.index(b"{", raw.index(command))
        raw = raw[:start+1] + b'''
    if (!strcmp(cmdtext, "/ios_station_car") && Player[playerid][pLogged])
    {
        new Float:x, Float:y, Float:z;
        GetPlayerPos(playerid, x, y, z);
        IOSStationCar = CreateVehicle(411, x+1.5, y, z, 90.0, 1, 1, -1);
        return 1;
    }
    if (!strcmp(cmdtext, "/ios_station_freeze") && Player[playerid][pLogged])
    {
        TogglePlayerControllable(playerid, false);
        return 1;
    }
    if (!strcmp(cmdtext, "/ios_station_clear") && Player[playerid][pLogged])
    {
        if (IsValidVehicle(IOSStationCar)) DestroyVehicle(IOSStationCar);
        IOSStationCar = INVALID_VEHICLE_ID;
        TogglePlayerControllable(playerid, true);
        return 1;
    }
    if (!strcmp(cmdtext, "/ios_drive_fixture") && Player[playerid][pLogged])
    {
        SetPlayerVirtualWorld(playerid, 987654);
        SetPlayerInterior(playerid, 0);
        SetPlayerPos(playerid, 0.0, 0.0, 1000.0);
        TogglePlayerControllable(playerid, true);
        new car = CreateVehicle(411, 2.0, 0.0, 1000.0, 90.0, 1, 1, -1);
        SetVehicleVirtualWorld(car, 987654);
        return 1;
    }
''' + raw[start+1:]
        raw += b'''
public IOSFixtureVehicles(playerid)
{
    if (!IsPlayerConnected(playerid)) return 1;
    new Float:x, Float:y, Float:z, world = GetPlayerVirtualWorld(playerid);
    GetPlayerPos(playerid, x, y, z);
    Inv_Add(playerid, INV_WATER, 1);
    new nearCar = CreateVehicle(411, x+30.0, y, z, 90.0, 1, 1, -1);
    new farCar = CreateVehicle(415, x+500.0, y, z, 0.0, 1, 1, -1);
    new hiddenCar = CreateVehicle(429, x-6.0, y, z, 0.0, 1, 1, -1);
    SetVehicleVirtualWorld(nearCar, world); SetVehicleVirtualWorld(farCar, world);
    SetVehicleVirtualWorld(hiddenCar, world+10000);
    LinkVehicleToInterior(nearCar, GetPlayerInterior(playerid));
    LinkVehicleToInterior(farCar, GetPlayerInterior(playerid));
    LinkVehicleToInterior(hiddenCar, GetPlayerInterior(playerid));
    new line[96]; format(line, sizeof line, "IOS_VEHICLE_FIXTURE %d %d %d", nearCar, farCar, hiddenCar);
    printf("%s", line);
    SendClientMessage(playerid, -1, line);
    return 1;
}
'''
        source.write_bytes(raw)
        subprocess.run([str(compiler), "rp.pwn", "-i" + str(root / "qawno" / "include"), "-i.",
                        "-o" + str(root / "gamemodes" / "rp.amx"), "-d3", "-;+", "-(+"],
                       cwd=test_modes, check=True)
        udp, tcp = free_port(socket.SOCK_DGRAM), free_port(socket.SOCK_STREAM)
        server_password = secrets.token_hex(8)
        cfg_path = root / "config.json"
        cfg = json.loads(cfg_path.read_text(encoding="utf-8-sig"))
        cfg.update(announce=False, enable_query=True, password=server_password)
        cfg["network"].update(bind="127.0.0.1", port=udp)
        cfg["pawn"].update(main_scripts=["rp 1"], side_scripts=[], legacy_plugins=[])
        cfg["rcon"].update(enable=False, password=secrets.token_hex(16))
        cfg_path.write_text(json.dumps(cfg), encoding="utf-8")
        cert, key = stage / "test.crt", stage / "test.key"
        subprocess.run([openssl,"req","-x509","-nodes","-newkey","rsa:2048","-days","1",
                        "-subj","/CN=localhost","-addext","subjectAltName=IP:127.0.0.1",
                        "-keyout",str(key),"-out",str(cert)],check=True,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
        import re
        axes = dict(re.findall(rb"#define\s+SPAWN_([XYZ])\s+(-?[\d.]+)", (gamemodes/"bastion"/"config.inc").read_bytes()))
        sx,sy,sz = (float(axes[k]) for k in (b"X",b"Y",b"Z"))
        if sector:
            grid = json.loads(sector.read_bytes())
        else:
            side, step = 64, .25
            heights = [[sz-1+.08*int(max(0,(i-side/2)*step)/.75)]*4
                       for j in range(side) for i in range(side)]
            grid = dict(version=1,x=sx-side*step/2,y=sy-side*step/2,step=step,side=side,
                        world=0,interior=0,cells=heights,obstacles=[])
            # Synthetic steps and a short wall only in the public test fixture.
            for i in range(side//2+8,side//2+24):
                cell=(side//2+3)*side+i
                grid["cells"][cell]=None
                grid["obstacles"].append(cell)
        grid_path = root/"scriptfiles"/"ios"/"station-walk.json" if station else stage/"walk.json"
        grid_path.parent.mkdir(parents=True, exist_ok=True)
        grid_path.write_text(json.dumps(grid),encoding="utf-8")
        env = dict(os.environ, BASTION_IOS_CERT=str(cert), BASTION_IOS_KEY=str(key),
                   BASTION_IOS_BIND="127.0.0.1", BASTION_IOS_PORT=str(tcp))
        if station:
            for name in ("BASTION_IOS_TEST_WALK","BASTION_IOS_TEST_DRIVE","BASTION_IOS_STATION_SECTOR"):
                env.pop(name, None)
        else:
            env.update(BASTION_IOS_WALK_SECTOR=str(grid_path), BASTION_IOS_TEST_WALK="1", BASTION_IOS_TEST_DRIVE="1")
        log = stage / "startup.log"
        with log.open("wb") as output:
            proc = subprocess.Popen([str(root / "omp-server.exe")],cwd=root,env=env,stdout=output,stderr=subprocess.STDOUT)
            try:
                client = Client(tcp, cert)
                for _ in range(90):
                    if proc.poll() is not None:
                        raise RuntimeError("Game server exited before accepting connections")
                    try:
                        client.call("state",expected=401)
                        break
                    except OSError:
                        time.sleep(0.5)
                else:
                    raise RuntimeError("HTTPS listener did not start")
                verify(client,udp,server_password,Client(tcp,cert),grid,station)
            except Exception:
                output.flush()
                print(log.read_bytes().decode("cp1251", errors="replace")[-5000:].encode("ascii","backslashreplace").decode())
                raise
            finally:
                if proc.poll() is None:
                    proc.terminate()
                proc.wait(timeout=10)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("archive", type=Path)
    parser.add_argument("module", type=Path)
    parser.add_argument("gamemodes", type=Path)
    parser.add_argument("openssl")
    parser.add_argument("--sector", type=Path)
    parser.add_argument("--station", action="store_true")
    args = parser.parse_args()
    run(args.archive.resolve(), args.module.resolve(), args.gamemodes.resolve(), args.openssl, args.sector, args.station)

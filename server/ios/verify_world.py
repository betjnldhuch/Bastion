"""Start a disposable Windows open.mp server with Bastion's real Pawn gamemode."""
from verify_station_route import STRIDE, station_route
import argparse
import struct
import hashlib
import hmac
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
        self.signing_key = None
        self.counter = 0

    def proof(self, op, payload):
        self.counter += 1
        message = f"bastion/v1/{op}\n{self.counter}\n".encode() + payload
        signature = hmac.new(self.signing_key, message, hashlib.sha256).hexdigest()
        return f"{self.counter}.{signature}"

    def call(self, op, data=None, expected=200, *, source_address=None, proof=None):
        payload = json.dumps(data or {}).encode()
        headers = {"Content-Type": "application/json"}
        if proof is None and self.signing_key:
            proof = self.proof(op, payload)
        if proof:
            headers["X-Bastion-Proof"] = proof
        if self.token:
            headers["Authorization"] = "Bearer " + self.token
        conn = http.client.HTTPSConnection("127.0.0.1", self.port, context=self.ssl, timeout=8,
                                           source_address=source_address)
        try:
            conn.request("POST", "/bastion/v1/" + op, payload, headers)
            response = conn.getresponse()
            body = json.loads(response.read())
            assert response.status == expected, (op, response.status, body.get("error"))
            if response.status == 401:
                assert "close" in response.getheader("Connection", "").lower()
            return body
        finally:
            conn.close()

    def join(self, nickname, server_password, *, signed=False):
        request = {"nick": nickname, "installation": str(uuid.uuid4()), "serverPassword": server_password}
        if signed:
            request["signedRequests"] = True
        reply = self.call("join", request)
        self.token = reply["token"]
        self.signing_key = reply["signingKey"].encode() if signed else None
        self.counter = 0
        if signed:
            assert len(self.signing_key) == 64 and self.signing_key != self.token.encode()
        else:
            assert "signingKey" not in reply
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
        self.signing_key = None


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
        assert (car.get("color1"), car.get("color2")) == (2, 137), car
        assert len(vehicles) <= 48
        assert isinstance(car["occupied"], bool) and isinstance(car["health"], (int, float))
        return
    raise AssertionError(("Expected fixture vehicle did not stream", markers, client.state.get("vehicles"),
                          {k: client.state[k] for k in ("x", "y", "z")}))


def verify_key(client, name, mask):
    time.sleep(.2)
    action = {"key":name, "sequence":client.state["sequence"]+1}
    client.call("key", action)
    assert client.call("key", action)["sequence"] == action["sequence"]
    for _ in range(20):
        time.sleep(.05)
        client.state=client.call("state")
        edges=[msg for msg in client.state["messages"] if "IOS_EDGE" in msg]
        if len(edges)>=2 and edges[-2].endswith(f"IOS_EDGE 0 {mask}") and edges[-1].endswith(f"IOS_EDGE {mask} 0"):
            return
    raise AssertionError((name,edges))


def verify_drive(client, passenger, server_password, passenger_password):
    wire=struct.pack("<HBBBBHHHfff",31,3,0x80|24,90,17,0,0,1024,1,2,3)
    assert len(wire)==24 and wire[2:6]==bytes([3,152,90,17])
    assert struct.unpack_from("<Hfff",wire,10)==(1024,1,2,3)
    # Incoming DriverSync uses raw little-endian floats and separate vitals.
    layout = struct.Struct("<4H4f3f3ff5BHI")
    wire = layout.pack(31,0,0,0, 1,0,0,0, 11,12,13, .5,0,0, 876, 98,47,3,0,0,0,77)
    assert layout.size == 63 and wire[52:55] == bytes([98,47,3])
    assert struct.unpack_from("<3f",wire,24) == (11,12,13)
    assert struct.unpack_from("<f",wire,36)[0] == .5 and struct.unpack_from("<I",wire,59)[0] == 77
    time.sleep(0.65)
    client.state = client.call("state")
    client.call("drive", {"action": "enter", "sequence": client.state["sequence"] + 1}, expected=403)
    time.sleep(0.2)
    client.state = client.call("chat", {"text": "/ios_drive_fixture", "sequence": client.state["sequence"] + 1})
    for _ in range(40):
        time.sleep(0.25)
        client.state = client.call("state")
        if client.state["drive"]["canEnter"]:
            break
    assert client.state["virtualWorld"] == 37 and client.state["drive"]["canEnter"], client.state
    before = client.state
    client.state = client.call("drive", {"action": "enter", "sequence": client.state["sequence"] + 1})
    # The incoming driver packet carries health and armour as separate bytes.
    assert abs(client.state["health"] - before["health"]) < 1.01, (before["health"], client.state["health"])
    assert abs(client.state["armour"] - before["armour"]) < 1.01, (before["armour"], client.state["armour"])
    car_id = client.state["drive"]["vehicleID"]
    assert isinstance(car_id, int) and client.state["drive"]["canControl"], client.state
    assert not client.state["canMove"]
    verify_key(client,"H",2)
    passenger.join("Port_Observer",server_password)
    passenger.to_spawn(passenger_password)
    time.sleep(.65)
    passenger.state=passenger.call("chat",{"text":"/ios_seat_fixture","sequence":passenger.state["sequence"]+1})
    for _ in range(40):
        time.sleep(.15)
        passenger.state=passenger.call("state")
        if passenger.state["drive"]["canEnterPassenger"]: break
    assert not passenger.state["drive"]["canEnter"]
    verify_key(passenger,"Alt",1024)
    for name in ("Y","N","F"):
        if name=="Y":
            time.sleep(.2)
            passenger.state=passenger.call("drive",{"action":"enter_passenger","sequence":passenger.state["sequence"]+1})
            assert passenger.state["drive"]["seat"]==1 and passenger.state["drive"]["vehicleID"]==car_id
            assert not passenger.state["drive"]["canControl"]
        verify_key(passenger,name,{"Y":65536,"N":131072,"F":16}[name])
    start = next(car for car in client.state["vehicles"] if car["id"] == car_id)
    assert start["model"] == 400
    time.sleep(0.3)
    client.call("drive", {"action": "step", "dx": 5, "dy": 0, "sequence": client.state["sequence"] + 1}, expected=400)
    time.sleep(0.3)
    action = {"action":"step","dx":1,"dy":1,"sequence":client.state["sequence"]+1}
    client.state = client.call("drive", action)
    assert client.call("drive", action)["sequence"] == action["sequence"]
    time.sleep(.85)
    client.state = client.call("state")
    car = next(car for car in client.state["vehicles"] if car["id"] == car_id)
    distance = ((car["x"]-start["x"])**2+(car["y"]-start["y"])**2)**.5
    assert 0 < distance < 2 and car["occupied"] and car["z"] == start["z"], car
    passenger.state=passenger.call("state")
    assert passenger.state["drive"]["seat"]==1
    assert all(abs(passenger.state[k]-car[k])<.02 for k in ("x","y","z"))
    time.sleep(.2)
    passenger.state=passenger.call("drive",{"action":"exit","sequence":passenger.state["sequence"]+1})
    assert passenger.state["drive"]["vehicleID"] is None
    time.sleep(.2)
    passenger.state=passenger.call("drive",{"action":"enter_passenger","sequence":passenger.state["sequence"]+1})
    time.sleep(.2)
    passenger.call("chat",{"text":"/ios_eject_fixture","sequence":passenger.state["sequence"]+1})
    time.sleep(.35)
    assert passenger.call("state")["drive"]["seat"] is None
    passenger.close()
    assert abs(client.state["x"] - car["x"]) < 0.01
    assert abs(car["health"] - start["health"]) < 0.01, car
    assert abs(client.state["health"] - before["health"]) < 1.01
    assert abs(client.state["armour"] - before["armour"]) < 1.01
    replay = client.call("drive", action)
    assert abs(replay["x"] - client.state["x"]) < 0.01
    client.state = client.call("drive", {"action":"step","dx":0,"dy":0,"sequence":action["sequence"]+1})
    time.sleep(0.3)
    client.state = client.call("drive", {"action": "exit", "sequence": client.state["sequence"] + 1})
    assert client.state["drive"]["vehicleID"] is None, client.state
    car = next(car for car in client.state["vehicles"] if car["id"] == car_id)
    assert not car["occupied"], car
    print("PASS: reserved-world vehicle entry, driver sync, replay rejection and exit")


def visible_position(observer, nick, target):
    for _ in range(25):
        state = observer.call("state")
        for peer in state["nearby"]:
            assert type(peer["id"]) is int and peer["id"] >= 0, peer
            assert "money" not in peer, peer
            if peer["name"] == nick and all(abs(peer[k]-target[k]) < .02 for k in ("x", "y", "z")):
                return
        time.sleep(.2)
    raise AssertionError(("Observer did not receive player position", nick,
                          "target", (target["x"], target["y"], target["z"]),
                          "observer", (state["x"], state["y"], state["z"]), state["nearby"]))


def floor_at(grid, x, y):
    gx,gy = (x-grid["x"])/grid["step"], (y-grid["y"])/grid["step"]
    i,j = int(gx), int(gy)
    a,b,c,d = grid["cells"][j*grid["side"]+i]
    u,v = gx-i, gy-j
    return (1-v)*((1-u)*a+u*b)+v*((1-u)*c+u*d)


def verify(client, udp, server_password, observer, grid):
    nick = "Test_Docker"
    account_password = "Port" + secrets.token_hex(4)
    client.call("join", {"nick": nick, "installation": str(uuid.uuid4()), "serverPassword": "wrong"}, expected=403)
    time.sleep(2.2)
    client.join(nick, server_password, signed=True)
    assert not client.state["spawned"] and client.state["dialog"]
    # A token alone cannot inspect or close a signed session, even on the original IP.
    other_address = ("127.0.0.2", 0)
    unknown = observer.call("state", expected=401, source_address=other_address)
    assert "reason" not in unknown
    client.call("state", expected=401, proof="")
    client.call("leave", expected=401, source_address=other_address, proof="")
    proof = client.proof("state", b"{}")
    client.call("leave", expected=401, source_address=other_address, proof=proof)
    client.call("state", {"extra": 1}, expected=401, proof=proof)
    resumed = client.call("state", source_address=other_address, proof=proof)
    assert resumed["sequence"] == client.state["sequence"] and resumed["nick"] == nick
    assert resumed["networkChanges"] == 1 and "signingKey" not in resumed
    assert resumed["dialog"]["revision"] == client.state["dialog"]["revision"]
    client.call("state", expected=409, proof=proof)
    assert client.call("state")["networkChanges"] == 2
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
        if client.state.get("canMove"):
            break
        if client.state["dialog"]:
            client.respond(account_password)
    assert client.state.get("canMove"), "Test walking should be available after spawn"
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
    observer.join("Port_Observer", server_password)
    for op in ("state", "leave"):
        failure = observer.call(op, expected=401, source_address=other_address)
        assert failure.get("reason") == "address_changed"
    passenger_password="Observer" + secrets.token_hex(4)
    observer.to_spawn(passenger_password)
    start = client.call("state")
    visible_position(observer, nick, start)
    seq = start["sequence"] + 1
    client.call("move", {"dx": 10, "dy": 0, "sequence": seq}, expected=400)
    time.sleep(0.3)
    move = {"dx": 1, "dy": 0, "sequence": seq}
    client.state = client.call("move", move, source_address=other_address)
    assert client.state["spawned"] and client.state["networkChanges"] == 3
    replay = client.call("move", move)
    assert replay["sequence"] == seq and replay["networkChanges"] == 4
    time.sleep(.5)
    settled = client.call("state")
    assert 0 < settled["x"] - start["x"] <= 1.2
    assert abs(settled["y"] - start["y"]) < .01
    assert abs(settled["z"] - 1 - floor_at(grid,settled["x"],settled["y"])) < .002
    time.sleep(.15)
    assert client.call("state")["x"] == settled["x"]
    visible_position(observer, nick, settled)
    client.call("move", {"dx":-1,"dy":0,"sequence":seq+1})
    time.sleep(.10)
    client.state = client.call("move", {"dx":0,"dy":0,"sequence":seq+2})
    time.sleep(.2)
    assert client.call("state")["x"] == client.state["x"]
    observer.close()
    time.sleep(0.3)
    client.state = client.call("state")
    assert type(client.state["money"]) is int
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
    verify_drive(client,observer,server_password,passenger_password)
    client.close()
    print("PASS: server password, registration, actual Pawn spawn, UDP player count, /help, repeat action, logout, incorrect and correct account password")


def run(archive, module, gamemodes, openssl, sector=None):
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
        # Both sessions must start inside the one station covered by the walk grid.
        # The production load balancer would send the second player to a different
        # city. Limit only the temporary server's list, leaving visibility checks intact.
        stations = test_modes / "bastion" / "spawns.inc"
        script = stations.read_bytes()
        query = b"SELECT id, name, x, y, z, a FROM spawns ORDER BY id"
        assert script.count(query) == 1
        stations.write_bytes(script.replace(query, query.replace(
            b"ORDER BY id", b"WHERE name = 'Unity Station' ORDER BY id")))
        source = test_modes / "rp.pwn"
        raw = source.read_bytes()
        anchor = b"public OnPlayerSpawn(playerid)"
        assert raw.count(anchor) == 1
        raw = raw.replace(anchor, b"forward IOSFixtureVehicles(playerid);\n" + anchor, 1)
        hook = b"AC_OnSpawn(playerid);"
        assert raw.count(hook) == 1
        raw = raw.replace(hook, b'SetTimerEx("IOSFixtureVehicles", 1000, false, "i", playerid);\n\t' + hook, 1)
        command = b"public OnPlayerCommandText(playerid, cmdtext[])"
        assert raw.count(command) == 1
        # The command exists only in this temporary compiled test copy.
        start = raw.index(b"{", raw.index(command))
        raw = raw[:start+1] + b'''
    if (!strcmp(cmdtext, "/ios_eject_fixture")) { RemovePlayerFromVehicle(playerid); return 1; }
    if (!strcmp(cmdtext, "/ios_seat_fixture")) {
        SetPlayerVirtualWorld(playerid, 37);
        SetPlayerInterior(playerid, 0);
        SetPlayerPos(playerid, 0.0, 0.0, 1000.0);
        TogglePlayerControllable(playerid, true);
        return 1;
    }
    if (!strcmp(cmdtext, "/ios_drive_fixture") && Player[playerid][pLogged])
    {
        SetPlayerVirtualWorld(playerid, 37);
        SetPlayerInterior(playerid, 0);
        SetPlayerPos(playerid, 0.0, 0.0, 1000.0);
        TogglePlayerControllable(playerid, true);
        new locked = CreateVehicle(415, 0.5, 0.0, 1000.0, 90.0, 1, 1, -1);
        SetVehicleVirtualWorld(locked, 37);
        SetVehicleParamsEx(locked, -1, -1, -1, 1, -1, -1, -1);
        new car = CreateVehicle(400, 2.0, 0.0, 1000.0, 90.0, 1, 1, -1);
        SetVehicleVirtualWorld(car, 37);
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
    new nearCar = CreateVehicle(411, x+6.0, y, z, 90.0, 2, 137, -1);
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
        # Observe actual Pawn key edges without modifying production callbacks.
        scripts=root/"filterscripts"
        scripts.mkdir(exist_ok=True)
        probe=test_modes/"ios_keys.pwn"
        probe.write_text("""#include <open.mp>
public OnPlayerKeyStateChange(playerid, KEY:newkeys, KEY:oldkeys) {
    new msg[64];
    format(msg,sizeof msg,"IOS_EDGE %d %d",_:oldkeys,_:newkeys);
    SendClientMessage(playerid,-1,msg);
    return 1;
}
""",encoding="ascii")
        subprocess.run([str(compiler),str(probe),"-i"+str(root/"qawno"/"include"),
                        "-o"+str(scripts/"ios_keys.amx")],cwd=test_modes,check=True)
        udp, tcp = free_port(socket.SOCK_DGRAM), free_port(socket.SOCK_STREAM)
        server_password = secrets.token_hex(8)
        cfg_path = root / "config.json"
        cfg = json.loads(cfg_path.read_text(encoding="utf-8-sig"))
        cfg.update(announce=False, enable_query=True, password=server_password)
        cfg["network"].update(bind="127.0.0.1", port=udp)
        cfg["pawn"].update(main_scripts=["rp 1"], side_scripts=["filterscripts/ios_keys"], legacy_plugins=[])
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
        grid_path = stage/"walk.json"
        grid_path.write_text(json.dumps(grid),encoding="utf-8")
        env = dict(os.environ, BASTION_IOS_CERT=str(cert), BASTION_IOS_KEY=str(key),
                   BASTION_IOS_BIND="127.0.0.1", BASTION_IOS_PORT=str(tcp), BASTION_IOS_WALK_SECTOR=str(grid_path))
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
                verify(client,udp,server_password,Client(tcp,cert),grid)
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
    args = parser.parse_args()
    run(args.archive.resolve(), args.module.resolve(), args.gamemodes.resolve(), args.openssl, args.sector)

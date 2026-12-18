"""Package the public, outdoor points of a fresh Bastion world for ESC.

Usage: python client-mods/tools/export_map_markers.py --out build/ui
Read Pawn declarations, never an account database. Live /mk overrides,
player property, restricted and interior markers belong to the server's GPS.
"""
import argparse
from collections import Counter
import csv
from functools import lru_cache
import json
import math
from pathlib import Path
import re
import shutil

from build_radar import MAP

TOOLS = Path(__file__).resolve().parent
SRC = TOOLS.parents[1] / "server/gamemodes/bastion"
ART = TOOLS.parent / "radar/src"


@lru_cache(None)
def source(module):
    return (SRC / (module + ".inc")).read_text("cp1251")


def table(module, key):
    match = re.search(r"\b" + key + r"(?:\[[^\]]*\])+\s*=\s*\{(.*?)\}\s*;",
                      source(module), re.S)
    if not match:
        raise ValueError(f"Missing array {module}.{key}")
    return re.sub(r"//[^\n]*", "", match[1])


def rows(module, key):
    data = table(module, key)
    parsed = re.findall(r"\{([^{}]*)\}", data)
    if not parsed or len(parsed) != data.count("{"):
        raise ValueError(f"Invalid rows in {module}.{key}")
    return [[cell.strip() for cell in next(csv.reader([row.strip()], skipinitialspace=True))]
            for row in parsed]


def names(module, key):
    return re.findall(r'"([^"]*)"', table(module, key))


def number(module, key):
    match = re.search(r"^#define\s+" + key + r"\s+\(?([-\d.]+)", source(module), re.M)
    if not match:
        raise ValueError(f"Missing constant {module}.{key}")
    return float(match[1])


def radar_icons():
    registered = {int(icon) for icon, _ in rows("gps", "gMkIcons")}
    mapping, textures = {}, set()
    for icon, texture, key in MAP:
        if icon in mapping or texture.lower() in textures:
            raise ValueError(f"Duplicate radar sprite {icon}: {texture}")
        if icon not in registered:
            raise ValueError(f"Missing /mk icon {icon}: {texture}")
        textures.add(texture.lower())
        mapping[icon] = ART / (key + ".png")
    return mapping


def properties():
    # Same order and spatial exclusions as Houses_Init, Biz_Init and
    # CityProperties_Load. A repeated seed must not create a phantom storefront.
    houses = [(float(x), float(y), float(z), 31, "Дом") for x, y, z in re.findall(
        r"Houses_InsertDefault\(([-.\d]+),\s*([-.\d]+),\s*([-.\d]+),", source("houses"))]
    types = re.search(r"enum\s*\{\s*(BIZ_NONE[^{}]*)\}", source("business")).group(1)
    kinds = re.findall(r"^\s*(BIZ_\w+)", types, re.M)
    # The full map can distinguish clothing stores and workshops from other shops.
    icons = {"BIZ_CLOTHES": 45, "BIZ_STO": 27}
    for types, value in re.findall(r"case (BIZ_[\w, ]+): return (\d+);", source("districts")):
        for kind in types.split(","):
            icons[kind.strip()] = int(value)
    shops = [(float(x), float(y), float(z), icons.get(kind, 24), label)
             for label, kind, _, x, y, z in rows("business", "gBizDefaults")]
    sites = rows("city_properties", "gCityProperties")
    if len({row[0] for row in sites}) != len(sites):
        raise ValueError("Duplicate city property key")
    for is_house in (True, False):
        group, other = (houses, []) if is_house else (shops, houses)
        for key, label, kind, price, px, py, pz in sites:
            if is_house != (label == ""):
                continue
            x, y, z = float(px), float(py), float(pz)
            occupied = group + other if key.startswith("v2-") else group
            if any(abs(x-a) < 8 and abs(y-b) < 8 and abs(z-c) < 5 for a, b, c, *_ in occupied):
                continue
            if is_house:
                icon = 32 if int(price) >= 1200000 else 31
            else:
                icon = icons.get(kinds[int(kind)], 24)
            group.append((x, y, z, icon, label or ("Особняк" if icon == 32 else "Дом")))
    return houses, shops


def points():
    result = []
    totals = Counter()

    def add(group, x, y, icon, label):
        x, y = round(float(x), 3), round(float(y), 3)
        if not (-3000 <= x <= 3000 and -3000 <= y <= 3000 and label):
            raise ValueError(f"Invalid marker {group}: {label!r} ({x}, {y})")
        result.append([x, y, icon, label])
        totals[group] += 1

    houses, shops = properties()
    for title, group in (("houses", houses), ("businesses", shops)):
        for x, y, _, icon, label in group:
            add(title, x, y, icon, label)

    garages = re.findall(r"INSERT INTO garages \(type, x, y, z\) VALUES \((\d), ([-.\d]+), "
                         r"([-.\d]+), ([-.\d]+)\)", source("garage"))
    garages += [(kind, x, y, z) for _, kind, x, y, z in rows("garage", "gServiceSites")]
    busy = houses + shops
    services = []
    for kind, x, y, z in garages:
        x, y, z = float(x), float(y), float(z)
        if any(abs(x-a) < 12 and abs(y-b) < 12 and abs(z-c) < 5 for a, b, c in services):
            continue
        impound = kind in ("2", "GARAGE_IMPOUND")
        add("services", x, y, 27, "Штрафстоянка" if impound else "СТО")
        services.append((x, y, z))
    busy.extend(services)
    for i, (area, _, x, y, z, *_) in enumerate(rows("private_garages", "gPrivateBoxes"), 1):
        if not any(abs(float(x)-a) < 4 and abs(float(y)-b) < 4 and abs(float(z)-c) < 4
                   for a, b, c, *_ in busy):
            add("garages", x, y, 16, f"Гараж {i} • {area}")

    for module, locations, titles, icon in (("automarket", "gAutoSites", "gAutoSiteNames", 43),
                                            ("treasure", "gDigSites", "gDigNames", 46),
                                            ("city_properties", "yards", "names", 46)):
        # Only the treasure equipment counters and factory offices are public.
        sites, labels = rows(module, locations), names(module, titles)
        if len(sites) != len(labels):
            raise ValueError(f"Mismatched location names in {module}")
        for (x, y, _), label in zip(sites, labels):
            if module == "city_properties":
                add("factories", x, y, icon, "Завод • " + label)
            else:
                add(module, x, y, icon, label)

    for label, x, y in re.findall(r"INSERT INTO spawns\(name,x,y,z,a\) SELECT '([^']+)',"
                                  r"([-\d.]+),([-\d.]+),", source("city_properties")):
        add("spawns", x, y, 44, "Спавн • " + label)
    offset = number("doors", "Door_MarkerOffset")
    entrances = {}
    for label, x, y, _, angle, *inside, interior, world in rows("doors", "gDoors"):
        if (interior, world) != ("0", "0"):
            continue
        a = math.radians(float(angle))
        icon = {"Полиция": 30, "Общежитие": 15, "Банк": 52, "Автосалон": 55}[label.split()[0]]
        add("doors", float(x) + offset * math.sin(a), float(y) - offset * math.cos(a), icon, label)
        entrances[label] = result[-1][:2]
    for label, _, x, y, _, world, interior, *_ in rows("dealers", "gDealer"):
        if world == interior == "0":
            add("dealers", x, y, 21 if label == "Авиасалон" else 55, label)
    for module, key, icon, label in (("bank", "gAtmDefaults", 52, "Банкомат"),
                                     ("fuel", "gDefaultStations", 13, "АЗС")):
        for x, y, _ in rows(module, key):
            add(module, x, y, icon, label)

    # Seeded public organisations only. Never scrape player-created factions.
    for label, base, icon in zip(names("factions", "gFactionDefName")[1:],
                                 rows("factions", "gFactionDefBase")[1:],
                                 (30, 22, 62, 59, 58, 61, 40), strict=True):
        # A nearby entrance already identifies the same building (LSPD).
        if label in entrances and math.dist(entrances[label], tuple(map(float, base[4:6]))) < 4:
            continue
        add("factions", base[4], base[5], icon, label)
    regions = {"FTYPE_GOV": 8, "FTYPE_CIVIL": 23, "FTYPE_PRISON": 30, "FTYPE_FIRE": 11}
    for kind, label, x, y, *_ in rows("factions", "gRegionalBases"):
        add("factions", x, y, regions[kind], label)
    x, y = rows("prison_map", "gPrMapXY")[0]  # PM_GATE is the first outdoor point.
    add("prison", x, y, 30, "Тюрьма Бон-Каунти • КПП")

    # Public outdoor service counters from Place_Build. The clinic is already
    # represented by the hospital. Never publish task-only or hidden locations.
    place_icons = {"PL_BARN": 42, "PL_DUMP": 28, "PL_VAULT": 52, "PL_CHURCH": 8, "PL_LOTTERY": 25}
    place_names = dict(zip(names("places", "gPlaceKey"), names("places", "gPlaceName"), strict=True))
    for kind, _, x, y, *_ in rows("places", "gPlaceDefs"):
        if kind in place_icons:
            add("places", x, y, place_icons[kind], place_names[kind[3:].lower()])

    for prefix, module, icon, label in (("PASS_DESK", "docs", 8, "Паспортный стол"),
                                        ("LIC_SCHOOL", "config", 43, "Автошкола")):
        add("government", number(module, prefix + "_X"), number(module, prefix + "_Y"), icon, label)
    jobs = {"LOADER": 46, "PIZZA": 29, "TAXI": 12, "BUS": 44, "TRUCK": 11, "MECH": 47}
    for prefix, label in re.findall(r'Jobs_AddHQ\(JOB_\w+,\s*(\w+)_JOB_X,[^"]*"([^"]+)"', source("jobs")):
        add("jobs", number("jobs", prefix + "_JOB_X"), number("jobs", prefix + "_JOB_Y"),
            jobs[prefix], "Работа • " + label)
    for label, x, y, *_ in rows("jobs", "gMechDepots"):
        add("jobs", x, y, 47, label)
    for (x, y, _), (icon, label) in zip(rows("worklife", "gWlHQ"),
                                       ((38, "Рыбак"), (42, "Фермер"), (18, "Инкассатор"),
                                        (28, "Мусорщик")), strict=True):
        add("jobs", x, y, icon, "Работа • " + label)
    return result, totals


def export(out):
    data, totals = points()
    sprites = radar_icons()
    missing = {icon for _, _, icon, _ in data} - sprites.keys()
    if missing:
        raise ValueError(f"Missing Bastion radar icons: {sorted(missing)}")
    folder = out / "icons"
    folder.mkdir(parents=True, exist_ok=True)
    for icon, png in sprites.items():
        shutil.copyfile(png, folder / f"{icon}.png")
    shutil.copyfile(ART / "radar_centre.png", folder / "player.png")
    shutil.copyfile(ART / "radar_waypoint.png", folder / "waypoint.png")
    payload = json.dumps(data, ensure_ascii=False, separators=(",", ":"), allow_nan=False)
    (out / "map-markers.js").write_text("window.BastionMapPoints=" + payload + ";\n", encoding="utf-8")
    print(f"ESC: {len(data)} map points, {len(sprites)} icons. {dict(totals)}")


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--out", type=Path, required=True)
    export(cli.parse_args().out)

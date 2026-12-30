"""Choose an available iPhone and verify it against the actual Xcode scheme."""
import json
from pathlib import Path
import re
import subprocess
import time
import uuid

PROJECT = Path(__file__).resolve().parent


def eligible(report):
    result = set()
    for line in report.splitlines():
        if "Ineligible destinations" in line:
            break
        if not re.search(r"platform:\s*iOS Simulator\s*,", line) or "error:" in line:
            continue
        match = re.search(r"\bid:\s*([0-9a-fA-F-]{36})\s*[,}]", line)
        if match:
            result.add(match.group(1).upper())
    return result


def candidates(devices, requested=None, *, booted_only=False):
    choices = []
    for runtime, entries in devices.items():
        match = re.search(r"SimRuntime\.iOS-(\d+(?:-\d+)*)$", runtime)
        if not match:
            continue
        version = tuple(map(int, match[1].split("-")))
        for item in entries:
            if version < (16,) or not item.get("isAvailable"):
                continue
            if booted_only and item.get("state") != "Booted":
                continue
            model = item.get("deviceTypeIdentifier", "")
            if not (".iPhone-" in model if model else item["name"].startswith("iPhone")):
                continue
            uid = str(uuid.UUID(item["udid"])).upper()
            if requested and requested.upper() != uid:
                continue
            choices.append((item.get("state") == "Booted", version, uid))
    return [uid for _, _, uid in sorted(choices, reverse=True)]


def inventory():
    return json.loads(subprocess.check_output(
        ["xcrun", "simctl", "list", "devices", "available", "-j"], timeout=45))["devices"]


def destinations():
    return subprocess.check_output(
        ["xcodebuild", "-project", "Bastion.xcodeproj", "-scheme", "Bastion", "-showdestinations"],
        cwd=PROJECT, text=True, timeout=90)


def boot(uid):
    command = ["xcrun", "simctl", "bootstatus", uid]
    try:
        subprocess.run(command + ["-b"], check=True, timeout=420)
    except subprocess.TimeoutExpired:
        # The bootstatus client timed out. CoreSimulator can still be migrating
        # data on the same phone. Never accept Booted alone as readiness.
        if uid not in candidates(inventory(), uid, booted_only=True):
            raise
        print("Still waiting for the same iPhone to finish migration", uid, flush=True)
        subprocess.run(command, check=True, timeout=90)


def select(requested=None, devices=inventory, report=destinations, start=boot, sleep=time.sleep):
    # A cold CoreSimulator may expose only the generic placeholder. Boot one
    # iPhone to refresh discovery, then require a concrete Xcode destination.
    # Xcode can stall while CoreSimulator registers a freshly booted phone.
    # Share a single retry across discovery and post-boot verification.
    retry_available = True

    def discover(booted=None, previous=""):
        def probe():
            try:
                listing = report()
            except subprocess.TimeoutExpired:
                # A successful bootstatus and a fresh simctl inventory can
                # corroborate an exact scheme destination from the last probe.
                # Never infer scheme support from the generic placeholder.
                if booted is not None and booted in eligible(previous):
                    live = candidates(devices(), requested, booted_only=True)
                    if booted in live:
                        print("Xcode refresh timed out, confirmed booted destination", booted, flush=True)
                        return previous, live
                raise
            return listing, candidates(devices(), requested)

        nonlocal retry_available
        try:
            return probe()
        except subprocess.TimeoutExpired as exc:
            if not retry_available:
                raise
            retry_available = False
            print("Simulator discovery timed out, retrying:", exc, flush=True)
            sleep(5)
            return probe()

    tried = set()
    started = set()
    for attempt in range(3):
        listing, phones = discover()
        allowed = eligible(listing)
        for uid in phones:
            if uid in started and uid in allowed:
                return uid
        excluded = listing.partition("Ineligible destinations")[2].upper()
        untried = [uid for uid in phones if uid not in tried and uid not in excluded]
        ready = [uid for uid in untried if uid in allowed]
        if ready or untried:
            uid = (ready or untried)[0]
            tried.add(uid)
            print("Starting iPhone", uid, flush=True)
            try:
                start(uid)
            except (subprocess.CalledProcessError, subprocess.TimeoutExpired) as exc:
                print("Boot failed:", exc, flush=True)
            else:
                started.add(uid)
                for delay in (0, 5, 10):
                    if delay:
                        sleep(delay)
                    listing, current = discover(uid, listing)
                    if uid in eligible(listing) and uid in current:
                        return uid
        if attempt < 2:
            sleep(5)
    print(listing, flush=True)
    raise SystemExit("No booted iPhone confirmed by Xcode for Bastion")


if __name__ == "__main__":
    import os
    selected = select()
    print("Bastion simulator", selected)
    if "GITHUB_ENV" in os.environ:
        with open(os.environ["GITHUB_ENV"], "a", encoding="utf-8") as output:
            print("SIMULATOR_ID=" + selected, file=output)

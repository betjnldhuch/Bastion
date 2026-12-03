"""Select the distribution identity authorized by this App Store profile."""
from datetime import datetime, timezone
from hashlib import sha1
from pathlib import Path
import plistlib
import re
import sys


def settings(profile, identities):
    ent = profile["Entitlements"]
    team, = profile["TeamIdentifier"]
    prefix, = profile["ApplicationIdentifierPrefix"]
    uuid = profile["UUID"]
    appid = ent["application-identifier"]
    if (profile.get("ProvisionedDevices") or profile.get("ProvisionsAllDevices") or ent.get("get-task-allow")
            or "iOS" not in profile["Platform"] or not appid.startswith(prefix + ".")
            or profile["ExpirationDate"].replace(tzinfo=timezone.utc) <= datetime.now(timezone.utc)):
        raise ValueError("A valid iOS App Store distribution profile is required.")
    bundle = appid[len(prefix) + 1:]
    if not (re.fullmatch(r"[A-Z0-9]{10}", team) and re.fullmatch(r"[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+", bundle)
            and re.fullmatch(r"[0-9A-Fa-f]{8}(?:-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}", uuid)):
        raise ValueError("Invalid Team ID, explicit bundle ID or profile UUID.")
    available = {x.upper() for x in re.findall(r'^\s*\d+\) ([A-Fa-f0-9]{40}) "', identities, re.M)}
    for cert in profile["DeveloperCertificates"]:
        fingerprint = sha1(cert).hexdigest().upper()
        if fingerprint in available:
            return team, bundle, uuid, fingerprint
    raise ValueError("No matching signing identity for this provisioning profile.")


if __name__ == "__main__":
    folder = Path(sys.argv[1])
    profile = plistlib.loads((folder / "profile.plist").read_bytes())
    print(*settings(profile, (folder / "identities").read_text()))

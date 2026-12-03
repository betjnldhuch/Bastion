"""Check the signed device IPA and its embedded Apple provisioning profile."""
from datetime import datetime, timezone
from pathlib import Path
import plistlib
import sys


def load(path):
    with path.open("rb") as stream:
        return plistlib.load(stream)


def verify(work, method, team, bundle, build):
    info = load(work / "check/Payload/Bastion.app/Info.plist")
    profile = load(work / "profile.plist")
    signed = load(work / "entitlements.plist")
    expires = profile["ExpirationDate"].replace(tzinfo=timezone.utc)
    if info["CFBundleIdentifier"] != bundle or info["CFBundleVersion"] != build:
        raise ValueError("Идентификатор приложения или номер сборки отличается от запрошенного.")
    if expires <= datetime.now(timezone.utc) or team not in profile["TeamIdentifier"]:
        raise ValueError("Проверь срок действия профиля и Apple Team ID.")
    if signed.get("com.apple.developer.team-identifier") != team or signed.get("get-task-allow"):
        raise ValueError("Для раздачи требуется подпись Distribution выбранной команды.")
    app_id = signed.get("application-identifier")
    if not any(app_id == prefix + "." + bundle for prefix in profile["ApplicationIdentifierPrefix"]):
        raise ValueError("Подпись не соответствует идентификатору приложения.")
    allowed = profile["Entitlements"]["application-identifier"]
    if allowed != app_id and not (allowed.endswith("*") and app_id.startswith(allowed[:-1])):
        raise ValueError("Профиль не разрешает подписанный идентификатор.")
    devices = profile.get("ProvisionedDevices", [])
    if profile.get("ProvisionsAllDevices") or bool(devices) != (method == "release-testing"):
        raise ValueError("Тип профиля не соответствует выбранному способу установки.")


if __name__ == "__main__":
    verify(Path(sys.argv[1]), *sys.argv[2:])

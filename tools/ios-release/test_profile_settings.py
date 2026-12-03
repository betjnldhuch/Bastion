from datetime import datetime, timedelta
from hashlib import sha1
from pathlib import Path
import runpy
import unittest

settings = runpy.run_path(str(Path(__file__).with_name("profile-settings.py")))["settings"]


class ProfileSelectionTests(unittest.TestCase):
    def setUp(self):
        self.cert = b"fixture-certificate"
        self.key = sha1(self.cert).hexdigest().upper()
        self.available = f'  1) {self.key} "Apple Distribution"\n'
        self.profile = {"Platform": ["iOS"], "TeamIdentifier": ["B123456789"],
                        "ApplicationIdentifierPrefix": ["P123456789"],
                        "UUID": "11111111-2222-3333-4444-555555555555",
                        "ExpirationDate": datetime.now() + timedelta(days=1),
                        "Entitlements": {"application-identifier": "P123456789.online.bastion.launcher.ios"},
                        "DeveloperCertificates": [self.cert]}

    def test_selects_profile_certificate_and_explicit_app(self):
        team, bundle, _, key = settings(self.profile, self.available)
        self.assertEqual((team, bundle, key), ("B123456789", "online.bastion.launcher.ios", self.key))

    def test_rejects_mismatched_certificate(self):
        with self.assertRaises(ValueError):
            settings(self.profile, "")

    def test_rejects_device_profile(self):
        with self.assertRaises(ValueError):
            settings(dict(self.profile, ProvisionedDevices=["device"]), self.available)

    def test_rejects_expired_profile(self):
        with self.assertRaises(ValueError):
            settings(dict(self.profile, ExpirationDate=datetime.now() - timedelta(days=1)), self.available)

    def test_rejects_wildcard(self):
        self.profile["Entitlements"]["application-identifier"] = "P123456789.*"
        with self.assertRaises(ValueError):
            settings(self.profile, self.available)

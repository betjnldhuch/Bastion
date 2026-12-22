"""Run with python3 -m unittest test_bastion_simulator in mobile/ios."""
import subprocess
import unittest
from unittest.mock import Mock, call, patch

from bastion_simulator import boot, select

UID = "FC92AAC6-F6AE-49E3-AB82-1D3B204CA720"
OTHER = "F192AAC6-F6AE-49E3-AB82-1D3B204CA720"
PHONE = f"{{ platform:iOS Simulator, id:{UID}, name:iPhone 16 }}"
GENERIC = "{ platform:iOS Simulator, id:placeholder }"


def inventory(uid=UID, state="Booted", available=True):
    return {"com.apple.CoreSimulator.SimRuntime.iOS-26-0": [
        {"udid": uid, "name": "iPhone 16", "state": state, "isAvailable": available}
    ]}


def timeout():
    return subprocess.TimeoutExpired(["xcodebuild", "-showdestinations"], 90)


class SelectionTests(unittest.TestCase):
    def test_exact_booted_destination_survives_refresh_timeout(self):
        report = Mock(side_effect=[PHONE, timeout()])
        start = Mock()
        devices = Mock(side_effect=[inventory(state="Shutdown"), inventory()])
        self.assertEqual(select(UID.lower(), devices, report, start, Mock()), UID)
        start.assert_called_once_with(UID)
        self.assertEqual(devices.call_count, 2)

    def test_unconfirmed_phone_never_substituted(self):
        for result in (inventory(OTHER), inventory(state="Shutdown"), inventory(available=False)):
            with self.subTest(result=result), self.assertRaises(subprocess.TimeoutExpired):
                select(devices=Mock(side_effect=[inventory(), result, result]),
                       report=Mock(side_effect=[PHONE, timeout(), timeout()]), start=Mock(), sleep=Mock())

    def test_placeholder_requires_concrete_scheme_confirmation(self):
        with self.assertRaises(subprocess.TimeoutExpired):
            select(devices=inventory, report=Mock(side_effect=[GENERIC, timeout(), timeout()]),
                   start=Mock(), sleep=Mock())

    def test_new_listing_revokes_old_confirmation(self):
        revoked = GENERIC + "\nIneligible destinations\n" + PHONE
        with self.assertRaises(subprocess.TimeoutExpired):
            select(devices=inventory, report=Mock(side_effect=[PHONE, revoked, timeout(), timeout()]),
                   start=Mock(), sleep=Mock())

    def test_discovery_recovers_after_cold_start(self):
        report = Mock(side_effect=[timeout(), GENERIC, PHONE])
        self.assertEqual(select(devices=inventory, report=report, start=Mock(), sleep=Mock()), UID)

    def test_failed_boot_cannot_be_confirmed_by_inventory(self):
        with self.assertRaises(SystemExit):
            select(devices=inventory, report=lambda: PHONE, start=Mock(side_effect=timeout()), sleep=Mock())

    def test_inventory_timeout_does_not_reuse_previous_listing(self):
        devices = Mock(side_effect=[inventory(), timeout(), inventory()])
        report = Mock(side_effect=[PHONE, PHONE, PHONE])
        self.assertEqual(select(devices=devices, report=report, start=Mock(), sleep=Mock()), UID)
        self.assertEqual(report.call_count, 3)


class BootTests(unittest.TestCase):
    @patch("bastion_simulator.inventory", return_value=inventory())
    @patch("bastion_simulator.subprocess.run")
    def test_slow_migration_waits_on_same_device(self, run, devices):
        run.side_effect = [timeout(), None]
        boot(UID)
        command = ["xcrun", "simctl", "bootstatus", UID]
        self.assertEqual(run.call_args_list, [
            call(command + ["-b"], check=True, timeout=420),
            call(command, check=True, timeout=90)])
        devices.assert_called_once_with()

    @patch("bastion_simulator.inventory")
    @patch("bastion_simulator.subprocess.run", side_effect=timeout())
    def test_missing_or_shutdown_phone_is_not_restarted(self, run, devices):
        for state in (inventory(OTHER), inventory(state="Shutdown"), inventory(available=False)):
            run.reset_mock()
            devices.return_value = state
            with self.assertRaises(subprocess.TimeoutExpired):
                boot(UID)
            self.assertEqual(run.call_count, 1)

    @patch("bastion_simulator.inventory", return_value=inventory())
    @patch("bastion_simulator.subprocess.run", side_effect=timeout())
    def test_migration_must_finish(self, run, devices):
        with self.assertRaises(subprocess.TimeoutExpired):
            boot(UID)
        self.assertEqual(run.call_count, 2)

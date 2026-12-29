from pathlib import Path
import plistlib
import unittest


ROOT = Path(__file__).resolve().parents[1]


class IOSAppShellTests(unittest.TestCase):
    def test_app_bundle_declares_files_and_controller_support(self):
        with (ROOT / "ios/App/Info.plist").open("rb") as file:
            info = plistlib.load(file)
        self.assertEqual(info["CFBundleIdentifier"], "dev.horizon.ios")
        self.assertTrue(info["UIFileSharingEnabled"])
        self.assertTrue(info["LSSupportsOpeningDocumentsInPlace"])
        self.assertTrue(info["UIApplicationSupportsIndirectInputEvents"])
        self.assertIn(2, info["UIDeviceFamily"])

    def test_swift_host_uses_the_existing_rust_entry_points(self):
        source = (ROOT / "ios/App/HorizonApp.swift").read_text()
        rust = (ROOT / "ios/rust/horizon-ios/src/lib.rs").read_text()
        for symbol in (
            "horizon_ios_run",
            "horizon_ios_pad_connected",
            "horizon_ios_pad_disconnected",
            "horizon_ios_pad_state",
        ):
            self.assertIn(f'"{symbol}"', source)
            self.assertIn(f"fn {symbol}", rust)

    def test_controller_bit_mapping_contract_is_documented(self):
        source = (ROOT / "ios/App/HorizonApp.swift").read_text()
        self.assertIn("south, east, west, north, LB, RB, LT, RT", source)
        self.assertIn("UInt32(1) << UInt32(entry.offset)", source)

    def test_build_script_builds_the_real_ios_library(self):
        script = (ROOT / "ios/App/build.sh").read_text()
        self.assertIn("-p horizon-ios", script)
        self.assertIn("aarch64-apple-ios-sim", script)
        self.assertIn("aarch64-apple-ios", script)


if __name__ == "__main__":
    unittest.main()

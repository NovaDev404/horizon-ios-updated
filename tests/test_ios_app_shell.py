from pathlib import Path
import plistlib
import unittest


ROOT = Path(__file__).resolve().parents[1]


class IOSAppShellTests(unittest.TestCase):
    def test_app_bundle_declares_files_and_controller_support(self):
        with (ROOT / "ios/App/Info.plist").open("rb") as file:
            info = plistlib.load(file)
        self.assertEqual(info["CFBundleIdentifier"], "dev.novadev.horizon.ios")
        self.assertTrue(info["UIFileSharingEnabled"])
        self.assertTrue(info["LSSupportsOpeningDocumentsInPlace"])
        self.assertTrue(info["UIApplicationSupportsIndirectInputEvents"])
        self.assertIn(2, info["UIDeviceFamily"])
        self.assertIn("HorizonMSAClientID", info)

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

    def test_session_file_uses_game_contract_without_cli_tokens(self):
        source = (ROOT / "ios/App/LaunchSession.swift").read_text()
        app = (ROOT / "ios/App/HorizonApp.swift").read_text()
        for field in ("name", "uuid", "access_token", "user_type"):
            self.assertIn(field, source)
        self.assertIn('"--session-file"', app)
        self.assertNotIn('"--accessToken"', app)
        self.assertIn("O_EXCL", source)
        self.assertIn("mode_t(0o600)", source)
        self.assertIn("addingTimeInterval(-120)", source)

    def test_account_tokens_are_not_hardcoded_or_stored_in_preferences(self):
        auth = (ROOT / "ios/App/MicrosoftAuth.swift").read_text()
        store = (ROOT / "ios/App/AccountStore.swift").read_text()
        self.assertIn("HorizonMSAClientID", auth)
        self.assertNotIn("c36a9fb6-4f2a-41ff-90bd-ae7cc92031eb", auth)
        self.assertIn("SecItemAdd", store)
        self.assertNotIn("minecraftToken", store.split("private func saveAccounts")[1])

    def test_resource_import_is_staged_and_checks_symlinks(self):
        source = (ROOT / "ios/App/PreparedResources.swift").read_text()
        self.assertIn(".resources-importing", source)
        self.assertIn("rejectSymbolicLinks", source)
        self.assertIn("horizon-resources.json", source)

    def test_build_script_builds_all_ios_sources(self):
        script = (ROOT / "ios/App/build.sh").read_text()
        self.assertIn("-p horizon-ios", script)
        self.assertIn("aarch64-apple-ios-sim", script)
        self.assertIn("aarch64-apple-ios", script)
        self.assertIn("HORIZON_MSA_CLIENT_ID", script)
        self.assertIn("MicrosoftAuth.swift", script)


if __name__ == "__main__":
    unittest.main()

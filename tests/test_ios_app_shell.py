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
        self.assertIn("HorizonMinecraftVersion", info)
        self.assertEqual(info["CFBundleIconName"], "AppIcon")

    def test_swift_host_uses_the_existing_rust_entry_points(self):
        source = (ROOT / "ios/App/HorizonApp.swift").read_text()
        rust = (ROOT / "ios/rust/horizon-ios/src/lib.rs").read_text()
        for symbol in (
            "horizon_ios_run", "horizon_ios_pad_connected",
            "horizon_ios_pad_disconnected", "horizon_ios_pad_state",
        ):
            self.assertIn(f'"{symbol}"', source)
            self.assertIn(f"fn {symbol}", rust)

    def test_controller_bit_mapping_contract_is_documented(self):
        source = (ROOT / "ios/App/HorizonApp.swift").read_text()
        self.assertIn("south, east, west, north, LB, RB, LT, RT", source)
        self.assertIn("UInt32(1) << UInt32(item.offset)", source)

    def test_session_file_uses_game_contract_without_cli_tokens(self):
        source = (ROOT / "ios/App/LaunchSession.swift").read_text()
        app = (ROOT / "ios/App/HorizonApp.swift").read_text()
        for field in ("name", "uuid", "access_token", "user_type", "xuid"):
            self.assertIn(field, source)
        self.assertIn('"--session-file"', app)
        self.assertNotIn('"--accessToken"', app)
        self.assertIn("O_EXCL", source)
        self.assertIn("mode_t(0o600)", source)
        self.assertIn("addingTimeInterval(-120)", source)

    def test_account_tokens_are_kept_in_the_keychain(self):
        auth = (ROOT / "ios/App/MicrosoftAuth.swift").read_text()
        store = (ROOT / "ios/App/AccountStore.swift").read_text()
        self.assertIn("HorizonMSAClientID", auth)
        self.assertNotIn("c36a9fb6-4f2a-41ff-90bd-ae7cc92031eb", auth)
        self.assertIn("SecItemAdd", store)
        self.assertIn("SecItemUpdate", store)
        self.assertIn("dev.novadev.horizon.ios.microsoft", store)

    def test_resources_follow_the_current_engine_startup_gate(self):
        source = (ROOT / "ios/App/PreparedResources.swift").read_text()
        self.assertIn('"horizon-resources.json"', source)
        self.assertIn('"worldgen/block_flags.json"', source)
        self.assertIn("expectedSchema = 7", source)
        self.assertIn("expectedOutputVersion = 6", source)
        self.assertIn("horizon-report-damaged", source)
        self.assertIn("isWholeJSON", source)
        self.assertIn(".resources-importing", source)
        self.assertIn("rejectSymbolicLinks", source)

    def test_modrinth_uses_the_builds_current_game_version(self):
        source = (ROOT / "ios/App/Modrinth.swift").read_text()
        script = (ROOT / "ios/App/build.sh").read_text()
        self.assertIn("HorizonMinecraftVersion", source)
        self.assertIn("crates/horizon-core/src/version.rs", script)
        self.assertNotIn('static let gameVersion = "26.3"', source)

    def test_diagnostics_export_redacts_logs_and_avoids_old_bridge(self):
        source = (ROOT / "ios/App/Diagnostics.swift").read_text()
        self.assertIn("redactExport", source)
        self.assertIn("gameFolder: URL.documentsDirectory", source)
        self.assertNotIn('Bridge.send("diagnostic-log-home")', source)

    def test_world_and_server_launch_arguments_are_validated(self):
        source = (ROOT / "ios/App/HorizonApp.swift").read_text()
        options = (ROOT / "ios/App/LauncherOptions.swift").read_text()
        self.assertIn('"--world"', source)
        self.assertIn('"--server"', source)
        self.assertIn('"--name"', source)
        self.assertIn('else {\n                    guard let name = OfflineName.validated(offlinePlayerName)', source)
        self.assertIn("enum OfflineName", options)
        self.assertIn("enum WorldName", options)
        self.assertIn("enum ServerAddress", options)
        self.assertIn("1...65535", options)

    def test_game_audio_session_handles_interruptions(self):
        source = (ROOT / "ios/App/GameAudio.swift").read_text()
        app = (ROOT / "ios/App/HorizonApp.swift").read_text()
        script = (ROOT / "ios/App/build.sh").read_text()
        self.assertIn("AVAudioSession.sharedInstance()", source)
        self.assertIn("didBecomeActiveNotification", source)
        self.assertIn("applyWithRetry", source)
        self.assertIn("GameAudio.shared.start()", app)
        self.assertIn("GameAudio.swift", script)
        self.assertIn("-framework AVFoundation", script)

    def test_gallery_uses_the_current_game_screenshot_folder(self):
        source = (ROOT / "ios/App/Gallery.swift").read_text()
        app = (ROOT / "ios/App/HorizonApp.swift").read_text()
        self.assertIn('appending(path: "screenshots"', source)
        self.assertIn("O_NOFOLLOW", source)
        self.assertIn("func thumbnail(maxPixelSize:", source)
        self.assertIn("copyForSharing", source)
        launcher_ui = (ROOT / "ios/App/LauncherUI.swift").read_text()
        self.assertIn("GalleryPanel()", launcher_ui)
        self.assertIn("func remove()", source)

    def test_release_and_changelog_views_use_destination_repository(self):
        changelog = (ROOT / "ios/App/Changelog.swift").read_text()
        releases = (ROOT / "ios/App/ReleaseNotes.swift").read_text()
        build = (ROOT / "ios/App/build.sh").read_text()
        self.assertIn("NovaDev404/horizon-ios-updated", changelog)
        self.assertIn("NovaDev404/horizon-ios-updated", releases)
        self.assertNotIn("Kelly-Inc/horizon-ios", changelog + releases)
        self.assertIn("ReleaseNotesPanel()", (ROOT / "ios/App/Diagnostics.swift").read_text())
        self.assertIn("Changelog.swift", build)
        self.assertIn("ReleaseNotes.swift", build)

    def test_unsigned_ipa_build_and_ci_artifact_are_primary(self):
        script = (ROOT / "ios/App/build.sh").read_text()
        workflow = (ROOT / ".github/workflows/ios.yml").read_text()
        self.assertIn("device|ipa)", script)
        self.assertIn('mode=${1:-simulator}', script)
        self.assertIn('if [ "$mode" = ipa ]; then', script)
        self.assertIn('target/ios-ipa/Horizon.ipa', script)
        self.assertIn('zip -qry ../Horizon.ipa Payload', script)
        self.assertIn('[ "$mode" = device ] && [ -n "${IOS_SIGNING_IDENTITY:-}" ]', script)
        self.assertIn("Unsigned iOS device IPA (arm64)", workflow)
        self.assertIn("run: sh ios/App/build.sh ipa", workflow)
        self.assertIn("Horizon-iOS-Unsigned-IPA", workflow)
        self.assertLess(workflow.index("unsigned-ipa:"), workflow.index("simulator:"))

    def test_modrinth_unavailable_view_uses_ios17_builder(self):
        source = (ROOT / "ios/App/AddonsView.swift").read_text()
        self.assertIn("ContentUnavailableView {", source)
        self.assertIn("} description: {", source)
        self.assertIn("} actions: {", source)

    def test_launcher_unavailable_view_and_search_phase_are_swiftui_compatible(self):
        source = (ROOT / "ios/App/LauncherUI.swift").read_text()
        self.assertIn('ContentUnavailableView {', source)
        self.assertIn('} description: {', source)
        self.assertIn('} actions: {', source)
        self.assertIn('case .idle:', source)
        self.assertIn('case .loading where hits.isEmpty:', source)
        self.assertNotIn('case .idle, .loading where hits.isEmpty:', source)

    def test_launcher_uses_kelly_navigation_structure(self):
        app = (ROOT / "ios/App/HorizonApp.swift").read_text()
        ui = (ROOT / "ios/App/LauncherUI.swift").read_text()
        self.assertNotIn("horizontalSizeClass == .regular", app)
        self.assertNotIn("NavigationSplitView", app)
        self.assertIn("TabView(selection: $tab)", app)
        self.assertIn('Image("LauncherHero")', ui)
        self.assertIn("KellyBlurredHero()", ui)
        self.assertIn(".blur(radius: 28, opaque: true)", ui)
        self.assertIn("LinearGradient(", ui)
        self.assertNotIn('Image(systemName: "cube.transparent")', ui)
        hero_catalog = ROOT / "ios/App/Assets.xcassets/LauncherHero.imageset/Contents.json"
        self.assertTrue(hero_catalog.is_file())
        self.assertTrue((hero_catalog.parent / "hero.jpg").stat().st_size > 100_000)
        icon_catalog = ROOT / "ios/App/Assets.xcassets/AppIcon.appiconset/Contents.json"
        import json
        icon_data = json.loads(icon_catalog.read_text())
        for image in icon_data["images"]:
            self.assertTrue((icon_catalog.parent / image["filename"]).is_file(), image["filename"])
        for tab in ("LauncherMainTab.play", "LauncherMainTab.addons",
                    "LauncherMainTab.settings", "LauncherMainTab.search"):
            self.assertIn(tab, app)
        for view in ("LauncherPlayScreen", "LauncherAccountsScreen",
                     "LauncherSettingsScreen", "LauncherSearchScreen"):
            self.assertIn(view, app)
        self.assertIn("LauncherPlayerHead", ui)
        self.assertIn("AddonDetailView", (ROOT / "ios/App/AddonsView.swift").read_text())
        self.assertIn('Text("Minecraft \\(version)")', ui)
        self.assertIn("VStack(spacing: 28)", ui)
        self.assertNotIn("Import Prepared Folder", app)
        self.assertNotIn(".fileImporter(", app)
        self.assertNotIn("showingResourcePicker", app)

    def test_build_script_compiles_all_app_sources(self):
        script = (ROOT / "ios/App/build.sh").read_text()
        self.assertIn("cargo build --profile fast -p horizon-ios", script)
        self.assertNotIn("--locked", script)
        self.assertIn("aarch64-apple-ios-sim", script)
        self.assertIn("aarch64-apple-ios", script)
        self.assertIn("HORIZON_MSA_CLIENT_ID", script)
        for filename in (
            "MicrosoftAuth.swift", "LaunchSession.swift", "PreparedResources.swift",
            "Modrinth.swift", "AddonStore.swift", "AddonsView.swift", "Diagnostics.swift",
            "LauncherOptions.swift", "Changelog.swift", "ReleaseNotes.swift", "Gallery.swift", "LauncherUI.swift", "ResourceInstaller.swift",
        ):
            self.assertIn(filename, script)
    
    def test_resource_installer_uses_the_pinned_manifest_and_official_mojang_files(self):
        installer = (ROOT / "ios/App/ResourceInstaller.swift").read_text()
        app = (ROOT / "ios/App/HorizonApp.swift").read_text()
        rust = (ROOT / "ios/rust/horizon-ios/src/lib.rs").read_text()
        cargo = (ROOT / "ios/rust/horizon-ios/Cargo.toml").read_text()
        self.assertIn("https://sideloading.net/downloads/horizon/", installer)
        self.assertIn('root["horizon_output_version"]', installer)
        self.assertIn('root["facts_schema"]', installer)
        self.assertIn('archive["sha256"]', installer)
        self.assertIn('clientJar["sha1"]', installer)
        self.assertIn('assetIndex["sha1"]', installer)
        self.assertIn("https://piston-meta.mojang.com/mc/game/version_manifest_v2.json", installer)
        self.assertIn("piston-data.mojang.com", installer)
        self.assertIn("https://resources.download.minecraft.net/", installer)
        self.assertIn("CC_SHA1", installer)
        self.assertIn("SHA256", installer)
        self.assertIn('downloads["client"]', installer)
        self.assertIn("assetIndex", installer)
        self.assertIn('forHTTPHeaderField: "Range"', installer)
        self.assertIn("horizon_ios_assemble_resources", installer)
        self.assertIn("horizon_prepare::facts::assemble", rust)
        self.assertIn("horizon_prepare::sounds_from_index", rust)
        self.assertIn('horizon-prepare = { path = "../../../crates/horizon-prepare"', cargo)
        self.assertIn("if !resourcesReady { startResourceInstall() }", app)
        self.assertIn("ResourceInstaller.install", app)

    def test_resource_installer_is_compiled_and_uses_the_mojang_asset_host(self):
        script = (ROOT / "ios/App/build.sh").read_text()
        installer = (ROOT / "ios/App/ResourceInstaller.swift").read_text()
        self.assertIn("ios/App/ResourceInstaller.swift", script)
        self.assertIn("resources.download.minecraft.net", installer)
        self.assertNotIn("https://minecraft.net/", installer)
        sources = script.split("swiftc", 1)[1]
        self.assertIn("ResourceInstaller.swift", sources)


if __name__ == "__main__":
    unittest.main()

# Native iOS app

The production app embeds the current Horizon iOS game framework. The launcher UI
follows the structure and interaction style of
[Kelly-Inc/horizon-ios](https://github.com/Kelly-Inc/horizon-ios): Play, Add-ons,
Settings and Search; a large Play hero; the Minecraft account button and skin head;
device details; searchable Modrinth browsing; project details; and a separate
installed add-ons page.

This is a UI and workflow port, not a copy of the old game runtime. The iOS host,
touch input, GameController bridge, audio session, game launch and resource
validation remain aligned with the current Horizon engine.

## Build

On a Mac with Xcode and the Rust iOS targets installed:

    ios/App/build.sh simulator
    ios/App/build.sh device
    ios/App/build.sh ipa

The Play hero uses Kelly-Inc's original `hero.jpg` artwork. iPad uses the
original launcher's split navigation rail/detail layout; iPhone keeps the
bottom-tab layout. The AppIcon asset catalogue is the same icon artwork as
Kelly-Inc's source and is compiled into `Assets.car` by `actool`.

The app bundle is written to `target/ios-app/<mode>/Horizon.app`. The simulator
build uses an ad-hoc signature. The `device` mode builds an app bundle and only
signs it when `IOS_SIGNING_IDENTITY` is explicitly set. The `ipa` mode always
builds for physical arm64 devices, skips signing and provisioning, and packages
`target/ios-ipa/Horizon.ipa` with the required `Payload/Horizon.app` layout.
GitHub Actions uploads this unsigned IPA as the primary build artifact; the
Simulator job is a separate secondary check.

Set `HORIZON_MSA_CLIENT_ID` in the environment to enable Microsoft sign-in. This
must be a public-client app registration owned by this fork, with the required
Minecraft API approval. Kelly-Inc's client ID is deliberately not reused.
Without this setting, offline single-player and LAN remain available.

## Launcher behaviour

- The launcher uses the Kelly-Inc four-tab structure: Play, Add-ons, Settings
  and Search. The Play screen has the hero, account/skin control, Play action and
  device/game details. Add-ons has searchable project browsing, detail pages,
  downloads, progress, cancellation and an installed list.
- Microsoft device-code sign-in, account selection and Keychain-backed credentials
  are implemented in `AccountStore.swift` and `MicrosoftAuth.swift`.
- On Play, the selected Minecraft access token is written to a fresh, random,
  0600-permission session file in Application Support. The game receives only
  `--session-file PATH`; it reads and deletes the file. Expired leftovers are
  removed after the engine's two-minute acceptance window.
- Game resources are installed by importing a prepared resource folder through
  Files. The import checks the current engine's manifest and registry reports,
  validates readable top-level JSON reports, rejects symbolic links, stages the
  copy and only replaces the previous folder after validation. Horizon performs
  its own full output-version and schema validation at startup.
- The older Kelly-Inc encrypted asset downloader is not copied as-is: it is
  pinned to Minecraft 26.3 and prepared-resource output version 5, whereas this
  branch runs Minecraft 26.4.1 and expects output version 6. Reusing it would
  install incompatible game data. A matching 26.4.1 download source and installer
  still need to be integrated before the Play screen can offer the same one-tap
  prepared-data download.
- Touch input remains in the current renderer. Apple GameController callbacks
  are forwarded to the existing `horizon_ios_pad_*` C API. The app also activates
  a serialized AVAudioSession with mix-with-others and interruption/resumption
  handling.
- Modrinth browsing and installation cover resource packs, shaders, data packs
  and supported mod data. Downloads are accepted only from Modrinth CDN and
  checked against the final redirect host, advertised size and SHA-512. The
  current Minecraft version is read from `crates/horizon-core/src/version.rs`
  at build time.
- Worlds, servers and screenshots remain available from Settings. The current
  `--world`, `--server`, `--name` and `--session-file` launch contracts are
  used directly; world and server selections are mutually exclusive.
- Settings retains offline player-name configuration, redacted diagnostic export,
  release notes and the What's New feed. Release checks link to GitHub releases;
  they do not silently install an IPA.

## Compatibility boundary

The old launcher's overlay bridge expects a game-loop queue and a return-to-launcher
lifecycle that the current Horizon event loop no longer has. The app therefore
starts the current game through `horizon_ios_run` and does not copy the old
`horizon_launcher_present` bridge unchanged. Live in-game option controls and
return-to-launcher behaviour need a new API designed for the current engine.

The unsigned IPA build is implemented, but simulator and physical-device launch,
resource installation and account sign-in still need end-to-end verification on
Apple hardware.

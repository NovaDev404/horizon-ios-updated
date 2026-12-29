# Native iOS app

The production app target embeds the current Horizon 26.4 `horizon-ios` dynamic
library. It uses the existing UIKit/winit game host, touch implementation and Rust
controller state instead of copying those components from the older fork.

## Build

On a Mac with Xcode and the Rust iOS targets installed:

    ios/App/build.sh simulator
    ios/App/build.sh device
    ios/App/build.sh ipa

The app bundle is written to `target/ios-app/<mode>/Horizon.app`. The simulator
build uses an ad-hoc signature. The `device` mode builds an app bundle and only
signs it when `IOS_SIGNING_IDENTITY` is explicitly set. The `ipa` mode always
builds for physical arm64 devices, skips signing and provisioning, and packages
`target/ios-ipa/Horizon.ipa` with the required `Payload/Horizon.app` layout.
GitHub Actions uploads this unsigned IPA as the primary build artifact; the
Simulator job is a separate secondary check.

Set `HORIZON_MSA_CLIENT_ID` in the environment when building to enable Microsoft
sign-in. This must be an Azure public-client app registration owned by this fork,
with Mojang's Minecraft API approval. The old fork's app ID is deliberately not
reused. Without this variable, the account UI explains that Microsoft sign-in is
not configured; offline single-player and LAN remain available.

## Launcher behaviour

- Microsoft device-code sign-in, account selection and Keychain-backed credentials
  are implemented in `AccountStore.swift` and `MicrosoftAuth.swift`.
- On Play, the selected Minecraft access token is written to a fresh, random,
  0600-permission session file in Application Support. The game receives only
  `--session-file PATH`; it reads and deletes the file. Expired leftovers are
  removed after the engine's two-minute acceptance window.
- Prepared resources can be imported from a directory selected through Files.
  The import checks the manifest, registry report and readable top-level JSON
  reports required by the current engine, rejects symbolic links, stages the copy
  and only replaces the previous folder after validation. The engine still
  performs full output-version and schema validation.
- Touch input remains in the current renderer. Apple GameController callbacks
  are forwarded to the existing `horizon_ios_pad_*` C API. The app also activates
  a serialized AVAudioSession with mix-with-others and interruption/resumption handling.
- Modrinth browsing and installation cover resource packs, shaders, data packs and
  supported mod data. Downloads are accepted only from Modrinth CDN and checked
  against the final redirect host, advertised size and SHA-512. The current
  Minecraft version is read from `crates/horizon-core/src/version.rs` at build time.
- Worlds lists saved worlds and lets you select or name a world to create. Gallery
  reads screenshots saved by the current game from Documents/screenshots, with
  thumbnail/full-size viewing, sharing and safe delete.
- Servers stores a target host/port and joins it on Play. The target's `--world`,
  `--server` and `--name` arguments are used directly; world and server selections
  are mutually exclusive.
- Settings includes the offline player name, redacted diagnostic export, GitHub release
  notes and a cached "What's New" feed from this repository's main branch. The offline
  name is passed for all offline launches, not just multiplayer joins.
  Release checks link to GitHub releases; they do not silently install an IPA.

## Not yet ported

This is a working first app-and-game launch path, but it is not yet feature-complete
against the older launcher. Live in-game controls/options and runtime status, richer add-on details/update
management, automatic IPA update
installation, full iPad navigation, source app icons and the final IPA/release pipeline still need
to be migrated and tested.

The older overlay bridge cannot be copied directly: it expects a game-loop queue
and a return-to-launcher lifecycle that the Horizon 26.4 event loop no longer has.
See `docs/ios/porting-26.4.md` for the compatibility decisions and remaining work.

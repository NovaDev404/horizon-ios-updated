# iOS feature port: Horizon 26.4

This document tracks the migration from Kelly-Inc/horizon-ios to the current
NovaDev404/horizon-ios-updated tree. The current Horizon engine is retained as the
base; the older tree is a feature reference, not a replacement branch.

## Compatibility inventory

| Feature area | Current 26.4 tree | Port status |
|---|---|---|
| UIKit / winit app lifecycle | ios/rust/winit, ios/rust/horizon-ios, ios/sim | Existing implementation retained |
| Rust engine entry point | horizon_ios_run in ios/rust/horizon-ios | Existing implementation retained |
| Touch controls | current renderer and game/interface/touch_input.rs | Existing implementation retained; do not replace with older input path |
| Apple controller state | horizon_ios_pad_* C exports and Rust gamepad platform state | Connected to GameController framework in ios/App |
| Audio session | source GameAudio manager | Serial AVAudioSession manager with interruption/resumption handling ported |
| Native app bundle and Play screen | Kelly-Inc native launcher | Four-tab Play / Add-ons / Settings / Search navigation, Play hero, account/skin control and device details adapted to the current engine |
| Microsoft device-code sign-in | source app's Microsoft → Xbox → Minecraft flow | Ported to Swift; client ID is a fork-owned build setting |
| Account catalog and secrets | source app AccountStore and Keychain storage | Ported; tokens stay in Keychain |
| Account handover | Horizon 26.4 --session-file contract | Ported; random 0600 session file, no token in argv |
| Prepared game resources | current engine requires prepared resource tables | Current-engine folder import with staged copy and validation; the old one-tap encrypted downloader is not reused because it targets 26.3/output version 5, not 26.4.1/output version 6 |
| Add-on discovery and installation | Kelly-Inc Modrinth screens | Searchable browse, project detail, install/progress/retry and installed-addons list, using the current Modrinth downloader |
| Native logs and diagnostics export | source app Diagnostics | Redacted game-log export added; does not depend on old bridge |
| Saved worlds | source app Worlds | Current `--world` launch option used; world selector and safe create-name flow added |
| Multiplayer servers | source app Servers | Current `--server` launch option used; address validation and offline `--name` support added |
| Screenshot gallery | source app Gallery | Reads current game Documents/screenshots; thumbnail/view/share/delete UI added |
| Native launcher ↔ game command bridge | old source queue is integrated into older game loop | Requires a new 26.4 adapter; old runtime module is incompatible |
| App icon | source AppIcon asset catalog | iPhone/iPad icon asset catalog ported and compiled by actool |
| CI / release packaging | source has a dedicated iOS workflow | Unsigned arm64 device IPA packaging and artifact upload added; Simulator build retained as secondary check |

## Integration decisions

1. Keep the current 26.4 horizon-ios crate. It is a real game host (cdylib + rlib),
   not the old source's small probe library. Do not copy the old crates/horizon-ios
   crate over it.
2. Keep the target's ios/rust/winit fork and its iOS view controller/input work.
   The target already supports orientation changes, indirect pointer input,
   UIKit lifecycle and a platform window.
3. Keep the target's touch controls and Rust gamepad::platform implementation.
   The source's old pad implementation uses a different controller crate; the new
   app forwards Apple GameController state through the target's C API.
4. Do not copy the source crates/horizon-client/src/game/runtime/launcher.rs unchanged.
   It expects the old Loading/Game state, quit_to_launcher lifecycle flag and a
   horizon_ios_launcher request queue. Those integration points do not exist in the
   current 26.4 game loop. The current iOS entry point starts the game on the app's
   main thread, and winit owns that loop.
5. The app is now app-owned before Play. It prepares account sessions and resource
   files first, then calls the current game entry point once. A session token is
   written to a random file with mode 0600 under Application Support, passed only
   by --session-file path, and consumed by the game. It is not placed on argv.
6. Microsoft sign-in requires a client ID belonging to this fork and Mojang approval.
   The old source's Microsoft client ID is not reused. Build with
   HORIZON_MSA_CLIENT_ID to enable sign-in; otherwise offline play remains available.
7. The resource importer follows the current engine startup gate: a valid manifest,
   readable registry report, no empty top-level JSON reports, and a commands report
   when the damage marker exists. It copies into a staging folder and rejects
   symlinks. Horizon itself remains authoritative for output-version and full integrity validation.
8. Diagnostics export reads the current game log directory passed by the app,
   shares a read lock with the game's log rotation and applies the source redaction
   rules before exporting. It does not use the removed old launcher command queue.

## Remaining work

- Provide a version-6 / Minecraft-26.4.1 prepared-resource download source and port the old install experience onto it. Do not use the 26.3 encrypted file list or output-version-5 installer.
- Expand diagnostics with current in-game status and automatic flush acknowledgement; add an optional in-app update banner for new releases.
- Add live in-game worlds/servers/options/runtime control without the old game-loop
  queue. Initial saved-world and server launch options are already ported; live
  control and return-to-launcher flow need a current engine service/lifecycle API.
- Port the remaining source app visual assets and refine iPad navigation and release metadata.
- Add Modrinth update checks and richer installed-pack controls; test compatibility for all supported add-on types.
- Add iOS device functional coverage and test installation through the intended signing/sideloading workflow. The unsigned device IPA build and CI artifact are now implemented.
- Run the simulator build on macOS/Xcode and test a physical device. This environment
  cannot run Apple's iOS SDK, so that verification remains outstanding.

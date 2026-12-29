# iOS feature port: Horizon 26.4

This document tracks the migration from Kelly-Inc/horizon-ios to the current
NovaDev404/horizon-ios-updated tree. The current Horizon engine is retained as the
base; the older tree is a feature reference, not a replacement branch.

## Compatibility inventory

| Feature area | Current 26.4 tree | Port status |
|---|---|---|
| UIKit / winit app lifecycle | ios/rust/winit, ios/rust/horizon-ios, ios/sim | Existing implementation retained |
| Rust engine entry point | horizon_ios_run in ios/rust/horizon-ios | Existing implementation retained |
| Touch controls | horizon-client-render/src/touch, game/interface/touch_input.rs | Current implementation retained; do not replace with the older input path |
| Apple controller state | horizon_ios_pad_* C exports and Rust gamepad platform state | App-side forwarding added in ios/App/HorizonApp.swift |
| App bundle and launcher shell | No production ios/App target existed | Initial SwiftUI app shell and build script added |
| Microsoft sign-in and account vault | Present in the source app | Not yet ported |
| Prepared game-file download and checked import | Present in the source app; target engine still validates prepared resources | Not yet connected to the new app shell |
| Add-on browsing/installation | Present in the source app | Not yet ported |
| Native logs and diagnostics export | Present in the source app | Not yet ported |
| Native launcher ↔ game command bridge | Source queue is integrated into an older game loop | Requires a new 26.4 adapter; old runtime module is incompatible |
| App icons, screenshots, product assets | Source has XcodeGen assets | Not yet ported |
| CI / release packaging | Source has a dedicated iOS workflow | New build workflow pending |

## Integration decisions

1. Keep the current 26.4 horizon-ios crate. It is a real game host (cdylib + rlib),
   not the old source's small probe library. Do not copy the old crates/horizon-ios
   crate over it.
2. Keep the target's ios/rust/winit fork and its iOS view controller/input work. The
   target already supports orientation changes, indirect pointer input, UIKit lifecycle,
   and a platform window.
3. Keep the target's touch controls and Rust gamepad::platform implementation. The
   source's game/interface/pad/ios.rs uses the former horizon-gamecontroller crate;
   the current target intentionally receives Apple GameController state through its C API.
4. Do not copy the source crates/horizon-client/src/game/runtime/launcher.rs unchanged.
   It references the old Loading/Game state, a quit_to_launcher lifecycle flag,
   and the horizon_ios_launcher request queue. Those integration points do not exist in
   the current 26.4 game loop. The current iOS entry point starts the game on the app's
   main thread, and winit owns that loop.
5. Treat the source SwiftUI app and its services as the reference behavior. Port them
   behind the new app-owned lifecycle: the app must prepare accounts/files before the
   engine starts, while engine-dependent actions need a new explicit adapter.
6. Treat existing target behavior as authoritative when newer than the source. In
   particular, the source's old touch layout, controller reader, and several HUD extras
   have since been superseded or reorganized.

## Remaining work

- Port the source launcher screens and its navigation/accessibility behavior into
  ios/App, preserving responsive iPhone/iPad layouts and the iOS deployment target.
- Add safe FFI for account handover, resource source discovery, archive import, and
  launch configuration. Avoid exporting bearer tokens back to Swift or logging them.
- Adapt game-file installation to the current 26.4 resource marker and importer.
- Port Microsoft sign-in with Keychain-backed credentials and URL callback handling.
- Port add-on discovery/management, update checks, and diagnostics export.
- Define how game quit/restart returns control to the app without launching a second
  UIKit event loop or violating winit's main-thread ownership.
- Port the source's packaging tests, release stamping, and iOS workflow; add a
  simulator build and a physical-device regression checklist.

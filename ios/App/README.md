# Native iOS app shell

This is the first integration point for bringing the working iOS experience from
Kelly-Inc/horizon-ios onto the current Horizon 26.4 engine. It embeds the current
horizon-ios Rust dynamic library, starts the engine from the Play action, and forwards
Apple GameController input through the C functions that already exist in
ios/rust/horizon-ios.

## Build

On a Mac with Xcode and the Rust iOS targets installed:

    ios/App/build.sh simulator
    ios/App/build.sh device

The app bundle is written to target/ios-app/<mode>/Horizon.app. The simulator build
uses an ad-hoc signature. A device build is unsigned unless IOS_SIGNING_IDENTITY is
set to a certificate available to codesign on that Mac.

## Current integration boundary

The target repository already had the engine entry point, UIKit/winit integration,
touch controls, and Rust-side controller state. This shell wires a native Play screen
and the GameController callbacks into those existing pieces.

This is not yet the complete native launcher port. Microsoft account management,
prepared-game-file downloads/import, add-on management, diagnostics export, and the
old launcher's in-game request/response bridge still need to be adapted to the
current app lifecycle. The old overlay launcher cannot be copied directly: it expects
an engine-owned queue and a game-loop module that the 26.4 tree no longer has.
docs/ios/porting-26.4.md tracks the remaining port and compatibility decisions.
ios/sim remains available as a small engine-only simulator host.

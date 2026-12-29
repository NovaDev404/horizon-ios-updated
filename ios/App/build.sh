#!/bin/sh
# Build the Horizon iOS app and embed the current horizon-ios game framework.
# Usage: ios/App/build.sh simulator | device
set -eu

mode=${1:-simulator}
root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
cd "$root"

if [ -z "${DEVELOPER_DIR:-}" ]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

case "$mode" in
    simulator)
        rust_target=aarch64-apple-ios-sim
        sdk=iphonesimulator
        swift_target=arm64-apple-ios17.0-simulator
        ;;
    device)
        rust_target=aarch64-apple-ios
        sdk=iphoneos
        swift_target=arm64-apple-ios17.0
        ;;
    *)
        echo "Usage: $0 simulator|device" >&2
        exit 2
        ;;
esac

export IPHONEOS_DEPLOYMENT_TARGET=17.0
rustup target add "$rust_target"
cargo build --profile fast --locked -p horizon-ios --target "$rust_target" --target-dir "$root/target"

app="$root/target/ios-app/$mode/Horizon.app"
frameworks="$app/Frameworks"
rm -rf "$app"
mkdir -p "$frameworks"
cp ios/App/Info.plist "$app/Info.plist"

# This fork must provide its own approved Microsoft public-client registration.
if [ -n "${HORIZON_MSA_CLIENT_ID:-}" ]; then
    /usr/libexec/PlistBuddy -c "Set :HorizonMSAClientID $HORIZON_MSA_CLIENT_ID" "$app/Info.plist"
else
    /usr/libexec/PlistBuddy -c "Delete :HorizonMSAClientID" "$app/Info.plist"
fi

minecraft_version=$(sed -n 's/^pub const VERSION_ID: &str = "\([^"]*\)";/\1/p' crates/horizon-core/src/version.rs)
if [ -z "$minecraft_version" ]; then
    echo "Could not read the Minecraft version from crates/horizon-core/src/version.rs" >&2
    exit 1
fi
/usr/libexec/PlistBuddy -c "Set :HorizonMinecraftVersion $minecraft_version" "$app/Info.plist"

cp "target/$rust_target/fast/libhorizon_ios.dylib" "$frameworks/"
install_name_tool -id @rpath/libhorizon_ios.dylib "$frameworks/libhorizon_ios.dylib"

xcrun --sdk "$sdk" actool \
    --compile "$app" \
    --platform "$sdk" \
    --minimum-deployment-target 17.0 \
    --app-icon AppIcon \
    --target-device iphone --target-device ipad \
    ios/App/Assets.xcassets

xcrun --sdk "$sdk" swiftc -parse-as-library -O -target "$swift_target" \
    -framework SwiftUI -framework GameController -framework UIKit -framework Security -framework CryptoKit -framework AVFoundation \
    ios/App/HorizonApp.swift ios/App/AccountStore.swift ios/App/MicrosoftAuth.swift \
    ios/App/LaunchSession.swift ios/App/PreparedResources.swift ios/App/LauncherOptions.swift \
    ios/App/Modrinth.swift ios/App/AddonStore.swift ios/App/AddonsView.swift ios/App/Diagnostics.swift \
    ios/App/Changelog.swift ios/App/ReleaseNotes.swift \
    ios/App/Gallery.swift ios/App/GameAudio.swift \
    "$frameworks/libhorizon_ios.dylib" \
    -o "$app/Horizon" \
    -Xlinker -rpath -Xlinker @executable_path/Frameworks \
    -Xlinker -stack_size -Xlinker 0x4000000

if [ "$mode" = simulator ]; then
    codesign --force --sign - "$frameworks/libhorizon_ios.dylib"
    codesign --force --sign - "$app"
elif [ -n "${IOS_SIGNING_IDENTITY:-}" ]; then
    codesign --force --sign "$IOS_SIGNING_IDENTITY" "$frameworks/libhorizon_ios.dylib"
    codesign --force --sign "$IOS_SIGNING_IDENTITY" "$app"
fi

echo "$app"

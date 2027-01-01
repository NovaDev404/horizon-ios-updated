#!/bin/sh
# Build the Horizon iOS app and embed the current horizon-ios game framework.
# Usage: ios/App/build.sh simulator | device | ipa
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
    device|ipa)
        rust_target=aarch64-apple-ios
        sdk=iphoneos
        swift_target=arm64-apple-ios17.0
        ;;
    *)
        echo "Usage: $0 simulator|device|ipa" >&2
        exit 2
        ;;
esac

export IPHONEOS_DEPLOYMENT_TARGET=17.0
rustup target add "$rust_target"
cargo build --profile fast -p horizon-ios --target "$rust_target" --target-dir "$root/target"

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

# actool emits the app-icon metadata into a partial Info.plist. Merge it
# into the app's Info.plist so the icon catalogue and bundle metadata stay in sync.
actool_partial_info="$app/actool-partial-info.plist"
xcrun --sdk "$sdk" actool \
    --compile "$app" \
    --platform "$sdk" \
    --minimum-deployment-target 17.0 \
    --app-icon AppIcon \
    --output-partial-info-plist "$actool_partial_info" \
    --target-device iphone --target-device ipad \
    ios/App/Assets.xcassets
/usr/libexec/PlistBuddy -c "Merge $actool_partial_info" "$app/Info.plist"
rm -f "$actool_partial_info"

xcrun --sdk "$sdk" swiftc -parse-as-library -O -target "$swift_target" \
    -framework SwiftUI -framework GameController -framework UIKit -framework Security -framework CryptoKit -framework AVFoundation \
    ios/App/HorizonApp.swift ios/App/AccountStore.swift ios/App/MicrosoftAuth.swift \
    ios/App/LaunchSession.swift ios/App/PreparedResources.swift ios/App/LauncherOptions.swift \
    ios/App/Modrinth.swift ios/App/AddonStore.swift ios/App/AddonsView.swift ios/App/Diagnostics.swift \
    ios/App/Changelog.swift ios/App/ReleaseNotes.swift \
    ios/App/Gallery.swift ios/App/GameAudio.swift ios/App/LauncherUI.swift \
    ios/App/ResourceInstaller.swift \
    "$frameworks/libhorizon_ios.dylib" \
    -o "$app/Horizon" \
    -Xlinker -rpath -Xlinker @executable_path/Frameworks \
    -Xlinker -stack_size -Xlinker 0x4000000

if [ "$mode" = simulator ]; then
    codesign --force --sign - "$frameworks/libhorizon_ios.dylib"
    codesign --force --sign - "$app"
elif [ "$mode" = device ] && [ -n "${IOS_SIGNING_IDENTITY:-}" ]; then
    codesign --force --sign "$IOS_SIGNING_IDENTITY" "$frameworks/libhorizon_ios.dylib"
    codesign --force --sign "$IOS_SIGNING_IDENTITY" "$app"
fi

if [ "$mode" = ipa ]; then
    # Deliberately produce an unsigned device IPA. Do not embed a provisioning
    # profile or apply an ad-hoc/developer signature to the app or its framework.
    if [ -e "$app/embedded.mobileprovision" ]; then
        rm -f "$app/embedded.mobileprovision"
    fi
    if [ -d "$app/_CodeSignature" ]; then
        rm -rf "$app/_CodeSignature"
    fi
    if [ -e "$frameworks/libhorizon_ios.dylib" ]; then
        codesign --remove-signature "$frameworks/libhorizon_ios.dylib" 2>/dev/null || true
    fi
    mkdir -p "$root/target/ios-ipa/staging/Payload" "$root/target/ios-ipa"
    rm -rf "$root/target/ios-ipa/staging/Payload/Horizon.app"
    cp -R "$app" "$root/target/ios-ipa/staging/Payload/Horizon.app"
    rm -f "$root/target/ios-ipa/Horizon.ipa"
    (cd "$root/target/ios-ipa/staging" && /usr/bin/zip -qry ../Horizon.ipa Payload)
    echo "$root/target/ios-ipa/Horizon.ipa"
else
    echo "$app"
fi

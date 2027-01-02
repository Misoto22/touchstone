#!/usr/bin/env bash
# Builds the core as one static library per Apple platform, with its Swift bindings, into apps/ios/Generated/.
#
# Usage, from anywhere: core/scripts/build-xcframework.sh [platform ...]
#   Platforms are ios, sim and mac; without any, all three.
# The profile is always release: the bindings are the same, and a debug build is some twenty times slower to read answers.
set -euo pipefail
cd "$(dirname "$0")/.."
out="$(cd .. && pwd)/apps/ios/Generated"
# Xcode starts its scripts without the shell's own PATH, and with settings for the app that are wrong for a build on this Mac.
export PATH="$HOME/.cargo/bin:$PATH"
unset SDKROOT IPHONEOS_DEPLOYMENT_TARGET MACOSX_DEPLOYMENT_TARGET

targets=()
for platform in "${@:-ios sim mac}"; do
  for each in $platform; do
    case "$each" in
      ios) targets+=(aarch64-apple-ios) ;;
      sim) targets+=(aarch64-apple-ios-sim) ;;
      mac) targets+=(aarch64-apple-darwin) ;;
      *) echo "unknown platform $each" >&2; exit 2 ;;
    esac
  done
done

export IPHONEOS_DEPLOYMENT_TARGET=26.0 MACOSX_DEPLOYMENT_TARGET=26.0
cargo build --locked --release --lib "${targets[@]/#/--target=}"
work=target/xcframework
rm -rf "$work"
mkdir -p "$work/headers"
libraries=()
for target in "${targets[@]}"; do
  libraries+=(-library "target/$target/release/libtouchstone_core.a" -headers "$work/headers")
done

cargo run --locked --quiet --features bindgen --bin uniffi-bindgen -- \
  generate --language swift --out-dir "$work" "target/${targets[0]}/release/libtouchstone_core.a"
mv "$work/TouchstoneCoreFFI.h" "$work/headers/"
mv "$work/TouchstoneCoreFFI.modulemap" "$work/headers/module.modulemap"

mkdir -p "$out"
rm -rf "$out/TouchstoneCore.xcframework"
xcodebuild -create-xcframework "${libraries[@]}" -output "$out/TouchstoneCore.xcframework" >/dev/null
# Left alone where nothing changed, so that Xcode does not compile it again.
cmp -s "$work/TouchstoneCore.swift" "$out/TouchstoneCore.swift" || cp "$work/TouchstoneCore.swift" "$out/TouchstoneCore.swift"
echo "TouchstoneCore: ${targets[*]}"

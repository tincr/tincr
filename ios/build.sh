#!/usr/bin/env bash
# Builds what Xcode needs: tincd as Tincr.xcframework, and Tincr.xcodeproj.
# Wants Xcode, XcodeGen and cargo with both targets below.
set -euo pipefail
cd "$(dirname "$0")"

# As in project.yml. cc and OpenSSL read it too.
export IPHONEOS_DEPLOYMENT_TARGET=17.0
libraries=()
for target in aarch64-apple-ios aarch64-apple-ios-sim; do
  cargo build --locked --release --target "$target" -p tincr-embed
  libraries+=(
    -library "../target/$target/release/libtincr_embed.a"
    -headers ../crates/tincr-embed/include
  )
done
rm -rf Tincr.xcframework
xcodebuild -create-xcframework "${libraries[@]}" -output Tincr.xcframework

TINCR_VERSION=$(sed -n 's/^version = "\(.*\)"/\1/p' ../Cargo.toml)
export TINCR_VERSION
xcodegen generate

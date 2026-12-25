#!/usr/bin/env bash
# Writes Tincr.xcodeproj. Wants XcodeGen.
set -euo pipefail
cd "$(dirname "$0")"

TINCR_VERSION=$(sed -n 's/^version = "\(.*\)"/\1/p' ../Cargo.toml)
export TINCR_VERSION
xcodegen generate

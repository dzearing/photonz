#!/bin/bash
# How much stack drawing one moment takes in a RELEASE build of PhotonzCore:
# a box 1, 2, 4 and 8 groups deep with and without Motion Blur, and a saved
# Pill Card name card's Library tile. Fails when the blur's cost grows with
# depth or the tile nears the 512 KB a background thread has. See
# Scripts/perf/stack-depth/main.swift for why it must be release.
#
#   Scripts/perf/stack-depth.sh        about 5 minutes cold, PhotonzCore in -c release
#
# Builds in its own package under $TMPDIR, never in the repo's .build, so it
# runs beside a test run or a probe build.
set -euo pipefail
repo="$(cd "$(dirname "$0")/../.." && pwd)"
work="${TMPDIR:-/tmp}/photonz-stack-depth"
mkdir -p "$work/Sources/StackDepth"
ln -sfn "$repo/Sources/PhotonzCore" "$work/Sources/PhotonzCore"
cp "$repo/Scripts/perf/stack-depth/main.swift" "$work/Sources/StackDepth/main.swift"
cat > "$work/Package.swift" <<'PKG'
// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "StackDepth",
    platforms: [.macOS("26.0")],
    targets: [
        .target(name: "PhotonzCore", swiftSettings: [.swiftLanguageMode(.v6)]),
        .executableTarget(name: "StackDepth", dependencies: ["PhotonzCore"],
                          swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
PKG
echo "==> Building PhotonzCore in release (about 5 minutes cold)..."
(cd "$work" && swift build -c release --product StackDepth 2>&1 | grep -E "error|warning: unre|Build complete" || true)
"$work/.build/release/StackDepth"

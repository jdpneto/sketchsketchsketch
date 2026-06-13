#!/bin/bash
# Driver for building, installing, launching, and testing SketchSketchSketch.
# All commands verified on this machine (Xcode 26.5, iPadOS 18+ targets).
set -euo pipefail
cd "$(dirname "$0")/../../.."   # repo root

SCHEME=SketchSketchSketch
BUNDLE_ID=com.davidneto.sketchsketchsketch
# Adjust via env if your simulator/device differs:
#   xcrun simctl list devices available | grep iPad
#   xcrun devicectl list devices
SIM_NAME="${SIM_NAME:-iPad Pro 13-inch (M5)}"
DEVICE_ID="${DEVICE_ID:-840FD2D9-C301-51D6-9683-C09B106CE1C0}"

gen() { xcodegen generate >/dev/null; }

app_path() { # $1 = iphonesimulator|iphoneos
  # Exclude Index.noindex/ — Xcode's indexing build leaves a stub .app there
  # with no CFBundleIdentifier/executable, which fails `devicectl install`.
  find ~/Library/Developer/Xcode/DerivedData/SketchSketchSketch-* \
    -name "$SCHEME.app" -path "*Build/Products/Debug-$1*" \
    -not -path "*Index.noindex*" 2>/dev/null | head -1
}

case "${1:-help}" in
  units)        # package unit tests (fast, no Xcode project needed)
    (cd Packages/SketchbookFormat && swift test)
    (cd Packages/SketchLibrary && swift test)
    ;;
  sim)          # build + install + launch on simulator, screenshot to /tmp
    gen
    xcodebuild -project $SCHEME.xcodeproj -scheme $SCHEME \
      -destination "platform=iOS Simulator,name=$SIM_NAME" build | tail -2
    xcrun simctl boot "$SIM_NAME" 2>/dev/null || true
    xcrun simctl install booted "$(app_path iphonesimulator)"
    xcrun simctl launch booted $BUNDLE_ID
    sleep 3
    xcrun simctl io booted screenshot /tmp/sketch-sim.png
    echo "screenshot: /tmp/sketch-sim.png"
    ;;
  device)       # build + install + launch on the physical iPad
    gen
    xcodebuild -project $SCHEME.xcodeproj -scheme $SCHEME \
      -destination "platform=iOS,id=$DEVICE_ID" \
      -allowProvisioningUpdates -allowProvisioningDeviceRegistration build | tail -2
    xcrun devicectl device install app --device "$DEVICE_ID" "$(app_path iphoneos)" | tail -1
    xcrun devicectl device process launch --device "$DEVICE_ID" $BUNDLE_ID | tail -1
    ;;
  test-sim)     # UI tests on simulator (~7 min; see SKILL.md gotchas)
    xcrun simctl erase "$SIM_NAME" 2>/dev/null || true
    gen
    xcodebuild -project $SCHEME.xcodeproj -scheme $SCHEME \
      -destination "platform=iOS Simulator,name=$SIM_NAME" test \
      | grep -E "Test Case|Test Suite|error|TEST"
    ;;
  test-device)  # UI tests on the physical iPad (device must be UNLOCKED)
    gen
    xcodebuild -project $SCHEME.xcodeproj -scheme $SCHEME \
      -destination "platform=iOS,id=$DEVICE_ID" -allowProvisioningUpdates test \
      | grep -E "Test Case|Test Suite|error|TEST"
    ;;
  *)
    echo "usage: run.sh {units|sim|device|test-sim|test-device}"
    ;;
esac

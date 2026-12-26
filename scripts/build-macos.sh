#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MACOS_DIR="${ROOT_DIR}/macos"

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "Note: Native macOS SwiftUI builds must run on macOS (Apple Silicon arm64)."
  echo "On Linux, run 'scripts/verify-swift.py' and 'cd relay-server && go test -race ./...'."
  exit 1
fi

cd "${MACOS_DIR}"

if command -v xcodegen >/dev/null 2>&1; then
  echo "==> Generating Xcode project via XcodeGen..."
  xcodegen generate
  echo "==> Building BBM Silicon.app for arm64..."
  xcodebuild -project BBMSilicon.xcodeproj -scheme BBMSilicon -configuration Release -arch arm64 build
  echo "==> Done! Open BBMSilicon.xcodeproj in Xcode to sign and run."
else
  echo "==> Building Swift Package (arm64 release)..."
  swift build -c release --arch arm64
  echo "==> Built binary at ${MACOS_DIR}/.build/arm64-apple-macosx/release/BBMSilicon"
  echo "Tip: install xcodegen ('brew install xcodegen') for a full .app bundle with entitlements & Bonjour Info.plist."
fi

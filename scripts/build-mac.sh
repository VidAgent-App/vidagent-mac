#!/bin/zsh
# Builds VidAgent Open locally using XcodeGen and xcodebuild.
set -euo pipefail

ROOT="${0:A:h:h}"
CONFIG="${CONFIG:-Debug}"
DERIVED="${DERIVED:-$ROOT/build/DerivedData}"

command -v xcodegen >/dev/null || { echo "Error: xcodegen not found. Install it with: brew install xcodegen"; exit 1; }
command -v xcodebuild >/dev/null || { echo "Error: xcodebuild not found. Install Xcode first."; exit 1; }

cd "$ROOT"
echo "Generating VidAgent.xcodeproj..."
xcodegen generate --quiet

echo "Building VidAgent Open ($CONFIG) for Mac Catalyst..."
xcodebuild \
  -project VidAgent.xcodeproj \
  -scheme VidAgent \
  -configuration "$CONFIG" \
  -destination 'platform=macOS,variant=Mac Catalyst' \
  -derivedDataPath "$DERIVED" \
  CODE_SIGN_IDENTITY="-" \
  CODE_SIGNING_REQUIRED=NO \
  build

APP="$DERIVED/Build/Products/$CONFIG-maccatalyst/VidAgent Open.app"
echo ""
echo "Build succeeded!"
echo "App bundle: $APP"
echo "Launch with: open \"$APP\""

#!/bin/zsh
# Builds ClaudeGlance.app into ~/Applications (or $1).
# Signs ad-hoc; set CG_SIGN_IDENTITY to use a certificate instead.
set -e
cd "$(dirname "$0")"
APP="${1:-$HOME/Applications/ClaudeGlance.app}"
mkdir -p build "$APP/Contents/MacOS"
swiftc -O -swift-version 5 -parse-as-library -target arm64-apple-macos26.0 \
  Sources/*.swift -o build/ClaudeGlance
cp build/ClaudeGlance "$APP/Contents/MacOS/ClaudeGlance"
cp Info.plist "$APP/Contents/Info.plist"
mkdir -p "$APP/Contents/Resources"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
codesign --force --identifier local.claude-glance -s "${CG_SIGN_IDENTITY:--}" "$APP"
echo "built $APP"

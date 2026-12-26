#!/bin/zsh
# Builds dist/Wave.app without Xcode. Usage: scripts/build-app.sh [debug|release]
set -euo pipefail
cd "${0:A:h}/.."
config=${1:-release}
# The 27 SDK needs a SwiftUI macro plugin that only ships with Xcode, so prefer 26.5 without it.
sdk=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk
[[ "$(xcode-select -p)" == *CommandLineTools* && -d $sdk ]] && export SDKROOT=$sdk
swift build -c "$config" --product Wave
app=dist/Wave.app
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$(swift build -c "$config" --show-bin-path)/Wave" "$app/Contents/MacOS/Wave"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
# The client ID identifies Wave to Tidal. It isn't a secret.
[[ -f Config.local.json ]] && cp Config.local.json "$app/Contents/Resources/Config.local.json"
codesign --force --sign - "$app"
echo "Built $app"

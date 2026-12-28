#!/bin/zsh
# Builds dist/Wave.app without Xcode. Usage: scripts/build-app.sh [debug|release]
set -euo pipefail
cd "${0:A:h}/.."
config=${1:-release}
# The 27 SDK needs a SwiftUI macro plugin that only ships with Xcode, so without it prefer the newest 26 one.
sdks=(/Library/Developer/CommandLineTools/SDKs/MacOSX26*.sdk(Nn/))
[[ "$(xcode-select -p)" == *CommandLineTools* && -n "${sdks[-1]-}" ]] && export SDKROOT=${sdks[-1]}
swift build -c "$config" --product Wave
app=dist/Wave.app
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$(swift build -c "$config" --show-bin-path)/Wave" "$app/Contents/MacOS/Wave"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
# The client ID identifies Wave to Tidal. It isn't a secret.
config_file="$app/Contents/Resources/Config.local.json"
rm -f "$config_file"
if [[ -f Config.local.json ]]; then
  cp Config.local.json "$config_file"
else
  echo "Note: there's no Config.local.json, so this copy can't connect to a Tidal library. See Setup in README.md."
fi
codesign --force --sign - "$app"
# macOS keeps showing the icon it remembers until the app's own date changes, and replacing files inside doesn't change it.
touch "$app"
echo "Built $app"

#!/bin/zsh
# Runs the tests without Xcode, in their own build folder so an app build can run at the same time.
set -euo pipefail
cd "${0:A:h}/.."
sdk=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk
[[ "$(xcode-select -p)" == *CommandLineTools* && -d $sdk ]] && export SDKROOT=$sdk
swift test --scratch-path .build-tests "$@"

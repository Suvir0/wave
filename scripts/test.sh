#!/bin/zsh
# Runs the tests without Xcode, in their own build folder so an app build can run at the same time.
set -euo pipefail
cd "${0:A:h}/.."
sdks=(/Library/Developer/CommandLineTools/SDKs/MacOSX26*.sdk(Nn/))
[[ "$(xcode-select -p)" == *CommandLineTools* && -n "${sdks[-1]-}" ]] && export SDKROOT=${sdks[-1]}
swift test --scratch-path .build-tests "$@"

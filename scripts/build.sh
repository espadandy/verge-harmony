#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
export DEVECO_HOME="${DEVECO_HOME:-/Applications/DevEco-Studio.app/Contents}"
export DEVECO_SDK_HOME="${DEVECO_SDK_HOME:-$DEVECO_HOME/sdk}"
export JAVA_HOME="${JAVA_HOME:-$DEVECO_HOME/jbr/Contents/Home}"
export PATH="$DEVECO_HOME/tools/node/bin:$DEVECO_HOME/tools/ohpm/bin:$DEVECO_HOME/tools/hvigor/bin:$PATH"
if [ ! -f build-profile.json5 ]; then
  cp build-profile.example.json5 build-profile.json5
fi
./scripts/core.sh
ohpm install
hvigorw --mode module -p product=default -p module=entry@default assembleHap --no-daemon

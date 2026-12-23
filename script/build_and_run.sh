#!/bin/zsh
# Builds the real Strongroom.app and launches it.
#   script/build_and_run.sh              Debug build
#   script/build_and_run.sh --release    Release build (arm64, Hardened Runtime; not notarized)
#   script/build_and_run.sh --fixtures   Debug build with the sample vaults (never touches real data)
set -euo pipefail
cd "$(dirname "$0")/.."
CONFIG=Debug
ARGS=()
for a in "$@"; do
  case "$a" in
    --release) CONFIG=Release ;;
    --fixtures) ARGS+=(-StrongroomFixtures YES) ;;
  esac
done
command -v xcodegen >/dev/null && xcodegen generate --quiet
script/xb.sh build -configuration "$CONFIG"
APP="$HOME/Library/Developer/Xcode/DerivedData/Strongroom-local/Build/Products/$CONFIG/Strongroom.app"
pkill -f "$APP/Contents/MacOS/Strongroom" 2>/dev/null || true
open -n "$APP" --args "${ARGS[@]}"
echo "Launched $APP"

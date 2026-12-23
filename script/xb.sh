#!/bin/zsh
# Runs xcodebuild for Strongroom, with DerivedData off the SMB drive. Optional hooks: a shared build slot
# (set SLOT to its script; the maintainer's default path is used when it exists) and an App Store Connect
# API key for automatic signing (used only when the key file exists).
# Usage: script/xb.sh <xcodebuild action and arguments…>
set -euo pipefail
cd "$(dirname "$0")/.."
KEYFILE="${ASC_KEY_PATH:-}"
KEY=()
if [ -f "$KEYFILE" ]; then
  KEY=(-allowProvisioningUpdates -authenticationKeyPath "$KEYFILE"
       -authenticationKeyID "${ASC_KEY_ID:-}" -authenticationKeyIssuerID "${ASC_ISSUER_ID:-}")
fi
CMD=(xcodebuild -project Strongroom.xcodeproj -scheme Strongroom
     -derivedDataPath "$HOME/Library/Developer/Xcode/DerivedData/Strongroom-local" "${KEY[@]}" "$@")
if [ -n "$SLOT" ] && [ -x "$SLOT" ]; then exec "$SLOT" Strongroom -- "${CMD[@]}"; else exec "${CMD[@]}"; fi

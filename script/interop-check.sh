#!/bin/zsh
# Makes a vault with Strongroom's core, then reads every file back with pycryptomator, an independent
# MIT-licensed implementation of the published vault format 8 (https://github.com/maxpat78/pycryptomator).
# Nothing here is bundled with the app. Needs network the first time (git clone, pip install pycryptodome).
set -euo pipefail
cd "$(dirname "$0")/.."
WORK="${TMPDIR:-/tmp}/strongroom-interop"
mkdir -p "$WORK"
[ -d "$WORK/pycryptomator" ] || git clone -q --depth 1 https://github.com/maxpat78/pycryptomator.git "$WORK/pycryptomator"
[ -x "$WORK/venv/bin/python" ] || { python3 -m venv "$WORK/venv"; "$WORK/venv/bin/pip" -q install pycryptodome; }
(cd Packages/StrongroomCore && STRONGROOM_INTEROP_OUT="$WORK/strongroom-vault" \
  swift test --scratch-path "$HOME/Library/Developer/Xcode/DerivedData/Strongroom-local/spm" --filter exportVaultForIndependentReader)
"$WORK/venv/bin/python" -I script/interop/check_vault.py "$WORK/pycryptomator" "$WORK/strongroom-vault" "$WORK/strongroom-manifest.json"

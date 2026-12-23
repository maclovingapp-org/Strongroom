#!/bin/zsh
# Runs Strongroom's tests headlessly (no UI automation).
#   script/test.sh            core package tests (Swift Testing) + app unit tests
#   script/test.sh --core     core package tests only
#   script/test.sh --perf     also the throughput and 20,000-file listing targets (Release build of the core)
#   script/test.sh --big      also the 5 GB import, cancel, resume and verify journey (needs ~10 GB free)
#   script/test.sh --interop  also check a Strongroom-made vault with an independent reader (downloads pycryptomator, MIT)
set -euo pipefail
cd "$(dirname "$0")/.."
SCRATCH="$HOME/Library/Developer/Xcode/DerivedData/Strongroom-local/spm"
run() { if [ -n "$SLOT" ] && [ -x "$SLOT" ]; then "$SLOT" Strongroom -- "$@"; else "$@"; fi }

echo "== Core package"
(cd Packages/StrongroomCore && run swift test --scratch-path "$SCRATCH")

if [[ " $* " == *" --perf "* ]]; then
  echo "== Performance (Release)"
  (cd Packages/StrongroomCore && STRONGROOM_PERF=1 run swift test -c release -Xswiftc -enable-testing \
      --scratch-path "$SCRATCH" --filter PerformanceTests)
fi

if [[ " $* " == *" --interop "* ]]; then
  echo "== Interop with an independent implementation"
  script/interop-check.sh
fi

if [[ " $* " != *" --core "* ]]; then
  echo "== App unit tests"
  script/xb.sh test -configuration Debug -only-testing:StrongroomTests
fi

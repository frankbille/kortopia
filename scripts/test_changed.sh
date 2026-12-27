#!/bin/sh
# Runs the tests that cover what changed since main. The full log of the package tests is in .build/tests.log.
# Usage: scripts/test_changed.sh [simulator-udid]   (without a simulator, it does not open the app)
set -eu
cd "$(dirname "$0")/.."
status=0
base=$(git merge-base origin/main HEAD)
areas=$(scripts/changed_areas.sh "$base")
echo "Changed:" ${areas:-nothing to test}
has() { printf '%s\n' "$areas" | grep -qx "$1"; }
mkdir -p .build; log=.build/tests.log
if ! BASE=$base scripts/test_areas.sh $areas >"$log" 2>&1; then status=1; tail -30 "$log"; fi
grep -E "error:|✘|Test run with" "$log" || true
if has strings; then scripts/check_strings.sh || status=1; fi
has app || exit $status
if [ $# -eq 0 ]; then echo "The app changed: pass a simulator to see whether it starts."
else scripts/build.sh "$1" && scripts/smoke.sh "$1" changed || status=1; fi
exit $status

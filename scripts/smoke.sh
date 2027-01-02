#!/bin/sh
# Shows that the app starts: installs what scripts/build.sh built, opens the main screens one after another on the built-in sample
# data, and fails if a screen stays empty or the app stops. It taps nothing, so what is on the pictures is for people to judge.
# Usage: [DANISH=1] scripts/smoke.sh <simulator-udid> <output-name> [screen...]   (all screens without names; pictures in .build/ui/<output-name>)
set -eu
cd "$(dirname "$0")/.."
sim=$1 out=.build/ui/$2 id=dk.frankbille.kortopia failed="" small=$(mktemp); shift 2; only=" $* "
language="(en)" region=en_US
[ -z "${DANISH:-}" ] || language="(da)" region=da_DK
# There is no server to fetch card pictures from. They come from the shared folder if it is there, else the cards show name and number.
shared="$HOME/Library/Application Support/Kortopia/images"
trap 'rm -f "$small"' EXIT
rm -rf "$out"; mkdir -p "$out"
xcrun simctl bootstatus "$sim" -b >/dev/null
xcrun simctl install "$sim" .build/dd/Build/Products/Debug-iphonesimulator/Kortopia.app

# Whether there is more on a picture than the background: some different colours below the title and above the tab bar.
drawn() {
  sips -Z 200 -s format bmp "$1" --out "$small" >/dev/null 2>&1 && python3 -I - "$small" <<'P'
import struct, sys
data = open(sys.argv[1], "rb").read()
start, (width, height), depth = struct.unpack_from("<I", data, 10)[0], struct.unpack_from("<ii", data, 18), struct.unpack_from("<H", data, 28)[0] // 8
row = (width * depth + 3) // 4 * 4
lines = [data[start + y * row:start + y * row + width * depth] for y in range(abs(height))]
if height > 0: lines.reverse() # stored from the bottom up
colours = {line[x:x + 3] for line in lines[len(lines) // 5:len(lines) * 9 // 10] for x in range(0, width * depth, depth)}
sys.exit(len(colours) < 30)
P
}

picture() { xcrun simctl io "$sim" screenshot "$out/$name.png" >/dev/null 2>&1; }

# <name> <launch arguments...>
open() {
  name=$1; shift; began=$(date +%s) state="stayed empty"
  pid=$(xcrun simctl launch --terminate-running-process "$sim" "$id" "$@" -pictures "$shared" -no-logos -AppleLanguages "$language" -AppleLocale $region | sed 's/.*: //')
  while [ "$state" != ok ] && [ $(($(date +%s) - began)) -lt 30 ]; do
    sleep 1
    if picture && drawn "$out/$name.png"; then sleep 2; picture || true; state=ok; fi # the rest of the screen may still be on its way
    # Apps in a simulator are processes of the Mac.
    kill -0 "$pid" 2>/dev/null || { state="the app has stopped"; break; }
  done
  echo "$name: $state ($(($(date +%s) - began)) s)"
  # Where its main thread is stuck.
  [ "$state" != "stayed empty" ] || sample "$pid" 1 -mayDie 2>/dev/null | awk '/Thread_/ { n++ } n == 1' | sed 's/^[ +!:|]*//' | cut -c1-160 | tail -40
  [ "$state" = ok ]
}

look() {
  case $only in "  "|*" $1 "*) ;; *) return 0;; esac
  open "$@" || failed="$failed $1"
}

look scan -preview
look trade -preview -screen trade -trade 4
look trade-avatar -preview -screen trade -avatar YES
look trade-empty -preview -screen trade -trade 0
look trade-many -preview -screen trade -trade 15
look trade-list -preview -screen trade-list
look trade-card -preview -screen trade-card
look trade-choose -preview -screen trade-choose
look trade-done -preview -screen trade-done
look trade-attention -preview -screen trade-attention
look trade-finished -preview -screen trade-finished
look trade-undo -preview -screen trade-undo
look trade-changed -preview -screen trade-changed
look found-preview -preview -screen found-preview
look wrong-card -preview -screen wrong-card
look search -preview -screen search -invented YES
look search-chosen -preview -screen search-chosen -invented YES
look picked -preview -screen picked -invented YES -card moss1-090
look trade-picked -preview -screen trade-picked -invented YES -card moss1-090
look choose -preview -screen choose
look choose-preview -preview -screen choose-preview
look choose-language -preview -screen choose-language
look fetching -preview -screen fetching -share 0.4
look other-language -preview -screen other-language
look unknown-set-coming -preview -screen unknown-set-coming
look unknown-set-no-answer -preview -screen unknown-set-no-answer
look known-picture -preview -screen known-picture
look known-picture-preview -preview -screen known-picture-preview
look trade-known-picture -preview -screen trade-known-picture
look scan-japanese -preview -screen scan -card ja/SV2a-025
look recent -preview -screen recent
look portfolio -preview -screen portfolio
look portfolio-days -preview -screen portfolio -history 3
look portfolio-first-day -preview -screen portfolio -history 1
look portfolio-question -preview -screen portfolio -invented YES -results ask
look set -preview -screen set
look set-card -preview -screen set-card
look set-japanese -preview -screen set -set ja/SV2a
look card -preview -screen card
look card-japanese -preview -screen card -card ja/SV2a-025
look card-five -preview -screen card -invented YES -card moss1-034
look card-forty -preview -screen card -invented YES -card moss1-051
look set-invented -preview -screen set -invented YES -set moss1
look set-master -preview -screen set -invented YES -set moss1 -setCount master
look set-master-unknown -preview -screen set -invented YES -set ja/moss1 -setCount master
look condition-help -preview -screen condition-help
look card-graded -preview -screen card -invented YES -card moss1-095
look grading -preview -screen grading -invented YES -card moss1-095
look grading-edit -preview -screen grading-edit -invented YES -card moss1-095
look grading-code -preview -screen grading-code -invented YES -card moss1-095
look trade-graded -preview -screen trade-card -invented YES -card moss1-097
look portfolio-empty -preview -screen portfolio-empty
look database-error -preview -screen database-error
look address -preview -screen address
look providers -preview -screen providers
look no-user -preview -screen no-user
look settings -preview -screen settings
look settings-avatar -preview -screen settings -avatar YES
look settings-results -preview -screen settings -results on -section scans
look currency -preview -screen currency
look sign-in-again -preview -screen sign-in-again
look first-sync -preview -screen first-sync
look no-answer -preview -screen no-answer
look first-launch
xcrun simctl terminate "$sim" "$id" 2>/dev/null || true
[ -z "$failed" ] || { echo "Failed:$failed"; exit 1; }

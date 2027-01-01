#!/bin/sh
# Takes the screenshots for the pull request. Usage: shots.sh <iphone-udid> <ipad-udid> [output-folder]
set -eu
cd "$(dirname "$0")/.."
out=${3:-/tmp/shots}; rm -rf "$out"; mkdir -p "$out"
shared="$HOME/Library/Application Support/Kortopia/images"
app=.build/dd/Build/Products/Debug-iphonesimulator/Kortopia.app

shot() { # name udid seconds language locale args...
  name=$1; udid=$2; wait=$3; lang=$4; locale=$5; shift 5
  xcrun simctl install "$udid" "$app" >/dev/null 2>&1
  pid=$(xcrun simctl launch --terminate-running-process "$udid" dk.frankbille.kortopia "$@" -pictures "$shared" -no-logos -AppleLanguages "($lang)" -AppleLocale "$locale" 2>/dev/null | sed 's/.*: //')
  sleep "$wait"
  xcrun simctl io "$udid" screenshot "$out/$name.png" >/dev/null 2>&1
  kill "$pid" 2>/dev/null || true
  echo "$name"
}

iphone=$1; ipad=$2

# iPhone
shot iphone-scan "$iphone" 6 en en_US -preview -invented YES -screen scan -card moss1-012
shot iphone-search "$iphone" 8 en en_US -preview -invented YES -screen search
shot iphone-search-chosen "$iphone" 8 en en_US -preview -invented YES -screen search-chosen
shot iphone-picked "$iphone" 6 en en_US -preview -invented YES -screen picked -card moss1-090
shot iphone-picked-added "$iphone" 6 en en_US -preview -invented YES -screen picked -card moss1-090 -add YES
shot iphone-trade-picked "$iphone" 6 en en_US -preview -invented YES -screen trade-picked -card moss1-090
shot iphone-search-da "$iphone" 8 da da_DK -preview -invented YES -screen search-chosen
xcrun simctl ui "$iphone" content_size accessibility-extra-extra-extra-large >/dev/null
shot iphone-search-large "$iphone" 8 en en_US -preview -invented YES -screen search-chosen
xcrun simctl ui "$iphone" content_size large >/dev/null
shot iphone-bench "$iphone" 15 en en_US -preview -screen search-bench

# iPad
shot ipad-scan "$ipad" 6 en en_US -preview -invented YES -screen scan -card moss1-012
shot ipad-search "$ipad" 8 en en_US -preview -invented YES -screen search
shot ipad-search-chosen "$ipad" 8 en en_US -preview -invented YES -screen search-chosen
shot ipad-picked "$ipad" 6 en en_US -preview -invented YES -screen picked -card moss1-090

echo "Screenshots in $out"

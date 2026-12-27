#!/bin/sh
# Fetches new cards and updates CardData. Images stay outside git, in the shared folder.
#   scripts/update_cards.sh [--refresh] [--allow-removal] [--force]
set -e
ROOT=$(cd "$(dirname "$0")/.." && pwd)
SHARED=${KORTOPIA_SHARED:-"$HOME/Library/Application Support/Kortopia"}
REFRESH= FLAGS=
for a in "$@"; do
  case $a in
    --refresh) REFRESH=--refresh ;;
    --allow-removal|--force) FLAGS="$FLAGS $a" ;;
    *) echo "usage: $0 [--refresh] [--allow-removal] [--force]" >&2; exit 1 ;;
  esac
done

python3 -I "$ROOT/Packages/CardScanner/Tools/tcgdex.py" $REFRESH

# Small thumbnails for the app; only makes the missing ones.
mkdir -p "$SHARED/thumbs" "$ROOT/CardData"
(cd "$SHARED/images" && ls | sed -n 's/\.high\.webp$//p') | while read -r ref; do
  [ -s "$SHARED/thumbs/$ref.webp" ] || echo "$ref"
done | S="$SHARED" xargs -P 8 -I{} sh -c 'magick "$S/images/$1.high.webp" -resize 220x -quality 30 -define webp:method=6 "webp:$S/thumbs/.$1.$$" &&
  mv "$S/thumbs/.$1.$$" "$S/thumbs/$1.webp"' sh {}

swift build -c release --package-path "$ROOT/Packages/CardScanner" --product cardtool
KORTOPIA_CARDDATA="$ROOT/CardData" "$ROOT/Packages/CardScanner/.build/release/cardtool" index $FLAGS

#!/bin/sh
# Prints which areas changed since <base-ref>, one per line, counting uncommitted and untracked files. These rules decide which
# tests and checks run, both in scripts/test_changed.sh and on GitHub.
# Usage: scripts/changed_areas.sh <base-ref>
#        scripts/changed_areas.sh --all   (every area)
set -eu
cd "$(dirname "$0")/.."
all="scanner cards kit logic app strings"
if [ "$1" = --all ]; then printf '%s\n' $all; exit; fi
# The areas one changed file belongs to.
areas_of() {
  case $1 in *.md) return;; esac
  case $1 in .github/*|scripts/changed_areas.sh|scripts/test_areas.sh) printf '%s\n' $all;; esac
  case $1 in Packages/CardScanner/*) echo scanner;; esac
  case $1 in CardData/*) echo cards;; esac
  case $1 in
    Packages/KortopiaKit/Sources/KortopiaKit/*|Packages/KortopiaKit/Tests/KortopiaKitTests/*|\
    Packages/KortopiaKit/Package.swift|Packages/KortopiaKit/Package.resolved) printf '%s\n' kit logic;;
  esac
  case $1 in App/Logic/*|Packages/KortopiaKit/Tests/AppLogicTests/*|Packages/CardScanner/Sources/CardScanner/*) echo logic;; esac
  case $1 in
    Packages/CardScanner/Sources/cardtool/*) ;;
    App/*|project.yml|Kortopia.xcodeproj/*|Packages/*/Sources/*|scripts/copy_card_images.sh) echo app;;
  esac
  case $1 in *.xcstrings) echo strings;; esac
}

base=$(git merge-base "$1" HEAD)
# Without renames, so that a moved file counts where it was too.
changed=$(git -c core.quotePath=false diff --name-only --no-renames "$base")
untracked=$(git -c core.quotePath=false ls-files --others --exclude-standard)
found=$(printf '%s\n%s\n' "$changed" "$untracked" | while IFS= read -r file; do areas_of "$file"; done)
for area in $all; do
  if printf '%s\n' "$found" | grep -qx "$area"; then echo "$area"; fi
done

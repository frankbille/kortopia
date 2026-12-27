#!/bin/sh
# Tests scripts/changed_areas.sh in a throwaway repo.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
repo=$(mktemp -d); trap 'rm -rf "$repo"' EXIT
cd "$repo"
git init -q
mkdir scripts; cp "$here/changed_areas.sh" scripts/
git add .; git -c user.name=test -c user.email=test@example.invalid commit -qm base
failed=0

# <expected areas> <changed file...>
check() {
  expected=$1; shift
  for file in "$@"; do mkdir -p "$(dirname "$file")"; echo "# change" >>"$file"; done
  got=$(echo $(scripts/changed_areas.sh HEAD))
  [ "$got" = "$expected" ] || { echo "$*: expected '$expected', got '$got'"; failed=1; }
  git checkout -q .; git clean -qfd
}
all="scanner cards kit logic app strings"

check "" README.md CardData/README.md docs/notes.md
check "cards" CardData/sets.json
check "scanner" Packages/CardScanner/Tests/CardScannerTests/A.swift
check "cards" scripts/check_card_ids.sh
check "strings" scripts/check_strings.sh
check "scanner logic app" Packages/CardScanner/Package.swift
check "scanner" Packages/CardScanner/Sources/cardtool/main.swift
check "scanner logic app" Packages/CardScanner/Sources/CardScanner/A.swift
check "kit logic app" Packages/KortopiaKit/Sources/KortopiaKit/A.swift
check "kit" Packages/KortopiaKit/Tests/KortopiaKitTests/A.swift
check "kit logic app" Packages/KortopiaKit/Package.swift
check "kit logic app" Packages/KortopiaKit/Package.resolved
check "logic" Packages/KortopiaKit/Tests/AppLogicTests/A.swift
check "logic app" App/Logic/A.swift
check "app" App/Sources/A.swift
check "app" project.yml
check "app" Kortopia.xcodeproj/project.pbxproj
check "app" scripts/copy_card_images.sh
check "app strings" App/Resources/Localizable.xcstrings
check "$all" .github/workflows/pull-request.yml
check "$all" scripts/changed_areas.sh
check "$all" scripts/test_areas.sh
check "cards logic app" CardData/sets.json "App/Logic/Ny fil æ.swift"

# Committed, staged and moved files count too.
mkdir CardData; echo a >CardData/a; git add .; git -c user.name=test -c user.email=test@example.invalid commit -qm card
[ "$(scripts/changed_areas.sh HEAD~1)" = cards ] || { echo "committed: not found"; failed=1; }
git mv CardData/a moved
[ "$(scripts/changed_areas.sh HEAD)" = cards ] || { echo "moved: not found"; failed=1; }

[ $failed = 0 ] && echo "changed_areas.sh: all cases pass"
exit $failed

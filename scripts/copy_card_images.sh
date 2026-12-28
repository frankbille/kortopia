#!/bin/sh
# Xcode build phase: puts the thumbnails of the cards in CardData in the app. The images are copyrighted, so they are kept outside the
# repo, and a Mac without them (as on GitHub) builds an app without them. Other branches may have added cards that this one doesn't know.
set -eu
thumbs="${KORTOPIA_SHARED:-"$HOME/Library/Application Support/Kortopia"}/thumbs"
[ -d "$thumbs" ] || exit 0
into="$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH/CardImages"
mkdir -p "$into"
changed=$(python3 -I - "$(dirname "$0")/../CardData" "$thumbs" "$into" <<'P'
import glob, json, os, shutil, sys
data, thumbs, into = sys.argv[1:]

def files(folder):
    """Size and time by name, without reading the files."""
    return {e.name: (e.stat().st_size, int(e.stat().st_mtime)) for e in os.scandir(folder)}

known = {}  # the name in the app -> the name in the folder
for path in glob.glob(glob.escape(data) + "/*/*.json"):
    with open(path, "rb") as f:
        for card in json.load(f)["cards"]:
            # The app finds a card's own picture by its id. "<id>.<source>" is one that isn't from TCGdex.
            for ref in [card["id"], *card["refs"]]:
                known[(card["id"] if ref.startswith(card["id"] + ".") else ref) + ".webp"] = ref + ".webp"
stats = files(thumbs)
wanted = {name: stats[ref] for name, ref in known.items() if ref in stats}
there = files(into)
old, new = there.keys() - wanted.keys(), [name for name, stat in wanted.items() if there.get(name) != stat]
for name in old:
    os.remove(os.path.join(into, name))
for name in new:
    shutil.copy2(os.path.join(thumbs, known[name]), os.path.join(into, name))
print(len(old) + len(new) or "")
P
)
# Xcode doesn't know about these files, so it would keep the old signature. A newer Info.plist makes it sign again.
[ -z "$changed" ] || touch "$TARGET_BUILD_DIR/$INFOPLIST_PATH"

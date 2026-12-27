#!/bin/sh
# Xcode build phase: puts the card thumbnails in the app. The images are copyrighted, so they are kept outside the repo, and a
# Mac without them (as on GitHub) builds an app without them.
set -eu
thumbs="$HOME/Library/Application Support/Kortopia/thumbs"
[ -d "$thumbs" ] || exit 0
into="$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH/CardImages"
mkdir -p "$into"
# Only what differs is copied, and listed.
changed=$(rsync -ai --delete --exclude=.DS_Store "$thumbs/" "$into/")
# Xcode doesn't know about these files, so it would keep the old signature. A newer Info.plist makes it sign again.
[ -z "$changed" ] || touch "$TARGET_BUILD_DIR/$INFOPLIST_PATH"

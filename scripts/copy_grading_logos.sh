#!/bin/sh
# Copies the grading companies' logos from the shared folder into the built app, one <code>.png per company,
# with their transparent background kept (scripts/render_logo.swift renders png, svg and pdf through NSImage).
# Run as a build phase after the resources are copied. The destination is emptied first, so a build without
# the folder, or with KORTOPIA_NO_LOGOS set, has no logos in it even when an earlier build did. Without logos
# the app writes the company's name as text on the label instead. Never fails the build.
set -eu

dest="$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH/grading-logos"
rm -rf "$dest"

[ -z "${KORTOPIA_NO_LOGOS+x}" ] || exit 0

logos="${KORTOPIA_SHARED:-$HOME/Library/Application Support/Kortopia}/grading-logos"
[ -d "$logos" ] || exit 0

mkdir -p "$dest"
# The build phase's SDK variables point at iOS; the renderer is a Mac program.
env -u SDKROOT -u SDK_NAME -u PLATFORM_NAME -u PLATFORM_DIR -u TARGET_PLATFORM_NAME \
    xcrun --sdk macosx swift "$SRCROOT/scripts/render_logo.swift" "$logos" "$dest" \
    || echo "copy_grading_logos: conversion failed" >&2

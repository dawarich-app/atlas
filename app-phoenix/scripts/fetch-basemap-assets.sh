#!/bin/sh
# Fetch the Protomaps fonts and sprites that PMTiles basemaps use into
# priv/basemap/ (served at /basemap), so a downloaded map renders without
# internet. Pinned to one basemaps-assets commit; a rerun with the same pin
# does nothing. Run from app-phoenix/ (`mix assets.setup` does).
set -eu

REV=028c18f713baecad011301ff7a69acc39bcc2ae7
DEST=priv/basemap

[ "$(cat "$DEST/.rev" 2>/dev/null)" = "$REV" ] && exit 0

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

git -C "$TMP" init -q
git -C "$TMP" fetch -q --depth 1 https://github.com/protomaps/basemaps-assets.git "$REV"
git -C "$TMP" checkout -q FETCH_HEAD

rm -rf "$DEST"
mkdir -p "$DEST/sprites"
# -L: the Devanagari stack symlinks its Latin ranges; copy real files.
cp -RL "$TMP/fonts" "$DEST/fonts"
cp -RL "$TMP/sprites/v4" "$DEST/sprites/v4"

test -f "$DEST/fonts/Noto Sans Regular/0-255.pbf"
test -f "$DEST/sprites/v4/light@2x.png"
echo "$REV" > "$DEST/.rev"

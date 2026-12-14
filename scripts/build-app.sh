#!/usr/bin/env bash
# Build Gijiroku.app into ./dist (release, ad-hoc signed).
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release --arch arm64
BIN="$(swift build -c release --arch arm64 --show-bin-path)/Gijiroku"

APP="dist/Gijiroku.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/worker"
cp "$BIN" "$APP/Contents/MacOS/Gijiroku"
cp scripts/Info.plist "$APP/Contents/Info.plist"
# Japanese is the source language (the keys); en.lproj has the English translations.
cp -R Resources/*.lproj "$APP/Contents/Resources/"
# Icons come from art/ via scripts/make-icons.swift: green normally, red while recording.
cp Resources/AppIcon.icns Resources/AppIcon-Recording.png "$APP/Contents/Resources/"

# The Python worker is shipped as source; uv builds its environment on first use
# (in ~/Library/Application Support/Gijiroku/worker-venv, never inside the bundle).
cp worker/pyproject.toml worker/uv.lock worker/.python-version worker/README.md "$APP/Contents/Resources/worker/"
cp -R worker/src "$APP/Contents/Resources/worker/src"
find "$APP/Contents/Resources/worker" -name "__pycache__" -type d -prune -exec rm -rf {} +

codesign --force --deep --sign - "$APP"
echo "Built $APP"

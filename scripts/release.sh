#!/usr/bin/env bash
# Build Gijiroku.app and pack it as dist/Gijiroku-<version>.zip for a GitHub release.
# Publishing is a separate, manual step (see the command printed at the end).
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" scripts/Info.plist)
python3 scripts/check-strings.py >/dev/null || { echo "Missing English translations: run python3 scripts/check-strings.py"; exit 1; }
./scripts/build-app.sh

ZIP="dist/Gijiroku-$VERSION.zip"
rm -f "$ZIP"
ditto -c -k --sequesterRsrc --keepParent dist/Gijiroku.app "$ZIP"
echo "Packed $ZIP"
shasum -a 256 "$ZIP"
echo
echo "To publish:"
echo "  git tag v$VERSION && git push origin v$VERSION"
echo "  gh release create v$VERSION $ZIP --title \"Gijiroku $VERSION\" --notes-file <notes.md>"

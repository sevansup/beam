#!/bin/bash
# Builds Beam.app and packages it for release:
#   dist/Beam-X.Y.Z.dmg  — drag-to-Applications disk image (for people)
#   dist/Beam-X.Y.Z.zip  — zipped app (used by Beam's built-in updater)
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION=$(cat VERSION)
./scripts/build.sh
rm -rf dist && mkdir -p dist/stage
ditto -c -k --keepParent build/Beam.app "dist/Beam-$VERSION.zip"

cp -R build/Beam.app dist/stage/
ln -s /Applications dist/stage/Applications
hdiutil create -volname "Beam $VERSION" -srcfolder dist/stage -ov -format UDZO "dist/Beam-$VERSION.dmg" >/dev/null
rm -rf dist/stage
echo "Packaged:"; ls -lh dist

#!/bin/bash
# Publishes a new version to everyone who has the app (automatic updates read from this repo on GitHub).
#
#   ./release.sh "What changed"            bumps BUILD by one, keeps VERSION
#   ./release.sh "What changed" 1.1        bumps BUILD and sets VERSION to 1.1
#
# Steps: build (universal, --no-install), zip the bundle to updates/Artifact-Hub.zip, write
# updates/latest.json, install the new build locally, commit everything and push to origin/main.
# Every running copy checks latest.json on launch and every six hours, downloads the zip, installs it
# and offers to relaunch. The commit must land on GitHub for that to happen: check that the push succeeded.
set -euo pipefail
cd "$(dirname "$0")"
NOTES="${1:?usage: ./release.sh \"release notes\" [version]}"
if [ -n "${2:-}" ]; then echo "$2" > VERSION; fi
VERSION="$(tr -d '[:space:]' < VERSION)"
BUILD=$(( $(tr -d '[:space:]' < BUILD) + 1 ))
echo "$BUILD" > BUILD
echo "building version $VERSION build $BUILD ..." >&2

APP="$(./build.sh --no-install)"
mkdir -p updates
rm -f updates/Artifact-Hub.zip
ditto -c -k --keepParent "$APP" updates/Artifact-Hub.zip
# Notes go through python so quotes and newlines are escaped as JSON requires.
python3 - "$VERSION" "$BUILD" "$NOTES" > updates/latest.json <<'PY'
import json, sys
print(json.dumps({
    "version": sys.argv[1],
    "build": int(sys.argv[2]),
    "url": "https://raw.githubusercontent.com/kdj99532/Artifact-Hub/main/updates/Artifact-Hub.zip",
    "notes": sys.argv[3],
}, indent=2))
PY

# Install the same build here, so this Mac never lags behind.
DEST="/Applications/Artifact Hub.app"
rm -rf "$DEST"
ditto "$APP" "$DEST"
rm -rf "$(dirname "$APP")"

git add VERSION BUILD updates/latest.json updates/Artifact-Hub.zip
git add -A .
git commit -m "Release $VERSION (build $BUILD): $NOTES"
git push origin main
echo "released $VERSION build $BUILD; running copies pick it up within six hours or at their next launch" >&2

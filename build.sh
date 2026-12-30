#!/bin/bash
# Builds Artifact Hub.app from ArtifactHub.swift and installs it.
#
#   ./build.sh                 build + install to /Applications/Artifact Hub.app
#   ./build.sh --no-install    build only; prints the path of the finished bundle (used by release.sh)
#
# Universal (arm64 + x86_64) so the same bundle runs on an Intel Mac and an Apple Silicon one.
# Ad-hoc signed with a fixed bundle id, which is what keeps the claude.ai sign-in (WebKit's website
# data store) between launches. Version and build number come from the VERSION and BUILD files.
set -euo pipefail
cd "$(dirname "$0")"
VERSION="$(tr -d '[:space:]' < VERSION)"
BUILD="$(tr -d '[:space:]' < BUILD)"
INSTALL_DIR="/Applications"

# Built in a scratch folder: the project folder may sync with iCloud and pick up Finder attributes that
# codesign refuses (the same reason Float builds outside its folder).
WORK="$(mktemp -d)"
APP="$WORK/Artifact Hub.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
# Both slices compile at once; each takes a few minutes on this Mac.
SRC=(ArtifactHub.swift CalendarService.swift Planner.swift)
FRAMEWORKS=(-framework Cocoa -framework WebKit -framework Carbon -framework ServiceManagement -framework SwiftUI -framework EventKit)
swiftc -O -target x86_64-apple-macosx12.0 -o "$WORK/x86_64" "${SRC[@]}" "${FRAMEWORKS[@]}" &
swiftc -O -target arm64-apple-macosx12.0 -o "$WORK/arm64" "${SRC[@]}" "${FRAMEWORKS[@]}" &
wait
lipo -create "$WORK/x86_64" "$WORK/arm64" -output "$APP/Contents/MacOS/Artifact Hub"

# App icon: "To Do" on a diagonal, Gator orange on Gator blue (make_icon.swift).
# Built as an Icon Composer .icon with the SAME blue fill for the dark appearance: with the system icon
# style set to Dark, macOS 26 greys out any icon without its own dark variant. Falls back to a classic
# .icns if actool is unavailable.
mkdir -p "$WORK/AppIcon.icon/Assets"
swift make_icon.swift --layer "$WORK/AppIcon.icon/Assets/todo.png"
BLUE="srgb:0.00000,0.12941,0.64706,1.00000"
cat > "$WORK/AppIcon.icon/icon.json" <<JSON
{
  "fill-specializations" : [
    { "value" : { "solid" : "$BLUE" } },
    { "appearance" : "dark", "value" : { "solid" : "$BLUE" } }
  ],
  "groups" : [
    { "layers" : [ { "image-name" : "todo.png", "name" : "todo" } ],
      "shadow" : { "kind" : "none", "opacity" : 0 },
      "specular" : false,
      "translucency" : { "enabled" : false, "value" : 0 } }
  ],
  "supported-platforms" : { "squares" : [ "macOS" ] }
}
JSON
if ! xcrun actool "$WORK/AppIcon.icon" --compile "$APP/Contents/Resources" --platform macosx \
  --minimum-deployment-target 12.0 --app-icon AppIcon --output-partial-info-plist "$WORK/partial.plist" \
  --output-format human-readable-text --errors --warnings > "$WORK/actool.log"; then
  echo "actool failed, using a classic .icns instead:" >&2; cat "$WORK/actool.log" >&2
  swift make_icon.swift "$WORK/AppIcon.iconset"
  iconutil -c icns "$WORK/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"
fi

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>Artifact Hub</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleIconName</key><string>AppIcon</string>
  <key>CFBundleIdentifier</key><string>com.kaelin.artifacthub</string>
  <key>CFBundleName</key><string>Artifact Hub</string>
  <key>CFBundleDisplayName</key><string>Artifact Hub</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD</string>
  <key>LSMinimumSystemVersion</key><string>12.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSMicrophoneUsageDescription</key><string>Web pages you open in Artifact Hub can record audio when you start them.</string>
  <key>NSCameraUsageDescription</key><string>Web pages you open in Artifact Hub can use the camera when you start it.</string>
  <key>NSCalendarsUsageDescription</key><string>Artifact Hub shows your calendar events alongside your tasks on the daily timeline.</string>
  <key>NSCalendarsFullAccessUsageDescription</key><string>Artifact Hub shows your calendar events alongside your tasks on the daily timeline.</string>
</dict>
</plist>
PLIST
xattr -cr "$APP"
codesign --force --sign - "$APP"
rm -f "$WORK/x86_64" "$WORK/arm64"

if [ "${1:-}" = "--no-install" ]; then
  echo "$APP"
  exit 0
fi
DEST="$INSTALL_DIR/Artifact Hub.app"
rm -rf "$DEST"
ditto "$APP" "$DEST"
rm -rf "$WORK"
echo "built $DEST  (version $VERSION, build $BUILD)" >&2

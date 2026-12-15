#!/bin/bash
set -euo pipefail
source_dir="$(cd "$(dirname "$0")" && pwd)"
destination="${1:-$source_dir/dist}"
mkdir -p "$destination"
destination="$(cd "$destination" && pwd)"
cd "$source_dir"
arch="$(uname -m)"
staging="$(mktemp -d)"
trap 'rm -rf "$staging"' EXIT
mkdir -p "$staging/apps"
swiftc -O -target "$arch-apple-macosx15.0" -parse-as-library FEILE.swift FileActions.swift GridInput.swift -o "$staging/FEILE"
swiftc Icon.swift -o "$staging/render-icon"

for slot in A B C; do
    app="$staging/apps/素材查看 ${slot}.app"
    iconset="$staging/${slot}.iconset"
    mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$iconset"
    cp "$staging/FEILE" "$app/Contents/MacOS/FEILE"
    "$staging/render-icon" "$slot" "$iconset"
    iconutil -c icns "$iconset" -o "$app/Contents/Resources/Workspace.icns"
    cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
    <key>CFBundleExecutable</key><string>FEILE</string>
    <key>CFBundleIdentifier</key><string>com.feile.ImageManager.$slot</string>
    <key>CFBundleName</key><string>素材查看 $slot</string>
    <key>CFBundleDisplayName</key><string>素材查看 $slot</string>
    <key>CFBundleIconFile</key><string>Workspace.icns</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.3.3</string>
    <key>CFBundleVersion</key><string>6</string>
    <key>FEILEWorkspace</key><string>$slot</string>
    <key>LSMinimumSystemVersion</key><string>15.0</string>
    <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
    codesign --force --sign - "$app"
    codesign --verify --strict "$app"
done

ln -s /Applications "$staging/apps/Applications"
hdiutil create -ov -format UDZO -volname "FEILE 素材查看 ABC" -srcfolder "$staging/apps" \
    "$destination/FEILE_ImageManager_0.3.3_macOS_${arch}_ABC.dmg"

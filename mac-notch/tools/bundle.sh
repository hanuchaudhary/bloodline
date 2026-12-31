#!/bin/sh
# Builds "build/Notch Swift.app": release binary, resources, Info.plist, icon, ad hoc signature.
set -eu
cd "$(dirname "$0")/.."

app="build/Notch Swift.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"

swift build -c release --product Notch
bin=$(swift build -c release --show-bin-path)
cp "$bin/Notch" "$app/Contents/MacOS/Notch"
# Bundle.module looks here first in an app.
cp -R "$bin"/*.bundle "$app/Contents/Resources/"

cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleName</key><string>Notch Swift</string>
	<key>CFBundleDisplayName</key><string>Notch Swift</string>
	<key>CFBundleIdentifier</key><string>dev.notch.swift</string>
	<key>CFBundleExecutable</key><string>Notch</string>
	<key>CFBundleIconFile</key><string>Notch</string>
	<key>CFBundlePackageType</key><string>APPL</string>
	<key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
	<key>CFBundleShortVersionString</key><string>0.1.0</string>
	<key>CFBundleVersion</key><string>1</string>
	<key>LSMinimumSystemVersion</key><string>26.0</string>
	<key>LSUIElement</key><true/>
	<key>NSHighResolutionCapable</key><true/>
	<key>NSBluetoothAlwaysUsageDescription</key><string>Notch uses this to show and control your earbuds.</string>
	<key>NSAppleEventsUsageDescription</key><string>Notch uses this to bring the right terminal tab to the front when you click a session.</string>
</dict>
</plist>
PLIST
plutil -lint "$app/Contents/Info.plist"

icon=build/Notch.iconset
rm -rf "$icon"
mkdir -p "$icon"
osascript -l JavaScript tools/icon.js "$icon/icon_512x512@2x.png"
for s in 16 32 128 256 512; do
	sips -z $s $s "$icon/icon_512x512@2x.png" --out "$icon/icon_${s}x${s}.png" >/dev/null
done
for s in 16 32 128 256; do
	d=$((s * 2))
	sips -z $d $d "$icon/icon_512x512@2x.png" --out "$icon/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$icon" -o "$app/Contents/Resources/Notch.icns"
rm -rf "$icon"

codesign --force --sign - "$app"
codesign --verify --strict --verbose=2 "$app"
echo "$app"

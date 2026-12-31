#!/bin/sh
# Builds build/Bloodline.app: release binary, Info.plist, icon, ad hoc signature.
set -eu
cd "$(dirname "$0")/.."
PATH="$HOME/.blood/bin:$PATH"

app=build/Bloodline.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"

blood build notch.main --release -o "$app/Contents/MacOS/Bloodline"

cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleName</key><string>Bloodline</string>
	<key>CFBundleDisplayName</key><string>Bloodline</string>
	<key>CFBundleIdentifier</key><string>dev.bloodline.app</string>
	<key>CFBundleExecutable</key><string>Bloodline</string>
	<key>CFBundleIconFile</key><string>Bloodline</string>
	<key>CFBundlePackageType</key><string>APPL</string>
	<key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
	<key>CFBundleShortVersionString</key><string>1.0.0</string>
	<key>CFBundleVersion</key><string>1</string>
	<key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
	<key>LSMinimumSystemVersion</key><string>15.0</string>
	<key>LSUIElement</key><true/>
	<key>NSHighResolutionCapable</key><true/>
	<key>NSAppleEventsUsageDescription</key><string>Bloodline uses this to bring the right terminal tab to the front when you click a session.</string>
	<key>NSBluetoothAlwaysUsageDescription</key><string>Bloodline uses this to show and control your earbuds.</string>
</dict>
</plist>
PLIST
plutil -lint "$app/Contents/Info.plist"

icon=build/Bloodline.iconset
rm -rf "$icon"
mkdir -p "$icon"
swift tools/icon.swift "$icon/icon_512x512@2x.png"
for s in 16 32 128 256 512; do
	sips -z $s $s "$icon/icon_512x512@2x.png" --out "$icon/icon_${s}x${s}.png" >/dev/null
done
for s in 16 32 128 256; do
	d=$((s * 2))
	sips -z $d $d "$icon/icon_512x512@2x.png" --out "$icon/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$icon" -o "$app/Contents/Resources/Bloodline.icns"
rm -rf "$icon"

codesign --force --sign - "$app"
codesign --verify --strict --verbose=2 "$app"
echo "$app"

#!/bin/bash
# Builds TeclaApp in release mode and wraps it in build/Tecla.app (ad hoc signed).
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release --product TeclaApp
BIN_DIR="$(swift build -c release --show-bin-path)"

# Version and build: one place, also read by the core's `--version` (AppVersion.swift).
VERSION_FILE=Sources/TeclaApp/Platform/AppVersion.swift
VERSION="$(sed -n 's/^ *static let version = "\(.*\)"$/\1/p' "$VERSION_FILE")"
BUILD="$(sed -n 's/^ *static let build = "\(.*\)"$/\1/p' "$VERSION_FILE")"
if [[ -z $VERSION || -z $BUILD ]]; then
    echo "No se pudo leer la versión de $VERSION_FILE" >&2
    exit 1
fi

APP="build/Tecla.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN_DIR/TeclaApp" "$APP/Contents/MacOS/Tecla"
mkdir -p "$APP/Contents/Resources"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>local.tecla.Tecla</string>
    <key>CFBundleName</key><string>Tecla</string>
    <key>CFBundleDisplayName</key><string>Tecla</string>
    <key>CFBundleExecutable</key><string>Tecla</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleVersion</key><string>$BUILD</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleDevelopmentRegion</key><string>es</string>
    <key>CFBundleLocalizations</key>
    <array>
        <string>en</string>
        <string>es</string>
        <string>pt-BR</string>
        <string>zh-Hans</string>
        <string>ja</string>
    </array>
    <key>CFBundleAllowMixedLocalizations</key><true/>
    <key>LSUIElement</key><true/>
    <key>LSMinimumSystemVersion</key><string>15.0</string>
</dict>
</plist>
PLIST

# Stable designated requirement (bundle id, not the ad-hoc cdhash), so the Input Monitoring
# permission survives rebuilds instead of having to be granted again after each one.
codesign --force --sign - -r='designated => identifier "local.tecla.Tecla"' "$APP"
echo "Listo: $APP"

#!/bin/bash
# Renders the app icon and packs it as Resources/AppIcon.icns (run after editing make-icon.swift).
set -euo pipefail
cd "$(dirname "$0")/.."
WORK="$(mktemp -d)"
swift scripts/make-icon.swift "$WORK/icon-1024.png"
SET="$WORK/AppIcon.iconset"
mkdir -p "$SET"
for s in 16 32 128 256 512; do
  sips -z $s $s "$WORK/icon-1024.png" --out "$SET/icon_${s}x${s}.png" >/dev/null
  d=$((s * 2))
  sips -z $d $d "$WORK/icon-1024.png" --out "$SET/icon_${s}x${s}@2x.png" >/dev/null
done
mkdir -p Resources
iconutil -c icns "$SET" -o Resources/AppIcon.icns
cp "$WORK/icon-1024.png" Resources/AppIcon-1024.png
rm -rf "$WORK"
echo "Listo: Resources/AppIcon.icns"

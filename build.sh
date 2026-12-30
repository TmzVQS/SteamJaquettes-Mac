#!/bin/bash
# Construit « Steam Jaquettes.app » dans ./dist et la signe.
set -euo pipefail
cd "$(dirname "$0")"

CONFIG="${1:-release}"
APP="dist/Steam Jaquettes.app"
[ "$CONFIG" = "release" ] || APP="dist/debug/Steam Jaquettes.app"

echo "▸ Compilation ($CONFIG)…"
swift build -c "$CONFIG" --product SteamJaquettes
BIN="$(swift build -c "$CONFIG" --show-bin-path)/SteamJaquettes"

echo "▸ Assemblage du bundle…"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/SteamJaquettes"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>                  <string>Steam Jaquettes</string>
    <key>CFBundleDisplayName</key>           <string>Steam Jaquettes</string>
    <key>CFBundleExecutable</key>            <string>SteamJaquettes</string>
    <key>CFBundleIdentifier</key>            <string>com.steamjaquettes.app</string>
    <key>CFBundleVersion</key>               <string>1.0.2</string>
    <key>CFBundleShortVersionString</key>    <string>1.0.2</string>
    <key>CFBundlePackageType</key>           <string>APPL</string>
    <key>CFBundleIconFile</key>              <string>AppIcon</string>
    <key>CFBundleDevelopmentRegion</key>     <string>fr</string>
    <key>CFBundleLocalizations</key>         <array><string>fr</string></array>
    <key>LSMinimumSystemVersion</key>        <string>14.0</string>
    <key>LSApplicationCategoryType</key>     <string>public.app-category.utilities</string>
    <key>NSHighResolutionCapable</key>       <true/>
    <key>NSHumanReadableCopyright</key>      <string>TmzVQS, GPL-3.0</string>
    <key>NSRemovableVolumesUsageDescription</key> <string>Pour trouver les jeux rangés sur un disque externe.</string>
</dict>
</plist>
PLIST

# Les chemins des fichiers sources de ce Mac n'ont rien à faire dans l'app.
[ "$CONFIG" = "release" ] && strip -S "$APP/Contents/MacOS/SteamJaquettes" 2>/dev/null

# Signée avec le certificat local s'il existe (./signing-cert.sh le crée) : la
# mise à jour intégrée n'installe qu'une version signée comme celle en place.
IDENTITY="-"
if security find-identity -p codesigning 2>/dev/null | grep -q "TmzVQS Local Signing"; then
    IDENTITY="TmzVQS Local Signing"
fi
echo "▸ Signature ($IDENTITY)…"
codesign --force --sign "$IDENTITY" "$APP" 2>/dev/null

echo "✓ $APP prêt"

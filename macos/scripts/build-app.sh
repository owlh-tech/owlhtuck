#!/bin/zsh
# Bygger och signerar .build/OwlhTuck.app. Används av make-app.sh (installera här) och package.sh (.dmg).
#   scripts/build-app.sh VERSION [flaggor till swift build]
# VERSION "dev" är ett lokalt bygge: appen visar dev-ÅÅÅÅ.MM.DD och uppdateringskollen jämför inte med den.
set -euo pipefail
cd "$(dirname "$0")/.."

ID=com.owlhtuck.OwlhTuck
VERSION=${1:?version saknas}
shift
BUILD=$(date +%Y.%m.%d)
[[ $VERSION == dev ]] && VERSION=dev-$BUILD
APP=.build/OwlhTuck.app

swift build -c release "$@"
BIN=$(swift build -c release "$@" --show-bin-path)

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/OwlhTuck" "$APP/Contents/MacOS/OwlhTuck"
cp Sources/StashApp/Resources/*.png "$APP/Contents/Resources/"
# Översättningarna, samma filer som Windows (i18n/README.md). Bara språkfilerna, inte verktygen.
mkdir -p "$APP/Contents/Resources/i18n"
cp ../i18n/*.json "$APP/Contents/Resources/i18n/"

# Appikonen: alla storlekar macOS vill ha, ur assets/AppIcon.png (1024 px).
ICONSET=.build/AppIcon.iconset
rm -rf "$ICONSET"; mkdir -p "$ICONSET"
for SZ in 16 32 128 256 512; do
    sips -z $SZ $SZ assets/AppIcon.png --out "$ICONSET/icon_${SZ}x${SZ}.png" >/dev/null
    sips -z $((SZ * 2)) $((SZ * 2)) assets/AppIcon.png --out "$ICONSET/icon_${SZ}x${SZ}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>OwlhTuck</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleIdentifier</key><string>$ID</string>
    <key>CFBundleName</key><string>OwlhTuck</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$BUILD</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
EOF
# Ad hoc-signatur knyter Hjälpmedel-behörigheten till bygget: varje ny build tappar den tyst.
# Ett stabilt lokalt certifikat ger samma identitet varje gång. Saknas det: ad hoc som förut.
CERT="OwlhTuck Local Signing"
# Certifikat skapat innan appen bytte namn duger lika bra.
for OLDCERT in "OwlhTuc Local Signing" "Owlhstash Local Signing"; do
    security find-identity -p codesigning | grep -q "\"$CERT\"" || CERT=$OLDCERT
done
if security find-identity -p codesigning | grep -q "\"$CERT\""; then
    codesign --force --sign "$CERT" --identifier "$ID" "$APP"
else
    echo "Varning: certifikatet \"$CERT\" saknas, signerar ad hoc. Hjälpmedel måste beviljas igen efter varje bygge."
    codesign --force --sign - --identifier "$ID" "$APP"
fi

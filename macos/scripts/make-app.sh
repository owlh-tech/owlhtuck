#!/bin/zsh
# Bygger OwlhTuck.app (release), installerar den i Program och startar den.
# Kör igen efter ändringar i koden: den gamla appen ersätts.
set -euo pipefail
cd "$(dirname "$0")/.."

ID=com.owlhtuck.OwlhTuck
VERSION=$(date +%Y.%m.%d)
APP=.build/OwlhTuck.app

swift build -c release

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/OwlhTuck "$APP/Contents/MacOS/OwlhTuck"
cp Sources/StashApp/Resources/*.png "$APP/Contents/Resources/"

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
    <key>CFBundleVersion</key><string>$VERSION</string>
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

# Program om det går att skriva dit, annars ~/Program.
DEST=/Applications
[[ -w $DEST ]] || { DEST=$HOME/Applications; mkdir -p "$DEST"; }

pkill -x OwlhTuck || true
pkill -x OwlhTuc || true          # appens gamla namn
pkill -x Owlhstash || true
pkill -x Sidestash || true
sleep 0.5

# Första gången följer inställningar och stashar med från en tidigare domän: appen när den hette
# OwlhTuc, Owlhstash eller Sidestash, annars körd från repot. Inloggningsobjektet registreras om av den nya appen.
if ! defaults read "$ID" >/dev/null 2>&1; then
    for OLD in com.owlhtuc.OwlhTuc com.owlhstash.Owlhstash com.sidestash.Sidestash OwlhTuck OwlhTuc Owlhstash Sidestash; do
        if defaults read "$OLD" >/dev/null 2>&1; then
            defaults export "$OLD" - | defaults import "$ID" -
            defaults delete "$ID" loginItemOffered 2>/dev/null || true
            break
        fi
    done
fi
rm -rf "$DEST/Sidestash.app" "$DEST/Owlhstash.app" "$DEST/OwlhTuc.app"

rm -rf "$DEST/OwlhTuck.app"
cp -R "$APP" "$DEST/"
open "$DEST/OwlhTuck.app"
echo "Installerad: $DEST/OwlhTuck.app"

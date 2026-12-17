#!/bin/zsh
# Bygger dist/OwlhTuck-VERSION.dmg för både Apple silicon och Intel: öppna, dra appen till Program.
#   scripts/package.sh VERSION      (som taggen utan v, t.ex. 0.2.0; uppdateringskollen jämför med den)
# Inte notariserad än: den som laddar ner den måste välja "Öppna ändå" första gången (LÄS MIG i avbilden).
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION=${1:?version saknas, t.ex. 0.2.0}
STAGE=.build/dmg
DMG=dist/OwlhTuck-$VERSION.dmg

scripts/build-app.sh "$VERSION" --arch arm64 --arch x86_64
codesign --verify --strict .build/OwlhTuck.app

rm -rf "$STAGE"; mkdir -p "$STAGE" dist
cp -R .build/OwlhTuck.app "$STAGE/"
ln -s /Applications "$STAGE/Applications"
cat > "$STAGE/LÄS MIG - READ ME.txt" <<EOF
SVENSKA
1. Dra OwlhTuck till Applications (Program).
2. Öppna OwlhTuck därifrån. macOS stoppar den första gången: klicka Klar.
3. Systeminställningar > Integritet och säkerhet, längst ner: "Öppna ändå".
4. Slå på OwlhTuck under Hjälpmedel när den ber om det.

ENGLISH
1. Drag OwlhTuck to Applications.
2. Open it from there. macOS blocks it the first time: click Done.
3. System Settings > Privacy & Security, at the bottom: "Open Anyway".
4. Switch OwlhTuck on under Accessibility when it asks.
EOF
rm -f "$DMG"
hdiutil create -quiet -volname OwlhTuck -srcfolder "$STAGE" -format UDZO "$DMG"
echo "Klar: macos/$DMG"

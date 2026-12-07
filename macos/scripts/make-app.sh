#!/bin/zsh
# Bygger OwlhTuck.app (release), installerar den i Program och startar den.
# Kör igen efter ändringar i koden: den gamla appen ersätts.
set -euo pipefail
cd "$(dirname "$0")/.."

ID=com.owlhtuck.OwlhTuck
APP=.build/OwlhTuck.app
scripts/build-app.sh "$(date +%Y.%m.%d)"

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

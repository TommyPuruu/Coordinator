#!/bin/zsh
# Compila Coordinator in Release e crea Coordinator.dmg accanto alla cartella del codice.
# Firma generica: nome, certificato, percorsi e versione del Mac non entrano nell'app. Se ne trova uno, si ferma.
set -e -o pipefail
cd "${0:A:h}" && source Tools/env.sh
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
OUT="${0:A:h:h}/Coordinator.dmg"
xcodebuild -project Coordinator.xcodeproj -scheme Coordinator -configuration Release -destination "generic/platform=macOS" ARCHS=arm64 \
  -derivedDataPath "$TMP/build" CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= build > "$TMP/log" || { grep "error:" "$TMP/log"; exit 1; }
BUILT="$TMP/build/Build/Products/Release/Coordinator.app"
mkdir "$TMP/dmg"; APP="$TMP/dmg/Coordinator.app"
ditto --noextattr --noacl "$BUILT" "$APP"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$BUILT" 2>/dev/null || true

strip -S -x "$APP/Contents/MacOS/Coordinator" 2>/dev/null
plutil -remove BuildMachineOSBuild "$APP/Contents/Info.plist"
codesign --force --options runtime --timestamp=none --sign - "$APP/Contents/Helpers/typst" 2>/dev/null
codesign --force --options runtime --timestamp=none --entitlements Tools/Coordinator.entitlements --sign - "$APP" 2>/dev/null
codesign --verify --deep --strict "$APP"

FOUND=0
for WORD in "$HOME" "/Volumes/" "/private/var/folders" "$USER" "$(id -F)" "$DEVELOPMENT_TEAM" "Apple Development" "$(git config --global user.email || true)" "$(scutil --get ComputerName || true)" "$(scutil --get LocalHostName || true)"; do
  [[ -n "$WORD" ]] || continue
  # Typst è il programma ufficiale, non compilato qui: cita per nome chi ha scritto le sue librerie.
  if grep -rlaiF --exclude=typst -- "$WORD" "$APP" || grep -laF -- "$HOME" "$APP/Contents/Helpers/typst"; then FOUND=1; fi
done
(( FOUND == 0 )) || { echo "Dato personale nell'app: DMG non creato." >&2; exit 1; }

ln -s /Applications "$TMP/dmg/Applicazioni"
rm -f "$OUT"
hdiutil create -volname Coordinator -fs HFS+ -srcfolder "$TMP/dmg" -ov -format UDZO "$OUT" >/dev/null
echo "DMG: $OUT"

#!/bin/zsh
# Apre Coordinator con l'archivio dimostrativo in ../Prova, separato dalle note personali. Lo crea se manca.
cd "${0:A:h}"
DATA="${PWD:h}/Prova"
APP=../Coordinator.app; [[ -d $APP ]] || APP=/Applications/Coordinator.app
if [[ ! -f "$DATA/library.json" ]]; then
  MEDIA="$PWD/build.noindex/media"; mkdir -p "$MEDIA"
  sips -s format png $APP/Contents/Resources/AppIcon.icns --out "$MEDIA/immagine.png" -Z 512 >/dev/null
  echo "Un file di testo allegato alla nota." > "$MEDIA/documento.txt"
  say -o "$MEDIA/audio.m4a" "Questa è una registrazione di prova." || exit 1
  export TEST_RUNNER_COORDINATOR_SHOWCASE="$DATA" TEST_RUNNER_COORDINATOR_MEDIA="$MEDIA"
  ONLY=1 ./build.sh test > build.noindex/showcase.log || { grep -E "error:" build.noindex/showcase.log; exit 1; }
fi
[[ -n "$NO_OPEN" ]] || open -n --env COORDINATOR_DATA="$DATA" $APP

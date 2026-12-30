#!/bin/bash
# Produto de desenvolvimento sem assinatura. A instalação em aparelho é uma etapa separada.
set -euo pipefail
cd "$(dirname "$0")/.."
python3 Scripts/conferir_estrutura.py
command -v xcodebuild >/dev/null 2>&1 || { printf '%s\n' 'Use um Mac com o Xcode completo.' >&2; exit 2; }
xcodebuild -quiet -project JARVIS.xcodeproj -scheme JARVIS -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath "$PWD/.build/Device" \
  CODE_SIGNING_ALLOWED=NO build
result="$PWD/.build/Device/Build/Products/Release-iphoneos/JARVIS.app"
test -s "$result/JARVIS"
printf 'Produto criado em %s\n' "$result"

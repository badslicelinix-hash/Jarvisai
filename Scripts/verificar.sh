#!/bin/bash
# Verificação local. Não faz upload, não instala em iPhone e não usa credenciais.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
python3 Scripts/conferir_estrutura.py

if ! command -v swift >/dev/null 2>&1; then
    printf '%s\n' 'Swift não está no PATH. Instale o Xcode no Mac para compilar o app.' >&2
    exit 2
fi
swift test

if [[ "$#" -gt 0 && "$1" == "--somente-nucleo" ]]; then
    exit 0
fi
if ! command -v xcodebuild >/dev/null 2>&1; then
    printf '%s\n' 'Falta o Xcode completo. Os testes do núcleo terminaram, o app iOS não foi compilado.' >&2
    exit 2
fi

xcodebuild -version
xcodebuild -project JARVIS.xcodeproj -list
project=(-project JARVIS.xcodeproj -scheme JARVIS -configuration Debug -derivedDataPath "$PWD/.build/Xcode")
xcodebuild "${project[@]}" -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build

if [[ "$#" -gt 0 && "$1" == "--compilar" ]]; then
    exit 0
fi

bash Scripts/testes_ios.sh

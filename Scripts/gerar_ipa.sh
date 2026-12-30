#!/bin/bash
# Compila o destino real de iPhone e só então empacota. Não gera certificados.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "$(uname -s)" != Darwin ]] || ! command -v xcrun >/dev/null || ! command -v xcodebuild >/dev/null; then
    printf '%s\n' 'A criação do IPA requer macOS e Xcode completo.' >&2
    exit 2
fi
./Scripts/compilar_sem_assinatura.sh
app="$PWD/.build/Device/Build/Products/Release-iphoneos/JARVIS.app"
test -s "$app/JARVIS"
test -f "$app/Info.plist"
test ! -e "$app/embedded.mobileprovision"
/usr/libexec/PlistBuddy -c 'Print CFBundleSupportedPlatforms:0' "$app/Info.plist" | grep -Fxq iPhoneOS
xcrun lipo -verify_arch arm64 "$app/JARVIS"
xcrun vtool -show-build "$app/JARVIS" | grep -Eq 'platform[[:space:]]+IOS[[:space:]]*$'
mkdir -p "$PWD/dist"
work="$(mktemp -d "$PWD/.build/IPA-XXXXXX")"
mkdir "$work/Payload"
ditto "$app" "$work/Payload/JARVIS.app"
(
    cd "$work"
    /usr/bin/zip -qry -y JARVIS.ipa Payload
    unzip -tq JARVIS.ipa
)
python3 Scripts/validar_ipa.py "$work/JARVIS.ipa"
mv "$work/JARVIS.ipa" "$PWD/dist/JARVIS.ipa"
shasum -a 256 dist/JARVIS.ipa > dist/JARVIS.ipa.sha256
printf 'IPA sem assinatura gerado em %s/dist/JARVIS.ipa\n' "$PWD"
printf '%s\n' 'Assine com identidade e perfil válidos antes da instalação no iPhone.'

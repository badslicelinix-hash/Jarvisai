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

device="${JARVIS_SIMULATOR_UDID:-}"
if [[ -z "$device" ]]; then
    device="$(xcrun simctl list devices available --json | python3 -c '
import json, re, sys
candidates = []
for runtime, devices in json.load(sys.stdin)["devices"].items():
    version = re.search(r"iOS-(\d+)-(\d+)", runtime)
    if not version or int(version.group(1)) < 17:
        continue
    for item in devices:
        if item.get("isAvailable", True) and "iPhone" in item["name"]:
            candidates.append((item["name"] == "iPhone 14 Plus", item["state"] == "Booted",
                int(version.group(1)), int(version.group(2)), item["udid"]))
print(max(candidates)[-1] if candidates else "")
')"
fi
if [[ -z "$device" ]]; then
    printf '%s\n' 'Nenhum simulador de iPhone com iOS 17 ou superior instalado. Baixe um runtime em Xcode › Settings › Components.' >&2
    exit 3
fi
printf 'Simulador escolhido: %s\n' "$device"
xcodebuild "${project[@]}" -destination "platform=iOS Simulator,id=$device" -parallel-testing-enabled NO test

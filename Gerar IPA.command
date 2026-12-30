#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
bash Scripts/gerar_ipa.sh
open -R dist/JARVIS.ipa

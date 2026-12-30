#!/bin/bash
# Publica somente linhas de diagnóstico do compilador e o resultado do empacotamento.
set -euo pipefail
log="$(mktemp)"
if "$@" 2>&1 | tee "$log" ; then
  exit 0
else
  code="$?"
fi
python3 - "$log" <<'PY'
from pathlib import Path
import os, sys
lines = Path(sys.argv[1]).read_text(errors="replace").splitlines()
issues = list(dict.fromkeys(x.strip() for x in lines if any(
    term in x.lower() for term in ("error:", "fatal error", "assertion failed", "valueerror:", "traceback", "failed ("))))
if not issues:
    issues = [x for x in lines[-14:] if len(x) <= 450]
def quote(text):
    return text.replace("%", "%25").replace("\n", "%0A").replace("\r", "%0D")
for line in issues[:38]:
    print("::error::" + quote(line.replace(os.getcwd() + "/", "")[:600]))
if "GITHUB_STEP_SUMMARY" in os.environ:
    with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as f:
        print("### Diagnóstico da compilação\n\n~~~text", file=f)
        for line in issues[:38]:
            print(line[:600], file=f)
        print("~~~", file=f)
PY
exit "$code"

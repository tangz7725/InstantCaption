#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "${TARGET_ARCH:-$(uname -m)}" == x86_64 ]]; then
  bash scripts/intel-deps.sh
  # Dictation assets are installed on demand for the selected language.
  exec bash scripts/build.sh
fi
bash scripts/fetch.sh
swiftc -module-cache-path .deps/cache Sources/Assets.swift scripts/installSpeech.swift -o .deps/assets
.deps/assets
bash scripts/build.sh

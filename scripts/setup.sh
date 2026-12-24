#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
bash scripts/fetch.sh
swiftc -module-cache-path .deps/cache Sources/Assets.swift scripts/installSpeech.swift -o .deps/assets
.deps/assets
bash scripts/build.sh

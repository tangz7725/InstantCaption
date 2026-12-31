#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
lib="${1:-即时字幕-Intel.app}/Contents/Frameworks"
mkdir -p .build
clang++ -target x86_64-apple-macosx26.0 -std=c++20 -O2 \
  -I.deps/intel/llama-src/include -I.deps/intel/llama-src/ggml/include -I.deps/intel/ort/include \
  Tests/IntelRecovery.cpp -L"$lib" -lllama.1 -lggml.1 -lggml-base.1 -lggml-cpu.1 -lonnxruntime \
  -Xlinker -rpath -Xlinker "$(cd "$lib" && pwd)" -o .build/intel-recovery
.build/intel-recovery "$HOME/Library/Application Support/InstantCaption-Intel/Models/Hy-MT2-1.8B-Q4_K_M.gguf"

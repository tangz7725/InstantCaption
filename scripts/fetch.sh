#!/bin/bash
set -euo pipefail
mkdir -p .deps/comparison/bin .deps/ort .deps/llama-src Models
fetch() {
  [ -s "$2" ] || { curl -q --proto "=https" --proto-redir "=https" --connect-timeout 20 -C - --speed-limit 10000 --speed-time 25 --retry 4 --retry-all-errors -fsSL "$1" -o "$2.part" && mv "$2.part" "$2"; }
}
fetch https://huggingface.co/tencent/Hy-MT2-1.8B-GGUF/resolve/6c541cd9ceb0f6ae60efb2c29fb597a498203db1/LICENSE.txt .deps/comparison/Hy-MT2-LICENSE.txt
fetch https://github.com/ggml-org/llama.cpp/releases/download/b13605/llama-b13605-bin-macos-arm64.tar.gz .deps/comparison/llama.tar.gz
fetch https://codeload.github.com/ggml-org/llama.cpp/tar.gz/refs/tags/b13605 .deps/llama-src.tar.gz
fetch https://raw.githubusercontent.com/snakers4/silero-vad/v6.2/src/silero_vad/data/silero_vad.onnx Models/silero.onnx
fetch https://github.com/microsoft/onnxruntime/releases/download/v1.22.0/onnxruntime-osx-arm64-1.22.0.tgz .deps/ort.tar.gz
shasum -a 256 -c scripts/downloads.sha256
tar xf .deps/ort.tar.gz --strip-components 1 -C .deps/ort
tar xf .deps/comparison/llama.tar.gz --strip-components 1 -C .deps/comparison/bin
tar xf .deps/llama-src.tar.gz --strip-components 1 -C .deps/llama-src llama.cpp-b13605/{include,ggml/include,LICENSE}

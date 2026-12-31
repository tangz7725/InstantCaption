#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .deps/intel/{ort,llama-src}
fetch() {
  local file=".deps/intel/$1"
  if [[ ! -s "$file" ]]; then
    curl -q --proto '=https' --proto-redir '=https' --connect-timeout 20 --retry 4 \
      --retry-all-errors -fsSL "$2" -o "$file.part"
    mv "$file.part" "$file"
  fi
}
fetch ort.tar.gz https://github.com/microsoft/onnxruntime/releases/download/v1.22.0/onnxruntime-osx-x86_64-1.22.0.tgz
fetch llama-src.tar.gz https://codeload.github.com/ggml-org/llama.cpp/tar.gz/refs/tags/b13605
fetch silero.onnx https://raw.githubusercontent.com/snakers4/silero-vad/v6.2/src/silero_vad/data/silero_vad.onnx
fetch Hy-MT2-LICENSE.txt https://huggingface.co/tencent/Hy-MT2-1.8B-GGUF/resolve/6c541cd9ceb0f6ae60efb2c29fb597a498203db1/LICENSE.txt
shasum -a 256 -c scripts/intel.sha256
for lib in llama-src ort; do
  tar xf ".deps/intel/$lib.tar.gz" --strip-components 1 -C ".deps/intel/$lib"
done

# Build on either architecture. Never use the build machine's native CPU features.
cmake -S .deps/intel/llama-src -B .deps/intel/build \
  -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_ARCHITECTURES=x86_64 \
  -DCMAKE_OSX_DEPLOYMENT_TARGET=26.0 -DCMAKE_SKIP_BUILD_RPATH=ON \
  -DBUILD_SHARED_LIBS=ON -DGGML_NATIVE=OFF -DGGML_METAL=OFF -DGGML_OPENMP=OFF \
  -DGGML_AVX2=ON -DGGML_FMA=ON -DGGML_F16C=ON -DGGML_BMI2=OFF \
  -DGGML_BLAS=OFF -DGGML_ACCELERATE=ON -DLLAMA_BUILD_COMMON=OFF \
  -DLLAMA_BUILD_APP=OFF -DLLAMA_BUILD_EXAMPLES=OFF -DLLAMA_BUILD_TESTS=OFF \
  -DLLAMA_BUILD_TOOLS=OFF -DLLAMA_BUILD_SERVER=OFF
cmake --build .deps/intel/build --target llama --parallel "${JOBS:-4}"

#!/bin/bash
set -euo pipefail
output="${OUTPUT:-即时字幕.app}"
mkdir -p .build "$(dirname "$output")"
stage=$(mktemp -d .build/package.XXXXXX)
app="$stage/即时字幕.app/Contents"
mkdir -p "$app"/{Frameworks,MacOS,Resources/Models}
clang++ -std=c++20 -O3 -I.deps/llama-src/include -I.deps/llama-src/ggml/include -I.deps/ort/include -c Sources/Native.cpp -o "$stage/Native.o"
cp -L .deps/comparison/bin/lib{ggml*,llama}.1.dylib "$app/Frameworks/"
cp .deps/ort/lib/libonnxruntime.dylib "$app/Frameworks/"
for lib in "$app"/Frameworks/*.dylib; do
  chmod u+w "$lib"
  install_name_tool -id "@rpath/${lib##*/}" "$lib"
  codesign -fs - "$lib"
done
cp Models/silero.onnx "$app/Resources/Models/"
mkdir -p "$app/Resources/Licenses"
for lib in llama-src ort; do
    cp ".deps/$lib/LICENSE" "$app/Resources/Licenses/$lib.txt"
done
cp LICENSE THIRD_PARTY_NOTICES.md Licenses/Silero.txt .deps/comparison/Hy-MT2-LICENSE.txt "$app/Resources/Licenses/"
cp .deps/ort/ThirdPartyNotices.txt "$app/Resources/Licenses/"
mkdir -p .build/App.iconset
swift -module-cache-path .deps/cache scripts/icon.swift
cp .build/App.icns "$app/Resources/"
cp Info.plist "$app/"
swiftc ${SWIFT_FLAGS:-} -swift-version 5 -O -whole-module-optimization -module-cache-path .deps/cache -import-objc-header Sources/Native.h Sources/*.swift "$stage/Native.o" -L "$app/Frameworks" -lllama.1 -lggml.1 -lggml-base.1 -lonnxruntime -lc++ -Xlinker -rpath -Xlinker @executable_path/../Frameworks -o "$app/MacOS/Caption"
codesign -fs - "$stage/即时字幕.app"
codesign --verify --deep --strict "$stage/即时字幕.app"
if [ -e "$output" ]; then
  test -f "$output/Contents/MacOS/Caption"
  mv "$output" "$stage/previous.app"
fi
mv "$stage/即时字幕.app" "$output" || {
  if [ -d "$stage/previous.app" ]; then mv "$stage/previous.app" "$output"; fi
  exit 1
}

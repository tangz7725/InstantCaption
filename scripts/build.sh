#!/bin/bash
set -euo pipefail
case "${TARGET_ARCH:-$(uname -m)}" in
  x86_64)
    deps=.deps/intel
    libs=$deps/build/bin
    models=$deps
    licenses=$deps
    target=(-target x86_64-apple-macosx26.0)
    cpu_link=-lggml-cpu.1
    output="${OUTPUT:-即时字幕-Intel.app}"
    ;;
  arm64)
    deps=.deps
    libs=$deps/comparison/bin
    models=Models
    licenses=$deps/comparison
    target=(-target arm64-apple-macosx26.0)
    cpu_link=
    output="${OUTPUT:-即时字幕.app}"
    ;;
  *) echo "Unsupported target architecture" >&2; exit 1 ;;
esac
mkdir -p .build "$(dirname "$output")"
stage=$(mktemp -d .build/package.XXXXXX)
app="$stage/即时字幕.app/Contents"
mkdir -p "$app"/{Frameworks,MacOS,Resources/Models}
clang++ "${target[@]}" -std=c++20 -O3 -I"$deps"/llama-src/include -I"$deps"/llama-src/ggml/include -I"$deps"/ort/include -c Sources/Native.cpp -o "$stage/Native.o"
cp -L "$libs"/lib{ggml*,llama}.1.dylib "$app/Frameworks/"
cp -L "$deps"/ort/lib/libonnxruntime.dylib "$app/Frameworks/"
for lib in "$app"/Frameworks/*.dylib; do
  chmod u+w "$lib"
  install_name_tool -id "@rpath/${lib##*/}" "$lib"
  codesign -fs - "$lib"
done
cp "$models"/silero.onnx "$app/Resources/Models/"
mkdir -p "$app/Resources/Licenses"
for lib in llama-src ort; do
    cp "$deps/$lib/LICENSE" "$app/Resources/Licenses/$lib.txt"
done
cp LICENSE THIRD_PARTY_NOTICES.md Licenses/Silero.txt "$licenses"/Hy-MT2-LICENSE.txt "$app/Resources/Licenses/"
cp -L "$deps"/ort/ThirdPartyNotices.txt "$app/Resources/Licenses/"
mkdir -p .build/App.iconset
swift -module-cache-path .deps/cache scripts/icon.swift
cp .build/App.icns "$app/Resources/"
cp Info.plist "$app/"
if [[ "$deps" == .deps/intel ]]; then
  /usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier io.github.tangz7725.InstantCaption.intel' "$app/Info.plist"
  /usr/libexec/PlistBuddy -c 'Set :CFBundleName 即时字幕-Intel' "$app/Info.plist"
fi
swiftc "${target[@]}" ${SWIFT_FLAGS:-} -swift-version 5 -O -whole-module-optimization -module-cache-path .deps/cache -import-objc-header Sources/Native.h Sources/*.swift "$stage/Native.o" -L "$app/Frameworks" -lllama.1 -lggml.1 -lggml-base.1 $cpu_link -lonnxruntime -lc++ -Xlinker -rpath -Xlinker @executable_path/../Frameworks -o "$app/MacOS/Caption"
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

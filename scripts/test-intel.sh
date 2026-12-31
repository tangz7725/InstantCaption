#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app="${1:-即时字幕-Intel.app}"
bin="$app/Contents/MacOS/Caption"
codesign --verify --deep --strict "$app"
for file in "$bin" "$app"/Contents/Frameworks/*.dylib; do
  test "$(lipo -archs "$file")" = x86_64
done
test "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" = io.github.tangz7725.InstantCaption.intel
test "$(plutil -extract LSMinimumSystemVersion raw "$app/Contents/Info.plist")" = 26.0
test -z "$(find "$app" -iname '*.gguf' -print -quit)"
mkdir -p .build
printf 'en\tGood morning.\nja\tおはようございます。\nko\t좋은 아침입니다.\n' > .build/intel-cases.tsv
"$bin" --benchmark --cases .build/intel-cases.tsv
"$bin" --zh-check

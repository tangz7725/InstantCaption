#!/bin/bash
set -eu
if [ "$#" -eq 0 ]; then set -- small large-v3-turbo; fi
for name in "$@"; do
  model=".deps/backup/ggml-$name.bin"
  hash=$(awk -v name="ggml-$name.bin" '$2==name {print $3}' .deps/backup/files)
  echo "$hash  $model" | shasum -a 256 -c -
  for f in ko ko-fast ko-mix ja-mix; do
    test -f ".build/samples/$f.wav" || afconvert -f WAVE -d LEI16@16000 ".build/samples/$f.aiff" ".build/samples/$f.wav"
    echo "$name $f"
    .deps/whisperBuild/bin/whisper-cli -m "$model" -l "${f%%-*}" -f ".build/samples/$f.wav" -t 4 -bs 1 -bo 1 -nt
  done
done

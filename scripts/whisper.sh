#!/bin/bash
set -euo pipefail
mkdir -p .deps/whisper .deps/backup
if [ -f .deps/env/bin/activate ]; then source .deps/env/bin/activate; fi
curl -q --proto "=https" --proto-redir "=https" -fsSL --retry 3 'https://huggingface.co/api/models/ggerganov/whisper.cpp?blobs=true' -o .deps/backup/meta.json
python3 - <<'PY' >.deps/backup/files
import json
m=json.load(open(".deps/backup/meta.json"))
for name in ["ggml-small.bin","ggml-large-v3-turbo.bin"]:
    f=next(f for f in m["siblings"] if f["rfilename"]==name)
    print(m["sha"],name,f["lfs"]["sha256"])
PY
download(){
  while read -r ref name hash; do
    target=".deps/backup/$name"
    for attempt in {1..18}; do
      if [ -s "$target" ] && echo "$hash  $target" | shasum -a 256 -c - >/dev/null 2>&1; then break; fi
      curl -q --proto "=https" --proto-redir "=https" --connect-timeout 20 --speed-time 15 --speed-limit 20000 -fsSL -C - "https://huggingface.co/ggerganov/whisper.cpp/resolve/$ref/$name?download=true" -o "$target" || sleep 2
    done
    echo "$hash  $target" | shasum -a 256 -c -
  done < .deps/backup/files
}
download & pid=$!
curl -q --proto "=https" --proto-redir "=https" -fsSL --retry 4 https://codeload.github.com/ggml-org/whisper.cpp/tar.gz/refs/tags/v1.8.3 -o .deps/whisper.tar.gz
echo "870ba21409cdf66697dc4db15ebdb13bc67037d76c7cc63756c81471d8f1731a  .deps/whisper.tar.gz" | shasum -a 256 -c -
tar xf .deps/whisper.tar.gz --strip-components 1 -C .deps/whisper
cmake -S .deps/whisper -B .deps/whisperBuild -DCMAKE_BUILD_TYPE=Release -DGGML_METAL=OFF -DWHISPER_BUILD_TESTS=OFF -DBUILD_SHARED_LIBS=OFF
cmake --build .deps/whisperBuild -j 4 --target whisper-cli
wait "$pid"

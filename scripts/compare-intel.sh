#!/bin/bash
# Run both builds sequentially on the same host, with reversed order on pass two.
set -euo pipefail
cd "$(dirname "$0")/.."
baseline=884bf8e2bf524942efae93d5b20c65af63ca7121
mkdir -p .build
out=$(mktemp -d .build/latency.XXXXXX)
echo "Results: $out"
after=${1:-即时字幕-Intel.app}
if [[ $# -ge 2 ]]; then
  before=$2
else
  # Same pinned CPU dylibs, separate sources, build directory, and app.
  mkdir "$out/src"
  git archive "$baseline" | tar xf - -C "$out/src"
  mkdir "$out/src/.deps"
  ln -s "$PWD/.deps/intel" "$out/src/.deps/intel"
  (cd "$out/src" && TARGET_ARCH=x86_64 OUTPUT=before.app bash scripts/build.sh)
  before="$out/src/before.app"
fi
for app in "$before" "$after"; do
  test "$(lipo -archs "$app/Contents/MacOS/Caption")" = x86_64
done
run_case() {
  echo "Running $1"
  "$2/Contents/MacOS/Caption" --benchmark --cases Tests/Translation/intel-short.tsv \
    > "$out/$1.tsv" 2> "$out/$1.log" || { tail -30 "$out/$1.log"; return 1; }
  cat "$out/$1.tsv"
  echo "Batch retries: $(grep -c 'decode: removing memory module entries' "$out/$1.log" || true)"
  echo "Serial fallbacks: $(grep -c 'set_n_threads: n_threads = 1,' "$out/$1.log" || true)"
}
run_case before1 "$before"
run_case after1 "$after"
run_case after2 "$after"
run_case before2 "$before"
python3 scripts/compare-intel.py "$out" | tee "$out/summary.txt"

"""Compare uncached short translations, excluding load and the identical warmup."""
import math
import statistics
import sys
from pathlib import Path

root = Path(sys.argv[1])
cases = Path('Tests/Translation/intel-short.tsv').read_text().splitlines()
korean = 'ko\t좋은 아침입니다.'
samples = {}
for name in ('before', 'after'):
    rows = []
    for run in ('1', '2'):
        lines = (root / (name + run + '.tsv')).read_text().splitlines()
        batch = [line.split('\t', 3) for line in lines if '\t' in line]
        if [f'{lang}\t{source}' for lang, ms, source, value in batch] != cases:
            raise SystemExit(f'{name}{run}: missing or unexpected inputs')
        if any(not value.strip() or int(ms) < 0 for _, ms, _, value in batch):
            raise SystemExit(f'{name}{run}: invalid result')
        rows.extend(batch)
    samples[name] = rows
    for label, subset in [('all', rows), ('Korean greeting', [
        row for row in rows if row[0] + '\t' + row[2] == korean])]:
        times = sorted(int(row[1]) for row in subset)
        print(name, label, 'n', len(times), 'median_ms', statistics.median(times),
              'p95_ms', times[math.ceil(.95 * len(times)) - 1], 'max_ms', times[-1],
              'over5s', sum(t > 5000 for t in times))
changes = [(a, b) for a, b in zip(samples['before'], samples['after']) if a[3] != b[3]]
print('Changed translations:', len(changes))
for old, new in changes:
    print(old[2], old[3], '->', new[3])
if changes:
    raise SystemExit('Review changed translations')

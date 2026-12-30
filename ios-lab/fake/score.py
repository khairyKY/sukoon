"""Did every fake low make a sound in time?

    python ios-lab/fake/score.py fake/logs/laptop-….jsonl phone.jsonl

A low the phone never received still counts as missed: that is the point. "Sound" means the phone
said its player was running, which is not proof anyone could hear it.
"""
import json
import sys
from pathlib import Path

LIMIT = 120


def score(laptop, phone):
    """[(when the low began, seconds until a sound or None)]"""
    lows, was = [], None
    for e in laptop:
        if e['event'] in ('packet', 'no packet'):
            if e['mgdl'] < 55 and not (was and was < 55):
                lows.append(e['t'])
            was = e['mgdl']
    sounds = sorted(e['t'] for e in phone if e['event'] == 'sound running' and e.get('alarm') == 'urgentLow')
    out = []
    for i, low in enumerate(lows):
        end = lows[i + 1] if i + 1 < len(lows) else float('inf')
        first = next((t for t in sounds if low <= t < end), None)
        out.append((low, None if first is None else first - low))
    return out


def load(path):
    return [json.loads(x) for x in Path(path).read_text(encoding='utf-8').splitlines() if x.strip()]


if __name__ == '__main__':
    results = score(load(sys.argv[1]), load(sys.argv[2]))
    good = [d for _, d in results if d is not None and d <= LIMIT]
    late = [d for _, d in results if d is not None and d > LIMIT]
    print(f'{len(results)} lows: {len(good)} in time, {len(late)} late, {len(results) - len(good) - len(late)} missed')
    if good:
        print(f'slowest in time: {max(good):.0f} s')
    sys.exit(0 if results and len(good) == len(results) else 1)

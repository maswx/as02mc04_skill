#!/usr/bin/env python3
"""Exercise ADD -> XOR -> ADD through a single live BAR mapping."""
import argparse
import json
from pathlib import Path
import sys
import time
import dfx


def run(dev, pair, cycles, timeout):
    add, xor = pair
    sid = dfx.identity(dev)
    for (m, data), expected in zip(pair, (0x41444431, 0x584f5231)):
        if m['shell_id'] != sid or m['module_id'] != expected:
            raise ValueError('demo manifests do not match the live shell and expected ADD/XOR IDs')
    before = dfx.status(dev)
    if before['module_id'] != hex(0x41444431):
        raise ValueError('start the swap test with ADD active')
    print(json.dumps(dict(initial=before, test=dfx.selftest(dev))), flush=True)
    for iteration in range(cycles):
        for m, data in (xor, add):
            start = time.monotonic()
            result = dfx.load(dev, m, data, timeout)
            elapsed = time.monotonic() - start
            if (result['shell_id'] != sid or result['isolated'] or result['error']
                    or not result['done'] or not result['link'] or result['busy']):
                raise RuntimeError('invalid final state: ' + json.dumps(result))
            print(json.dumps(dict(cycle=iteration + 1, seconds=round(elapsed, 4),
                                  status=result, test=dfx.selftest(dev))), flush=True)
    print('PASS: {} live PCIe partial loads, ADD restored'.format(cycles * 2))


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--bdf', required=True)
    p.add_argument('--allow-legacy-id', action='store_true')
    p.add_argument('--root', type=Path, default=Path(__file__).resolve().parents[2] / 'build' / 'dfx')
    p.add_argument('--cycles', type=int, default=1)
    p.add_argument('--timeout', type=float, default=30)
    a = p.parse_args()
    if not 1 <= a.cycles <= 100 or not 0 < a.timeout <= 120:
        p.error('cycles must be 1..100, timeout (0, 120]')
    pair = [dfx.manifest(a.root / k / (k + '.json')) for k in ('add', 'xor')]
    run(dfx.Device(a.bdf, a.allow_legacy_id), pair, a.cycles, a.timeout)


if __name__ == '__main__':
    try:
        main()
    except Exception as e:
        sys.exit('ERROR: ' + str(e))

#!/usr/bin/env python3
"""Check the MUL1 starter; restore operands even on a failed vector.

In-tree: sudo python3 platform/starter/check.py --bdf "$BDF"
Copied template: python3 check.py --host /path/to/platform/host --bdf "$BDF"
For the original endpoint identity, explicitly add --allow-legacy-id.
Only run while this process owns the user module; dfx.Device holds its lock.
"""
import argparse
import importlib.util
import json
import os
from pathlib import Path
import random
import sys
import time

MODULE_ID = 0x4d554c31


def import_host(directory=None):
    here = Path(__file__).resolve().parent
    candidates = [Path(directory)] if directory else [here, here / 'host', here.parent / 'host', here.parent / 'platform' / 'host']
    for candidate in candidates:
        path = candidate.resolve() / 'dfx.py'
        if path.is_file():
            spec = importlib.util.spec_from_file_location('starter_dfx', str(path))
            module = importlib.util.module_from_spec(spec)
            spec.loader.exec_module(module)
            return module
    raise ValueError('dfx.py not found; pass --host /path/to/platform/host')


def wait_result(dev, expected):
    deadline = time.monotonic() + 0.1
    while True:
        actual = dev.read(0x10c)
        if actual == expected:
            return
        if time.monotonic() >= deadline:
            raise ValueError('result 0x{:08x}, expected 0x{:08x}'.format(actual, expected))


def check(dev, host):
    host.identity(dev)
    if dev.read(4) & (2 | 8 | 32):
        raise ValueError('user region isolated, busy, or faulted')
    if dev.read(0x100) != MODULE_ID:
        raise ValueError('expected MUL1 module ID 0x4d554c31')
    original = dev.read(0x104), dev.read(0x108)
    vectors = [(0, 0), (0, 0xffffffff), (1, 0xffffffff),
               (0xffffffff, 0xffffffff), (0x80000000, 2),
               (0x10000, 0x10000), (0x12345678, 0xdeadbeef)]
    rng = random.Random(0x4d554c31)
    vectors.extend((rng.getrandbits(32), rng.getrandbits(32)) for _ in range(32))
    try:
        for a, b in vectors:
            dev.write(0x104, a)
            dev.write(0x108, b)
            if (dev.read(0x104), dev.read(0x108)) != (a, b):
                raise ValueError('operand readback mismatch')
            wait_result(dev, (a * b) & 0xffffffff)
    finally:
        dev.write(0x104, original[0])
        dev.write(0x108, original[1])
        wait_result(dev, (original[0] * original[1]) & 0xffffffff)
        if (dev.read(0x104), dev.read(0x108)) != original:
            raise ValueError('operand restoration failed')
    return dict(module_id=hex(MODULE_ID), vectors=len(vectors), selftest='passed', operands_restored=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--host', help='directory containing platform host/dfx.py')
    parser.add_argument('--bdf', required=True)
    parser.add_argument('--allow-legacy-id', action='store_true')
    args = parser.parse_args()
    host = import_host(args.host)
    dev = host.Device(args.bdf, allow_legacy=args.allow_legacy_id)
    try:
        return check(dev, host)
    finally:
        dev.mem.close()
        os.close(dev.fd)
        os.close(dev.lock)


if __name__ == '__main__':
    try:
        print(json.dumps(main(), indent=2))
    except Exception as exc:
        print('ERROR: ' + str(exc), file=sys.stderr)
        sys.exit(1)

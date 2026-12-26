#!/usr/bin/env python3
"""Read-only KU3P Field Updates inspection. Never opens a BAR or acquires MCAP."""
import argparse
import os
from pathlib import Path
import re
import struct


def inspect(pci, expect=None):
    with (pci / 'config').open('rb', buffering=0) as cfg:
        def word(offset):
            raw = os.pread(cfg.fileno(), 4, offset)
            if len(raw) != 4:
                raise ValueError('incomplete PCI config read, check privileges and passthrough')
            return struct.unpack('<I', raw)[0]
        ident = word(0)
        print('{} {:04x}:{:04x}'.format(pci.name, ident & 65535, ident >> 16))
        if ident not in (0x904810ee, 0x1017dabc):
            raise ValueError('unexpected PCI ID')
        if expect and ident != 0x904810ee:
            raise ValueError('expected native 10ee:9048')
        if ident == 0x1017dabc:
            print('WARNING: legacy PCI identity, check physical slot and hypervisor enumeration')
        if word(0x48) & 0xffff != 0x7005:
            raise ValueError('expected MSI capability at 0x48')
        control = word(0x48) >> 16
        print('MSI enabled={} 64bit={} vectors_supported={}'.format(
            bool(control & 1), bool(control & 128), 1 << ((control >> 1) & 7)))
        if word(0x350) & 0xffff != 11 or word(0x354) != 0x02c10001:
            raise ValueError('KU3P MCAP not visible')
        version, chip = word(0x35c), word(0x358)
        if version != 0x6d617377 or chip not in (0, 0x04a63093):
            raise ValueError('unexpected MCAP version or device')
        status, ctrl = word(0x360), word(0x364)
        print('masw 0x{:08x} IDCODE={} status={:#x} control={:#x}'.format(
            version, hex(chip) if chip else 'unlatched', status, ctrl))
        if status & 0x0100f101 or ctrl not in (0, 0x1000):
            raise ValueError('MCAP busy or error, check hardware before proceeding')
        if expect == 'waiting' and (ctrl != 0 or status != 0 or (pci / 'driver').is_symlink()):
            raise ValueError('expected idle Stage 1 with no driver, do not send Stage 2')
        if expect == 'running' and ctrl != 0x1000:
            raise ValueError('Design Switch has not completed, do not access BARs')
        if ctrl & 0x1000:
            print('Design Switch=1, do not resend tandem2')
        else:
            print('Design Switch=0, verify the boot image and matching base before loading Stage 2')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--bdf', required=True)
    parser.add_argument('--expect', choices=('waiting', 'running'),
                        help='fail on a different state or a legacy PCI identity')
    opt = parser.parse_args()
    if not re.fullmatch(r'[0-9a-f]{4}:[0-9a-f]{2}:[01][0-9a-f]\.[0-7]', opt.bdf):
        parser.error('use a full lowercase PCI address')
    try:
        inspect(Path('/sys/bus/pci/devices') / opt.bdf, opt.expect)
    except (ValueError, OSError) as e:
        parser.exit(1, str(e)+'\n')

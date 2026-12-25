#!/usr/bin/env python3
"""AS02MC04 fixed-shell partial-reconfiguration host. Python 3.6+."""
import argparse
import ctypes
import fcntl
import hashlib
import json
import mmap
import os
import re
import struct
import sys
import time
from pathlib import Path

SIGNATURE = 0x44465831
MAX_BYTES = 8 * 1024 * 1024  # This single-clock-region slot, never a full KU3P image.
SYNC = b'\xaa\x99\x55\x66'


def shell_id(value):
    value = value.lower().replace('0x', '', 1)
    if not re.fullmatch('[0-9a-f]{32}', value):
        raise ValueError('shell_id must contain exactly 32 hex digits')
    return value


def number(value):
    n = int(value, 0)
    if not 0 <= n <= 0xffffffff:
        raise ValueError('value outside uint32')
    return n


def payload(path):
    if not path.is_file() or not 0 < path.stat().st_size <= MAX_BYTES:
        raise ValueError('partial binary must be 1..{} bytes'.format(MAX_BYTES))
    data = path.read_bytes()
    sync = data.find(SYNC, 0, 4096)
    if len(data) % 4 or sync < 0 or sync % 4:
        raise ValueError('requires word-aligned big-endian .bin with AA995566 in first 4 KiB')
    if path.suffix.lower() != '.bin':
        raise ValueError('only raw .bin files accepted')
    return data


def package(args):
    baseline = getattr(args, 'baseline', False)
    if not args.partial or not (args.pr_verified ^ baseline):
        raise ValueError('select --partial and exactly one of --baseline or --pr-verified')
    path = Path(args.bin).resolve()
    data = payload(path)
    out = Path(args.out).resolve()
    if path.parent != out.parent:
        raise ValueError('manifest and binary must share a directory')
    if baseline and (args.name != 'add' or number(args.module_id) != 0x41444431):
        raise ValueError('only the original ADD can be a baseline')
    if out == path or out.suffix != '.json':
        raise ValueError('expected a separate .json manifest')
    result = dict(version=1, image_type='partial', pr_verified=args.pr_verified,
                  origin='baseline' if baseline else 'pr_verify',
                  shell_id=shell_id(args.shell_id), module_id=number(args.module_id),
                  name=args.name, binary=path.name, length=len(data),
                  sha256=hashlib.sha256(data).hexdigest())
    out.write_text(json.dumps(result, indent=2) + '\n')
    return result


def manifest(path):
    path = Path(path).resolve()
    m = json.loads(path.read_text())
    if type(m.get('version')) is not int or m['version'] != 1:
        raise ValueError('unsupported manifest version')
    verified = m.get('origin') == 'pr_verify' and m.get('pr_verified') is True
    initial = (m.get('origin') == 'baseline' and m.get('pr_verified') is False
               and m.get('name') == 'add' and m.get('module_id') == 0x41444431)
    if m.get('image_type') != 'partial' or not (verified or initial):
        raise ValueError('expected a baseline or pr_verify-verified partial image')
    m['shell_id'] = shell_id(m['shell_id'])
    if type(m.get('module_id')) is not int or not 0 <= m['module_id'] <= 0xffffffff:
        raise ValueError('invalid module_id')
    if not isinstance(m.get('binary'), str) or Path(m['binary']).name != m['binary']:
        raise ValueError('binary must be a local filename')
    if not isinstance(m.get('sha256'), str) or not re.fullmatch('[0-9a-f]{64}', m['sha256']):
        raise ValueError('invalid SHA256')
    data = payload(path.parent / m['binary'])
    if type(m.get('length')) is not int or m['length'] != len(data):
        raise ValueError('binary length mismatch')
    if hashlib.sha256(data).hexdigest() != m['sha256']:
        raise ValueError('SHA256 mismatch')
    return m, data


class Device:
    def __init__(self, bdf, allow_legacy=False):
        bdf = bdf.lower()
        if re.fullmatch('[0-9a-f]{2}:[0-1][0-9a-f]\\.[0-7]', bdf):
            bdf = '0000:' + bdf
        if not re.fullmatch('[0-9a-f]{4}:[0-9a-f]{2}:[0-1][0-9a-f]\\.[0-7]', bdf):
            raise ValueError('invalid PCI BDF')
        self.lock = os.open('/run/lock/as02mc04-dfx-' + bdf + '.lock', os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600)
        fcntl.flock(self.lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        root = Path('/sys/bus/pci/devices') / bdf
        self.vpd_path = root / 'vpd'
        ids = tuple(int((root / key).read_text().strip(), 16) for key in ('vendor', 'device'))
        if ids != (0x10ee, 0xa004) and not (allow_legacy and ids == (0xdabc, 0x1017)):
            raise ValueError('unexpected PCI identity; original VMware-visible dabc:1017 requires --allow-legacy-id')
        if (root / 'driver').exists():
            raise ValueError('refusing endpoint with a bound driver')
        if sys.byteorder != 'little' or os.uname().machine not in ('x86_64','i686'):
            raise ValueError('BAR access requires little-endian x86 Linux')
        # sysfs enable is a kernel reference count. Firmware may already set MSE.
        with (root / 'config').open('rb', buffering=0) as config:
            config.seek(4)
            command = int.from_bytes(config.read(2), 'little')
        if not command & 2 or command == 0xffff:
            raise ValueError('PCI memory space disabled or endpoint not responding')
        resource = (root / 'resource').read_text().splitlines()[0].split()
        if not int(resource[0], 16) or int(resource[1], 16) - int(resource[0], 16) + 1 < 0x500:
            raise ValueError('BAR0 too small')
        self.fd = os.open(str(root / 'resource0'), os.O_RDWR | os.O_SYNC)
        self.mem = mmap.mmap(self.fd, 0x500, flags=mmap.MAP_SHARED, prot=mmap.PROT_READ | mmap.PROT_WRITE)

    def read(self, offset):
        return ctypes.c_uint32.from_buffer(self.mem, offset).value

    def write(self, offset, value):
        ctypes.c_uint32.from_buffer(self.mem, offset).value = value


def identity(dev):
    if dev.read(0) != SIGNATURE:
        raise ValueError('fixed-shell signature mismatch')
    return '{:032x}'.format(sum(dev.read(32 + i * 4) << (i * 32) for i in range(4)))


def status(dev):
    sid = identity(dev)
    s = dev.read(4)
    return dict(shell_id=sid, module_id=None if s & (2 | 8 | 32) else hex(dev.read(0x100)), raw=s, link=bool(s & 1), isolated=bool(s & 2),
                icap_available=bool(s & 4), busy=bool(s & 8), done=bool(s & 16),
                error=bool(s & 32), words=dev.read(16), timer=dev.read(20))


def load(dev, m, data, timeout):
    if identity(dev) != m['shell_id']:
        raise ValueError('shell_id mismatch')
    initial = dev.read(4)
    if initial & 8 or not initial & 1 or not initial & 4:
        raise ValueError('link/ICAP unavailable or configuration busy')
    deadline = time.monotonic() + timeout
    dev.write(8, 1)
    try:
        s = dev.read(4)
        if not s & 2 or s & (8 | 16 | 32) or dev.read(16):
            raise ValueError('failed to prepare isolated region')
        for i in range(0, len(data), 4):
            if time.monotonic() >= deadline:
                raise TimeoutError('configuration timeout')
            dev.write(12, struct.unpack_from('>I', data, i)[0])
            if (i // 4 + 1) % 256 == 0:
                s = dev.read(4)
                if s & 32 or not s & 2 or not s & 1:
                    raise ValueError('configuration fault while streaming')
        while True:
            s = dev.read(4)
            if s & 32 or not s & 2 or not s & 1:
                raise ValueError('configuration fault')
            if s & 16 and not s & 8:
                break
            if time.monotonic() >= deadline:
                raise TimeoutError('configuration completion timeout')
            time.sleep(0.001)
        if dev.read(16) != len(data) // 4:
            raise ValueError('submitted word count mismatch')
        dev.write(8, 2)
        if dev.read(4) & 2:
            raise ValueError('region did not leave isolation')
        if dev.read(0x100) != m['module_id']:
            raise ValueError('loaded module_id mismatch')
    except (Exception, KeyboardInterrupt) as cause:
        # Do not issue prepare here: it clears sticky diagnostics and counters.
        # Hardware must retain isolation automatically on configuration faults.
        # If already released, re-isolate; record diagnostics before clearing.
        snapshot = status(dev)
        if not snapshot['isolated']:
            dev.write(8, 1)
        isolated = bool(dev.read(4) & 2)
        raise RuntimeError('{}; isolated={}; diagnostic snapshot {}'.format(cause, isolated, json.dumps(snapshot))) from cause
    return status(dev)


def user_offset(value):
    off = int(value, 0)
    if off % 4 or not 0x100 <= off <= 0x4fc:
        raise ValueError('user offset must be aligned within 0x100..0x4fc')
    return off


def selftest(dev):
    if dev.read(4) & (2 | 8 | 32):
        raise ValueError('user region unavailable')
    mid = dev.read(0x100)
    if mid not in (0x41444431, 0x584f5231, 0x53554231):
        raise ValueError('selftest supports add/xor/sub modules only; use read/write for custom logic')
    original = dev.read(0x104), dev.read(0x108)
    try:
        for a, b in ((0, 0), (0xffffffff, 1), (0x12345678, 0xdeadbeef)):
            dev.write(0x104, a)
            dev.write(0x108, b)
            expected = {0x41444431: a + b, 0x584f5231: a ^ b, 0x53554231: a - b}[mid] & 0xffffffff
            if dev.read(0x10c) != expected:
                raise ValueError('user module selftest failed')
    finally:
        dev.write(0x104, original[0])
        dev.write(0x108, original[1])
    return dict(module_id=hex(mid), selftest='passed')


def decode_vpd(raw):
    """Parse PCI ID-string + VPD-R resources, including RV checksum."""
    def resource(pos, tag):
        if pos + 3 > len(raw) or raw[pos] != tag:
            raise ValueError('missing VPD resource 0x{:02x}'.format(tag))
        end = pos + 3 + int.from_bytes(raw[pos+1:pos+3], 'little')
        if end > len(raw):
            raise ValueError('truncated VPD resource')
        return raw[pos+3:end], end

    product, start = resource(0, 0x82)
    ro, end = resource(start, 0x90)
    if end >= len(raw) or raw[end] != 0x78:
        raise ValueError('missing end tag')
    fields = {}
    i = 0
    while i + 3 <= len(ro):
        key = ro[i:i+2].decode('ascii')
        length = ro[i+2]
        i += 3
        if i + length > len(ro) or key in fields:
            raise ValueError('invalid VPD field length or duplicate keyword')
        if key == 'RV':
            if not length or i + length != len(ro) or sum(raw[:start + 3 + i + 1]) % 256:
                raise ValueError('VPD checksum failed')
            return dict(product=product.decode('ascii'), part=fields['PN'], serial=fields['SN'],
                        manufacturer=fields['MN'], firmware=fields['V0'], checksum='OK')
        fields[key] = ro[i:i+length].decode('ascii')
        i += length
    raise ValueError('VPD checksum not present')


def config_vpd(dev):
    """Read this shell's VPD registers when the VM hides the capability pointer."""
    if dev.vpd_path.exists():
        raise ValueError('PCI VPD already managed by Linux, use --native')
    with (dev.vpd_path.parent / 'config').open('r+b', buffering=0) as config:
        fd = config.fileno()
        if os.pread(fd, 2, 0xb0) != b'\x03\x00':
            raise ValueError('expected terminal VPD capability at 0xb0')
        data = bytearray()
        for off in range(0, 80, 4):
            # F=0 requests a read. Never write the data register.
            if os.pwrite(fd, struct.pack('<H', off), 0xb2) != 2:
                raise IOError('short VPD address write')
            limit = time.monotonic() + 0.1
            while os.pread(fd, 2, 0xb2) != struct.pack('<H', off | 0x8000):
                if time.monotonic() >= limit:
                    raise TimeoutError('VPD read timeout at offset {}'.format(off))
                time.sleep(0.0001)
            word = os.pread(fd, 4, 0xb4)
            if len(word) != 4:
                raise IOError('short VPD data read')
            data.extend(word)
        return bytes(data)


def vpd(dev, native=False, direct=False):
    if direct:
        raw = config_vpd(dev)
    elif native:
        with dev.vpd_path.open('rb', buffering=0) as f:
            raw = f.read(80)
    else:
        raw = b''.join(struct.pack('<I', dev.read(off)) for off in range(0x40, 0x90, 4))
    result = decode_vpd(raw)
    result['source'] = ('PCI config VPD (0xb0)' if direct else
                        'PCI VPD (sysfs)' if native else 'BAR0 mirror')
    return result


def main():
    p = argparse.ArgumentParser(description=__doc__)
    sub = p.add_subparsers(dest='command')
    pack = sub.add_parser('pack')
    for field in ('bin', 'out', 'shell-id', 'module-id', 'name'):
        pack.add_argument('--' + field, required=True)
    pack.add_argument('--partial', action='store_true')
    pack.add_argument('--pr-verified', action='store_true')
    pack.add_argument('--baseline', action='store_true')
    for command in ('status', 'vpd', 'load', 'selftest', 'read', 'write'):
        cmd = sub.add_parser(command)
        cmd.add_argument('--bdf', required=True)
        cmd.add_argument('--allow-legacy-id', action='store_true')
        if command == 'vpd':
            mode = cmd.add_mutually_exclusive_group()
            mode.add_argument('--native', action='store_true', help='read Linux PCI VPD sysfs, no BAR fallback')
            mode.add_argument('--direct', action='store_true', help='read hidden masw VPD through PCI config 0xb0')
        if command == 'load':
            cmd.add_argument('--manifest', required=True)
            cmd.add_argument('--timeout', type=float, default=10)
        if command in ('read', 'write'):
            cmd.add_argument('offset', type=user_offset)
        if command == 'write':
            cmd.add_argument('value', type=number)
    args = p.parse_args()
    if args.command == 'pack':
        return package(args)
    if not args.command:
        p.error('command required')
    if args.command == 'load':
        if not 0 < args.timeout <= 120:
            raise ValueError('timeout must be 0..120 seconds')
        m, data = manifest(args.manifest)
    dev = Device(args.bdf, args.allow_legacy_id)
    identity(dev)
    if args.command == 'vpd':
        return vpd(dev, args.native, args.direct)
    if args.command == 'status':
        return status(dev)
    if args.command == 'load':
        return load(dev, m, data, args.timeout)
    if args.command == 'selftest':
        return selftest(dev)
    if dev.read(4) & (2 | 8 | 32):
        raise ValueError('user region unavailable')
    if args.command == 'write':
        if args.offset == 0x100:
            raise ValueError('module ID is read-only')
        dev.write(args.offset, args.value)
        return dict(written=hex(args.value), offset=hex(args.offset))
    return dict(value=hex(dev.read(args.offset)))


if __name__ == '__main__':
    try:
        print(json.dumps(main(), indent=2))
    except (Exception,) as exc:
        print('ERROR: ' + str(exc), file=sys.stderr)
        sys.exit(1)

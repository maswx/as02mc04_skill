#!/usr/bin/env python3
"""Offline MMIO and manifest tests; never opens a PCI device."""
import argparse
import contextlib
import io
import swap_test
import json
import tempfile
import unittest
from unittest import mock
from pathlib import Path
import dfx

SID = '123456789abcdef00123456789abcdef'
DATA = dfx.SYNC + b'\x20\x00\x00\x00' * 300


class MMIO:
    def __init__(self, fault=False, complete=True, wrong_id=False):
        self.regs = {0: dfx.SIGNATURE, 4: 5, 16: 0, 20: 0, 0x100: 0x41444431}
        for i in range(4):
            self.regs[32 + i * 4] = (int(SID, 16) >> (i * 32)) & 0xffffffff
        self.words = []
        self.fault, self.complete, self.wrong_id = fault, complete, wrong_id

    def read(self, off):
        if off == 0x10c:
            a, b = self.regs.get(0x104, 0), self.regs.get(0x108, 0)
            if self.regs[0x100] == 0x53554231:
                return (a - b) & 0xffffffff
            return (a + b if self.regs[0x100] == 0x41444431 else a ^ b) & 0xffffffff
        return self.regs.get(off, 0)

    def write(self, off, value):
        if off == 8 and value == 1:
            self.regs[4], self.regs[16] = 7, 0
        elif off == 8 and value == 2:
            self.regs[4] &= ~2
            if self.wrong_id:
                self.regs[0x100] = 0
        elif off == 12:
            self.words.append(value)
            self.regs[16] += 1
            if self.fault:
                self.regs[4] |= 32
            elif self.complete and self.regs[16] == len(DATA) // 4:
                self.regs[4] |= 16
        else:
            self.regs[off] = value


class Tests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.path = Path(self.tmp.name)
        (self.path / 'add.bin').write_bytes(DATA)
        args = argparse.Namespace(bin=str(self.path / 'add.bin'), out=str(self.path / 'add.json'),
                                  shell_id=SID, module_id='0x41444431', name='add', partial=True, pr_verified=True)
        self.m = dfx.package(args)

    def tearDown(self):
        self.tmp.cleanup()

    def test_vpd_config(self):
        dev = MMIO()
        dev.vpd_path = self.path / 'vpd'
        config = self.path / 'config'
        config.write_bytes(bytes(256))
        with self.assertRaisesRegex(ValueError, 'terminal VPD'):
            dfx.config_vpd(dev)
        dev.vpd_path.touch()
        with self.assertRaisesRegex(ValueError, 'managed by Linux'):
            dfx.config_vpd(dev)
        dev.vpd_path.unlink()
        requested = []

        def write(fd, value, reg):
            self.assertEqual(reg, 0xb2)
            self.assertEqual(len(value), 2)
            requested.append(int.from_bytes(value, 'little'))
            return 2

        def read(fd, count, reg):
            if reg == 0xb0:
                return b'\x03\x00'
            off = requested[-1]
            if reg == 0xb2:
                return (off | 0x8000).to_bytes(count, 'little')
            self.assertEqual(reg, 0xb4)
            return bytes(range(off, off + count))

        with mock.patch('dfx.os.pread', read), mock.patch('dfx.os.pwrite', write):
            self.assertEqual(dfx.config_vpd(dev), bytes(range(80)))
            self.assertEqual(requested, list(range(0, 80, 4)))

    def test_vpd(self):
        import re
        rtl = (Path(__file__).resolve().parents[1] / 'rtl' / 'masw_vpd.sv').read_text()
        raw = bytes(int(x, 16) for x in re.findall(r"15'd[0-9]+: vpd_byte = 8'h([0-9a-f]+)", rtl))
        self.assertEqual(len(raw), 78)
        expected = dict(product='masw FPGA Accelerator', part='MASW-KU3P-001',
                        serial='MASW00000001', manufacturer='masw', firmware='1.0.0', checksum='OK')
        self.assertEqual(dfx.decode_vpd(raw), expected)
        dev = MMIO()
        dev.vpd_path = self.path / 'vpd'
        dev.vpd_path.write_bytes(raw)
        for off in range(0, 80, 4):
            dev.regs[0x40 + off] = int.from_bytes(raw[off:off+4], 'little')
        for native in (True, False):
            data = dfx.vpd(dev, native)
            data.pop('source')
            self.assertEqual(data, expected)
        for bad in (raw[:-1], raw.replace(b'masw', b'MASW', 1), raw[:7]):
            with self.assertRaises(ValueError):
                dfx.decode_vpd(bad)

    def test_package_load(self):
        m, data = dfx.manifest(self.path / 'add.json')
        dev = MMIO()
        result = dfx.load(dev, m, data, 1)
        self.assertFalse(result['isolated'])
        self.assertEqual(dev.words[0], 0xaa995566)
        self.assertEqual(result['words'], len(DATA) // 4)
        self.assertEqual(dfx.selftest(dev)['selftest'], 'passed')
        dev.regs[0x100] = 0x584f5231
        self.assertEqual(dfx.selftest(dev)['selftest'], 'passed')

    def test_sub_restores(self):
        dev = MMIO()
        dev.regs.update({0x100: 0x53554231, 0x104: 3, 0x108: 7})
        self.assertEqual(dfx.selftest(dev)['selftest'], 'passed')
        self.assertEqual(dev.read(0x10c), 0xfffffffc)

    def test_swap_sequence(self):
        class Demo(MMIO):
            def write(self, off, value):
                if off == 8 and value == 1:
                    self.words = []
                super().write(off, value)
                if off == 8 and value == 2:
                    self.regs[0x100] = self.words[-1]
        d = Demo()
        pair = [(dict(self.m, module_id=mid), DATA[:-4] + mid.to_bytes(4, 'big'))
                for mid in (0x41444431, 0x584f5231)]
        output = io.StringIO()
        with contextlib.redirect_stdout(output):
            swap_test.run(d, pair, 2, 1)
        self.assertIn('PASS: 4 live', output.getvalue())
        self.assertEqual(d.read(0x100), 0x41444431)

    def test_baseline(self):
        args = argparse.Namespace(bin=str(self.path / 'add.bin'), out=str(self.path / 'base.json'),
                                  shell_id=SID, module_id='0x41444431', name='add',
                                  partial=True, baseline=True, pr_verified=False)
        dfx.package(args)
        m, _ = dfx.manifest(args.out)
        self.assertFalse(m['pr_verified'])
        args.name = 'unverified'
        with self.assertRaises(ValueError):
            dfx.package(args)

    def test_fault_retains_diagnostics(self):
        dev = MMIO(fault=True)
        with self.assertRaises(RuntimeError):
            dfx.load(dev, self.m, DATA, 1)
        self.assertTrue(dev.read(4) & 2)
        self.assertTrue(dev.read(4) & 32)
        self.assertEqual(dev.read(16), 256)

    def test_timeout(self):
        dev = MMIO(complete=False)
        with self.assertRaises(RuntimeError):
            dfx.load(dev, self.m, DATA, 0.002)
        self.assertTrue(dev.read(4) & 2)

    def test_wrong_module_reisolates(self):
        dev = MMIO(wrong_id=True)
        with self.assertRaises(RuntimeError):
            dfx.load(dev, self.m, DATA, 1)
        self.assertTrue(dev.read(4) & 2)

    def test_bad_shell_never_writes(self):
        dev = MMIO()
        m = dict(self.m, shell_id='0' * 32)
        with self.assertRaises(ValueError):
            dfx.load(dev, m, DATA, 1)
        self.assertEqual(dev.words, [])

    def test_invalid_manifests(self):
        for key, value in [('version', 2), ('image_type', 'full'), ('pr_verified', False),
                           ('length', len(DATA) + 4), ('sha256', '0' * 64),
                           ('binary', '../add.bin'), ('shell_id', 'abc')]:
            m = dict(self.m)
            m[key] = value
            (self.path / 'bad.json').write_text(json.dumps(m))
            with self.assertRaises((ValueError, KeyError)):
                dfx.manifest(self.path / 'bad.json')

    def test_little_endian_rejected(self):
        (self.path / 'bad.bin').write_bytes(b'\x66\x55\x99\xaa')
        with self.assertRaises(ValueError):
            dfx.payload(self.path / 'bad.bin')

    def test_user_bounds(self):
        for off in ('0', '0x1041', '0x101', '0x500', '-4'):
            with self.assertRaises(ValueError):
                dfx.user_offset(off)


if __name__ == '__main__':
    unittest.main()

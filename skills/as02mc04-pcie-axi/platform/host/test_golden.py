#!/usr/bin/env python3
"""Offline fault tests for the SPI image and backup checks. No hardware access."""
import contextlib
import io
from pathlib import Path
import struct
import tempfile
import unittest
from unittest import mock

import golden


def record(kind, address, data):
    body = struct.pack('>BHB', len(data), address, kind) + data
    return ':' + (body + bytes([-sum(body) & 255])).hex().upper() + '\n'


class GoldenTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        root = Path(tmp.name)
        self.mcs, self.bit = root / 'golden.mcs', root / 'boot.bit'
        self.a, self.b, self.after = [root / name for name in ('a', 'b', 'after')]
        self.raw = golden.SYNC + golden.SPI + golden.ID
        head = b'\x00\x09' + bytes(9) + b'\x00\x01'
        for tag, field in zip(b'abcd', (b'platform_top;demo', b'xcku3p-ffvb676-2-e', b'date', b'time')):
            head += struct.pack('>BH', tag, len(field)) + field
        self.bit.write_bytes(head + struct.pack('>cI', b'e', len(self.raw)) + self.raw)
        self.eof = record(1, 0, b'')
        self.data = record(0, 0, self.raw)
        self.mcs.write_text(record(4, 0, bytes(2)) + self.data + self.eof)
        self.old = self.raw + b'original'.ljust(golden.SECTOR - len(self.raw), b'\xff') + b'other-slot'
        self.a.write_bytes(self.old)
        self.b.write_bytes(self.old)
        self.after.write_bytes(self.raw + self.old[len(self.raw):])

    def verify(self):
        with mock.patch.object(golden, 'TOTAL', len(self.old)), contextlib.redirect_stdout(io.StringIO()):
            golden.validate(self.mcs, self.a, self.b, self.after)

    def test_valid(self):
        self.verify()

    def test_mcs(self):
        for bad in (self.data, self.data + self.eof + self.eof, ':00000001FE\n',
                    record(0, 1, self.raw) + self.eof, record(0, 0, self.raw[::-1]) + self.eof,
                    record(4, 0, b'\x01\x00') + self.data + self.eof):
            self.mcs.write_text(bad)
            with self.assertRaises(ValueError):
                self.verify()
        self.mcs.write_text(self.data + self.eof)
        with mock.patch.object(golden, 'LIMIT', len(self.raw)-1), self.assertRaises(ValueError):
            self.verify()

    def test_backups(self):
        self.b.write_bytes(self.old[:-1] + b'x')
        with self.assertRaisesRegex(ValueError, 'backups differ'):
            self.verify()
        self.b = self.a
        with self.assertRaisesRegex(ValueError, 'backups differ'):
            self.verify()

    def test_readback(self):
        valid = self.after.read_bytes()
        for invalid in (valid[:-1], b'x' + valid[1:], valid[:-1] + b'x',
                        self.raw + b'\xff' + valid[len(self.raw)+1:]):
            self.after.write_bytes(invalid)
            with self.assertRaises(ValueError):
                self.verify()

    def test_boot_parameters(self):
        data = self.bit.read_bytes()
        for bad in (data[:-1], data.replace(golden.SPI, bytes(8)), data.replace(golden.ID, bytes(8))):
            self.bit.write_bytes(bad)
            with self.assertRaises(ValueError):
                self.verify()


if __name__ == '__main__':
    unittest.main()

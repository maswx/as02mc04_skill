"""Offline tests using synthetic PCI config and tiny fixture files only."""
from contextlib import redirect_stdout
import hashlib
import importlib.util
import io
from pathlib import Path
import struct
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parent


def host_module(name):
    spec = importlib.util.spec_from_file_location(name, str(ROOT / 'host' / (name + '.py')))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


status = host_module('status')
check = host_module('check')


class FieldTest(unittest.TestCase):
    def test_little_endian_stream(self):
        packet = bytes.fromhex('44332211 00000000 ff')
        self.assertEqual(check.expected_stream(packet, 0x01220344),
                         bytes.fromhex('00300010 44032201 bb'))

    def test_stage_guards(self):
        with tempfile.TemporaryDirectory() as tmp, redirect_stdout(io.StringIO()):
            pci = Path(tmp) / '0000:13:00.0'
            pci.mkdir()
            cfg = pci / 'config'

            def configure(ctrl=0, sts=0, vendor=0x904810ee, version=0x6d617377):
                raw = bytearray(4096)
                for offset, value in [(0, vendor), (0x48, 0x807005), (0x350, 0x4801000b),
                                      (0x354, 0x02c10001), (0x35c, version),
                                      (0x360, sts), (0x364, ctrl)]:
                    struct.pack_into('<I', raw, offset, value)
                cfg.write_bytes(raw)

            configure()
            status.inspect(pci, 'waiting')
            with self.assertRaises(ValueError):
                status.inspect(pci, 'running')
            (pci / 'driver').symlink_to(pci.parent)
            with self.assertRaises(ValueError):
                status.inspect(pci, 'waiting')
            (pci / 'driver').unlink()
            configure(0x1000, 4)
            status.inspect(pci, 'running')
            for state in [dict(ctrl=0x1000), dict(ctrl=0x101), dict(sts=1),
                          dict(sts=0x100), dict(vendor=0x1017dabc), dict(version=0)]:
                configure(**state)
                with self.subTest(state=state), self.assertRaises(ValueError):
                    status.inspect(pci, 'waiting')

    def test_module_is_bound_to_base_and_exact_image(self):
        with tempfile.TemporaryDirectory() as tmp:
            kit, out = Path(tmp) / 'kit', Path(tmp) / 'build'
            (kit / 'add').mkdir(parents=True)

            def manifest(directory, name, files):
                rows = []
                for filename in files:
                    h = hashlib.sha256((directory / filename).read_bytes()).hexdigest()
                    rows.append('{}  {}\n'.format(h, filename))
                (directory / name).write_text(''.join(rows))

            def make(target, ok):
                result = subprocess.run(['make', '-C', str(ROOT), target,
                                         'KIT='+str(kit), 'OUT='+str(out), 'NAME=demo'],
                                        stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
                self.assertEqual(result.returncode == 0, ok, result.stdout)

            base = ['locked.dcp', 'add/routed.dcp', 'add/masw_tandem1.bit',
                    'add/masw_tandem2.bit', 'add/stage1.mcs']
            for f in base:
                (kit / f).write_bytes(f.encode())
            manifest(kit, 'base.sha256', base)
            make('import-base', True)
            make('import-base', False)
            (out / 'demo').mkdir()
            files = ['base.sha256', 'demo/masw_tandem2.bit', 'demo/update.bit']
            for f in files[1:]:
                (out / f).write_bytes(f.encode())
            manifest(out, 'demo/module.sha256', files)
            make('verify-module', True)
            (out / files[1]).write_bytes(b'other bitstream')
            make('verify-module', False)
            manifest(out, 'demo/module.sha256', files[1:])
            make('verify-module', False)
            manifest(out, 'demo/module.sha256', files)
            (out / base[0]).write_bytes(b'different base')
            manifest(out, 'base.sha256', base)
            make('verify-module', False)


if __name__ == '__main__':
    unittest.main()

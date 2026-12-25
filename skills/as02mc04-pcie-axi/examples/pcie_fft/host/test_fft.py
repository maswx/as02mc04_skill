"""Run with python3 -m unittest discover -s host -v from pcie_fft."""
import ctypes
import json
import math
from pathlib import Path
import stat
import struct
import tempfile
import unittest
from unittest import mock

import fft
import serve


class FFTTests(unittest.TestCase):
    def test_live_inputs(self):
        self.assertEqual(serve.read_request(b"tone=125000&amplitude=0.625"), (125000, 0.625))
        for body in (b"tone=512000&amplitude=1", b"tone=nan&amplitude=1",
                     b"tone=1&amplitude=inf", b"tone=2&tone=3&amplitude=1",
                     b"tone=100&amplitude=1&device=test"):
            with self.assertRaises(ValueError):
                serve.read_request(body)

    def test_live_bins_come_from_dma(self):
        # Give DMA a distinct DC value within tolerance of the CPU reference.
        raw = struct.pack("<ii", 17, 0) + bytes(8192 - 8)
        with tempfile.TemporaryDirectory() as directory, \
                mock.patch.object(serve, "check_channels") as check, \
                mock.patch.object(fft, "dma_frame", return_value=raw) as dma:
            path = Path(directory)
            fft.run("reference", path)
            reports = [path / "index.html"]
            dashboard = serve.Dashboard(reports)
            self.assertNotIn("/live", dashboard.pages)
            with self.assertRaises(ValueError):
                serve.Dashboard(reports, "/dev/test", "0000:13:00.0")
            dashboard.device, dashboard.bdf = "/dev/test", "0000:13:00.0"
            frame = json.loads(dashboard.capture(125000, 0, True).decode("utf-8"))
            self.assertEqual(frame["bins"][0], [17, 0])
            self.assertEqual(frame["max_error"], 17)
            self.assertTrue(frame["passed"])
            self.assertFalse(dashboard.output.exists())
            check.assert_called_with(dashboard.device, dashboard.bdf)
            dma.assert_called_once_with(dashboard.device, bytes(4096))
            dma.side_effect = OSError("DMA failed")
            with self.assertRaisesRegex(OSError, "DMA failed"):
                dashboard.capture(125000, 0, True)
            self.assertEqual(dashboard.sequence, 1)

    def test_reference_against_direct_dft(self):
        samples = [3, -2, 7, 1, 0, -4, 8, 5]
        result = fft.reference_fft(samples)
        for k, value in enumerate(result):
            direct = sum(x * complex(math.cos(-2 * math.pi * k * n / 8),
                                     math.sin(-2 * math.pi * k * n / 8))
                         for n, x in enumerate(samples))
            self.assertLess(abs(value - direct), 1e-12)

    def test_default_samples_and_stimulus(self):
        samples = fft.generate_samples()
        self.assertEqual(len(samples), 1024)
        self.assertEqual(samples[0], 0)
        self.assertLessEqual(max(abs(x) for x in samples), 24575)
        self.assertEqual(len(fft.pack_input(samples)), 4096)
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "input.hex"
            self.assertEqual(fft.main(["--emit-stimulus", str(path)]), 0)
            words = path.read_text().splitlines()
            self.assertEqual(len(words), 1024)
            self.assertTrue(all(len(word) == 8 for word in words))
            self.assertEqual([int(word, 16) for word in words], [x & 65535 for x in samples])

    def test_dma_one_aligned_transfer_each_direction(self):
        payload = fft.pack_input(fft.generate_samples())
        capture = bytes(8192)
        def write(fd, buffer):
            self.assertEqual(fd, 10)
            self.assertEqual(ctypes.addressof(ctypes.c_char.from_buffer(buffer)) % 4096, 0)
            self.assertEqual(buffer[:], payload)
            return 4096
        def readinto(buffer):
            self.assertEqual(ctypes.addressof(ctypes.c_char.from_buffer(buffer)) % 4096, 0)
            buffer[:] = capture
            return 8192

        with mock.patch("builtins.open") as reader, \
                mock.patch.object(fft.os, "fstat", return_value=mock.Mock(st_mode=stat.S_IFCHR)), \
                mock.patch.object(fft.os, "open", return_value=10) as opened, \
                mock.patch.object(fft.os, "close") as closed, \
                mock.patch.object(fft.os, "write", side_effect=write) as written:
            read = reader.return_value.__enter__.return_value.readinto
            read.side_effect = readinto
            self.assertEqual(fft.dma_frame("/dev/xdma0", payload), capture)
            reader.assert_called_once_with("/dev/xdma0_c2h_0", "rb", buffering=0)
            opened.assert_called_once_with("/dev/xdma0_h2c_0", fft.os.O_WRONLY)
            closed.assert_called_once_with(10)
            self.assertEqual(written.call_count, 1)
            self.assertEqual(read.call_count, 1)

    def test_dma_short_and_failed_transfers(self):
        for written, read in [(4095, 8192), (4096, 8191)]:
            with mock.patch("builtins.open") as reader, \
                    mock.patch.object(fft.os, "fstat", return_value=mock.Mock(st_mode=stat.S_IFCHR)), \
                    mock.patch.object(fft.os, "open", return_value=10), \
                    mock.patch.object(fft.os, "close"), \
                    mock.patch.object(fft.os, "write", return_value=written):
                reader.return_value.__enter__.return_value.readinto.return_value = read
                with self.assertRaisesRegex(IOError, "short"):
                    fft.dma_frame("/dev/test", bytes(4096))
        with mock.patch("builtins.open", side_effect=OSError("device missing")), \
                mock.patch.object(fft.os, "write") as write:
            with self.assertRaisesRegex(OSError, "device missing"):
                fft.dma_frame("/dev/test", bytes(4096))
            write.assert_not_called()

    def test_reject_regular_files_as_devices(self):
        with tempfile.TemporaryDirectory() as directory:
            prefix = str(Path(directory) / "xdma0")
            Path(prefix + "_c2h_0").write_bytes(bytes(8192))
            target = Path(prefix + "_h2c_0")
            target.write_bytes(b"unchanged")
            with self.assertRaisesRegex(ValueError, "character devices"):
                fft.dma_frame(prefix, bytes(4096))
            self.assertEqual(target.read_bytes(), b"unchanged")

    def test_reference_xsim_and_failure_report(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "viewer.html").write_text("<script>const data=__FFT_JSON__;</script>")
            with mock.patch.object(fft, "__file__", str(root / "fft.py")):
                result = fft.run("reference", root / "reference")
                self.assertTrue(result["passed"])
                self.assertLess(result["max_error"], 1)
                raw = (root / "reference" / "output.bin").read_bytes()
                capture = root / "capture.bin"
                capture.write_bytes(raw)
                result = fft.run("xsim", root / "xsim", capture=capture)
                self.assertTrue(result["passed"])
                self.assertEqual(result["source"], "xsim")
                html = (root / "xsim" / "index.html").read_text()
                data = json.loads(html[len("<script>const data="):-len(";</script>")])
                self.assertEqual(len(data["bins"]), 1024)
                capture.write_bytes(bytes(8192))
                self.assertFalse(fft.run("xsim", root / "bad", capture=capture)["passed"])

    def test_real_viewer_and_single_bad_bin(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory)
            result = fft.run("reference", path)
            self.assertEqual(max(range(513), key=lambda k: abs(complex(*result["bins"][k]))), 37)
            html = (path / "index.html").read_text(encoding="utf-8")
            self.assertNotIn("__FFT_JSON__", html)
            self.assertIn('"source": "reference"', html)
            self.assertEqual((path / "input.bin").stat().st_size, 4096)
            capture = path / "capture.bin"
            raw = bytearray((path / "output.bin").read_bytes())
            struct.pack_into("<i", raw, 8 * 1023, 10000)
            capture.write_bytes(raw)
            self.assertFalse(fft.run("xsim", path, capture=capture)["passed"])

    def test_validation(self):
        for kwargs in ({"fs": 0}, {"tone": -1}, {"amplitude": 1.1}, {"tone": float("nan")}):
            with self.assertRaises(ValueError):
                fft.generate_samples(**kwargs)
        with self.assertRaises(ValueError):
            fft.decode_output(bytes(8191))
        with self.assertRaises(ValueError):
            fft.decode_output(struct.pack("<ii", 1 << 26, 0) * 1024)


if __name__ == "__main__":
    unittest.main()

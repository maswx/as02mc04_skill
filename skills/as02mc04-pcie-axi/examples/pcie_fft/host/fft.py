#!/usr/bin/env python3
"""Generate and verify one 1024-point complex FFT frame (Python 3.6+)."""
import argparse
import cmath
from datetime import datetime
import json
import math
import mmap
import os
from pathlib import Path
import stat
import struct
import sys

POINTS = 1024
# Absolute error in unscaled complex integer units, see README for measured cases.
TOLERANCE = 512.0


def generate_samples(fs=1024000.0, tone=37000.0, amplitude=0.75):
    if not math.isfinite(fs) or fs <= 0:
        raise ValueError("fs must be positive and finite")
    if not math.isfinite(tone) or not 0 <= tone <= fs / 2:
        raise ValueError("tone must be between zero and fs/2")
    if not math.isfinite(amplitude) or not 0 <= amplitude <= 1:
        raise ValueError("amplitude must be between zero and one")
    return [int(round(32767 * amplitude * math.sin(2 * math.pi * (tone / fs) * i)))
            for i in range(POINTS)]


def reference_fft(samples):
    """Floating-point radix-2 DFT, forward sign, no normalization."""
    values = [complex(x) for x in samples]
    n = len(values)
    if n == 0 or n & (n - 1):
        raise ValueError("FFT length must be a positive power of two")
    j = 0
    for i in range(1, n):
        bit = n >> 1
        while j & bit:
            j ^= bit
            bit >>= 1
        j ^= bit
        if i < j:
            values[i], values[j] = values[j], values[i]
    width = 2
    while width <= n:
        for start in range(0, n, width):
            for k in range(width // 2):
                even = values[start + k]
                odd = values[start + k + width // 2] * cmath.exp(-2j * math.pi * k / width)
                values[start + k] = even + odd
                values[start + k + width // 2] = even - odd
        width *= 2
    return values


def pack_input(samples):
    return b"".join(struct.pack("<hh", x, 0) for x in samples)


def decode_output(data):
    if len(data) != POINTS * 8:
        raise ValueError("output must contain exactly 8192 bytes (got {})".format(len(data)))
    bins = list(struct.iter_unpack("<ii", data))
    if any(not -(1 << 26) <= x < (1 << 26) for pair in bins for x in pair):
        raise ValueError("output contains values that are not sign-extended signed 27-bit integers")
    return bins


def dma_frame(device, payload):
    """Exactly one page-aligned H2C write and one page-aligned C2H read."""
    if len(payload) != 4096:
        raise ValueError("input must contain exactly 4096 bytes")
    with mmap.mmap(-1, 4096) as tx, mmap.mmap(-1, 8192) as rx:
        tx[:] = payload
        # Claim the streaming reader first. A failed open must not leave
        # the board holding a reply. Unbuffered readinto uses read(2).
        with open(device + "_c2h_0", "rb", buffering=0) as reader:
            fd = os.open(device + "_h2c_0", os.O_WRONLY)
            try:
                for channel in (reader.fileno(), fd):
                    if not stat.S_ISCHR(os.fstat(channel).st_mode):
                        raise ValueError("XDMA requires H2C and C2H character devices")
                count = os.write(fd, tx)
                if count != len(tx):
                    raise IOError("short H2C transfer: {} of 4096 bytes".format(count))
                count = reader.readinto(rx)
                if count != len(rx):
                    raise IOError("short C2H transfer: {} of 8192 bytes".format(count))
                return rx[:]
            finally:
                os.close(fd)


def emit_stimulus(path, samples):
    # Each word is {imaginary[15:0], real[15:0]} for $readmemh.
    Path(path).write_text("".join("{:08x}\n".format(x & 0xffff) for x in samples))


def run(source, output, fs=1024000.0, tone=37000.0, amplitude=0.75,
        device="/dev/xdma0", capture=None):
    samples = generate_samples(fs, tone, amplitude)
    payload = pack_input(samples)
    expected = reference_fft(samples)
    if source == "reference":
        raw = b"".join(struct.pack("<ii", round(x.real), round(x.imag)) for x in expected)
    elif source == "xdma":
        raw = dma_frame(device, payload)
    elif source == "xsim":
        if capture is None:
            raise ValueError("--capture is required for --source xsim")
        raw = Path(capture).read_bytes()
    else:
        raise ValueError("unknown source: {}".format(source))
    bins = decode_output(raw)
    max_error = max(abs(complex(*pair) - ref) for pair, ref in zip(bins, expected))
    result = dict(source=source, fs=fs, tone=tone, amplitude=amplitude, samples=samples,
                  bins=bins, max_error=max_error, tolerance=TOLERANCE, passed=max_error <= TOLERANCE)
    if source == "xdma":
        node = Path("/sys/class/xdma") / (Path(device).name + "_c2h_0")
        if node.exists():
            result["bdf"] = node.resolve().parents[1].name
        result["captured"] = datetime.now().astimezone().strftime("%Y-%m-%d %H:%M:%S %z")
    if output is None:
        return result  # Continuous capture stays in host memory.
    template = Path(__file__).resolve().parent / "viewer.html"
    html = template.read_text(encoding="utf-8")
    if "__FFT_JSON__" not in html:
        raise ValueError("viewer.html is missing __FFT_JSON__")
    destination = Path(output)
    destination.mkdir(parents=True, exist_ok=True)
    (destination / "input.bin").write_bytes(payload)
    (destination / "output.bin").write_bytes(raw)
    (destination / "index.html").write_text(
        html.replace("__FFT_JSON__", json.dumps(result, allow_nan=False)), encoding="utf-8")
    return result


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", choices=("reference", "xdma", "xsim"))
    parser.add_argument("--device", default="/dev/xdma0", help="XDMA device prefix")
    parser.add_argument("--output", default="fft-output")
    parser.add_argument("--capture", help="raw 8192-byte XSim output capture")
    parser.add_argument("--fs", type=float, default=1024000.0)
    parser.add_argument("--tone", type=float, default=37000.0)
    parser.add_argument("--amplitude", type=float, default=0.75)
    parser.add_argument("--emit-stimulus", metavar="PATH")
    args = parser.parse_args(argv)
    if args.source is None and args.emit_stimulus is None:
        parser.error("--source is required unless using --emit-stimulus alone")
    if args.source == "xsim" and args.capture is None:
        parser.error("--source xsim requires --capture")
    try:
        if args.emit_stimulus:
            emit_stimulus(args.emit_stimulus, generate_samples(args.fs, args.tone, args.amplitude))
        if args.source is None:
            return 0
        result = run(args.source, args.output, args.fs, args.tone, args.amplitude,
                     args.device, args.capture)
        print("{}: max complex-bin error {:.3f}; {}".format(
            args.source, result["max_error"], "PASS" if result["passed"] else "FAIL"))
        print("Report: " + (Path(args.output) / "index.html").resolve().as_uri())
        return 0 if result["passed"] else 1
    except (OSError, ValueError) as exc:
        print("fft: {}".format(exc), file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())

#!/usr/bin/env python3
"""Check KU3P raw backups, boot.bit vs Intel HEX, and post-write contents."""
import argparse
import hashlib
from pathlib import Path
import sys

TOTAL = 32 << 20
LIMIT = 16 << 20
SECTOR = 65536
SYNC = bytes.fromhex('aa995566')
ID = bytes.fromhex('30018001 04a63093')
SPI = bytes.fromhex('3003e001 0000066c')  # quad SPI 32-bit address, opcode 6c


def require(condition, message):
    if not condition:
        raise ValueError(message)


def decode_mcs(path):
    base = 0
    image = bytearray()
    eof = False
    with path.open('r', encoding='ascii') as lines:
        for number, line in enumerate(lines, 1):
            err = 'invalid MCS record at line {}'.format(number)
            require(not eof and line.startswith(':'), err)
            record = bytes.fromhex(line[1:].rstrip('\r\n'))
            require(len(record) >= 5 and len(record) == record[0]+5 and sum(record) % 256 == 0, err)
            addr = int.from_bytes(record[1:3], 'big')
            kind = record[3]
            data = record[4:-1]
            if kind == 0:
                require(base + addr == len(image) and len(image)+len(data) <= LIMIT,
                        'noncontiguous image, wrong offset or second slot overlap')
                image.extend(data)
            elif kind in (2, 4):
                require(len(data) == 2 and not addr, err)
                base = int.from_bytes(data, 'big') << (16 if kind == 4 else 4)
            elif kind == 1:
                require(not data and not addr, err)
                eof = True
            else:
                raise ValueError(err)
    require(eof and image, 'missing end of file or empty image')
    return bytes(image)


def payload(bit):
    data = bit.read_bytes()
    require(data[:2] == bytes([0, 9]) and data[11:13] == bytes([0, 1]), 'unexpected bitstream header')
    offset = 13
    fields = {}
    for tag in b'abcd':
        require(data[offset:offset+1] == bytes([tag]), 'invalid Vivado metadata')
        size = int.from_bytes(data[offset+1:offset+3], 'big')
        fields[tag] = data[offset+3:offset+3+size]
        offset += 3+size
    require(fields[97].startswith(b'platform_top;') and fields[98].startswith(b'xcku3p-ffvb676'),
            'expected platform_top for XCKU3P-FFVB676')
    raw = data[offset+5:]
    require(data[offset:offset+1] == b'e' and int.from_bytes(data[offset+1:offset+5], 'big') == len(raw),
            'truncated bitstream')
    require(SYNC in raw[:256] and ID in raw[:512] and SPI in raw[:512], 'wrong part or SPI parameters')
    return raw


def validate(mcs, before, second, after=None):
    old = before.read_bytes()
    require(len(old) == TOTAL and ID in old[:512] and SPI in old[:512], 'unexpected original flash or layout')
    require(not before.samefile(second) and second.read_bytes() == old, 'independent backups differ')
    raw = payload(mcs.with_name('boot.bit'))
    image = decode_mcs(mcs)
    require(image.startswith(raw) and not image[len(raw):].strip(b'\xff'), 'MCS and boot.bit differ')
    boundary = (len(image)+SECTOR-1) // SECTOR * SECTOR
    print('Original SHA256', hashlib.sha256(old).hexdigest())
    print('Golden payload SHA256', hashlib.sha256(raw).hexdigest())
    print('Image bytes={}  sector limit (exclusive)=0x{:08x}'.format(len(image), boundary))
    if after:
        actual = after.read_bytes()
        require(len(actual) == TOTAL and actual.startswith(image), 'flash image mismatch')
        require(actual[len(image):] == old[len(image):], 'flash outside the MCS payload has changed')
        print('PASS: golden image and unchanged bytes beyond MCS payload')
    else:
        print('PASS: two backups and bounded SPIx4 image match')


if __name__ == '__main__':
    p = argparse.ArgumentParser(description=__doc__)
    for name in ('mcs', 'before', 'second'):
        p.add_argument(name, type=Path)
    p.add_argument('--after', type=Path)
    try:
        validate(**vars(p.parse_args()))
    except (OSError, ValueError) as error:
        sys.exit('ERROR: ' + str(error))

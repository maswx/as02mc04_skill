#!/usr/bin/env python3
"""Check only a confirmed masw Field Updates ADD/SUB/MUX/XOR demonstration image."""
import argparse
from contextlib import ExitStack
import fcntl
import mmap
import os
from pathlib import Path
import re
import select
import struct
import time


def require(ok, message):
    if not ok:
        raise RuntimeError(message)


def read(fd, off):
    return struct.unpack('<I', os.pread(fd, 4, off))[0]


def write(fd, off, value):
    require(os.pwrite(fd, struct.pack('<I', value), off) == 4, 'short register write')


def irq_count(irq):
    lines = Path('/proc/interrupts').read_text().splitlines()
    cpu = len(lines[0].split())
    for row in lines[1:]:
        fields = row.split()
        if fields and fields[0] == irq+':' and 'xdma' in fields[cpu+1:]:
            return sum(map(int, fields[1:cpu+1]))
    raise RuntimeError('missing XDMA IRQ '+irq)


def expected_stream(data, mask):
    # AXI-Lite words and the eight 32-bit lanes of each beat are little-endian.
    key = struct.pack('<I', mask)
    return bytes(b ^ key[i % 4] for i, b in enumerate(data))


def run(a):
    require(re.fullmatch(r'[0-9a-f]{4}:[0-9a-f]{2}:[01][0-9a-f]\.[0-7]', a.bdf), 'need full BDF')
    require(re.fullmatch('/dev/xdma[0-9]+', a.device), 'need /dev/xdmaN')
    pci = (Path('/sys/bus/pci/devices')/a.bdf).resolve()
    require((pci/'driver').resolve().name == 'xdma', 'expected XDMA driver')
    ids = tuple((pci/k).read_text().strip() for k in ('vendor', 'device'))
    if a.legacy:
        require(ids == ('0xdabc','0x1017') and a.bdf == '0000:13:00.0' and
                pci.parent.name == '0000:00:17.0' and
                'VMware' in Path('/sys/class/dmi/id/product_name').read_text(), 'unexpected lab VM')
    else:
        require(ids == ('0x10ee','0x9048'), 'unexpected PCI ID')
    with ExitStack() as stack:
        def node(suffix, mode=os.O_RDONLY):
            fd = os.open(a.device+'_'+suffix, mode)
            stack.callback(os.close, fd)
            num = os.fstat(fd).st_rdev
            dev = Path('/sys/dev/char/{}:{}'.format(os.major(num), os.minor(num)))
            require(pci in dev.resolve().parents or (dev/'device').resolve()==pci, 'BDF mismatch')
            return fd
        user = node('user', os.O_RDWR)
        fcntl.flock(user, fcntl.LOCK_EX | fcntl.LOCK_NB)
        require(read(user,0)==0x6d617377, 'missing masw')
        image_id = {'sub':0x53554231, 'add':0x41444431, 'mux':0x4d555831, 'xor':0x584f5231}[a.confirm_image]
        require(read(user,24)==image_id, 'module ID mismatch')
        require(read(user,4)&5 == 1, 'link down or IRQ already pending')
        x = node('control')
        require(read(x,0x2000)>>16==0x1fc2 and read(x,0x3000)>>16==0x1fc3, 'BAR2 mismatch')
        if a.test=='registers':
            original = read(user,16)
            try:
                for v in (0, 1, 0xffffffff, 0xdecafbad):
                    write(user,16,v)
                    if a.confirm_image == 'xor':
                        expected = v ^ 0xffffffff
                    elif a.confirm_image == 'mux':
                        expected = (v >> (16 if v >> 31 else 0)) & 0x7fff
                    else:
                        expected = (v + (-1 if a.confirm_image=='sub' else 1)) & 0xffffffff
                    require(read(user,20)==expected,'AXI-Lite mismatch')
            finally:
                write(user,16,original)
            print('PASS masw AXI-Lite',a.confirm_image)
            return
        if a.test=='dma':
            tx,rx = [stack.enter_context(mmap.mmap(-1,4096)) for _ in range(2)]
            writer = node('h2c_0',os.O_WRONLY)
            reader = stack.enter_context(os.fdopen(node('c2h_0'), 'rb', buffering=0, closefd=False))
            tx[:] = os.urandom(len(tx))
            # Post C2H first. The one-beat stream register cannot hold a page.
            from concurrent.futures import ThreadPoolExecutor
            use_xor = a.confirm_image == 'xor'
            mask = 0x01220344
            expected = expected_stream(tx[:], mask) if use_xor else tx[:]
            if use_xor:
                original = read(user,16)
            try:
                if use_xor:
                    write(user,16,mask)
                    require(read(user,16)==mask, 'mask readback mismatch')
                with ThreadPoolExecutor(max_workers=1) as pool:
                    reply = pool.submit(reader.readinto, rx)
                    require(os.write(writer,tx)==len(tx),'short H2C')
                    require(reply.result(timeout=15)==len(rx) and rx[:]==expected,'C2H mismatch')
            finally:
                if use_xor:
                    write(user,16,original)
            print('PASS 4096-byte stream', 'XOR' if use_xor else 'loopback')
            return
        vec = list((pci/'msi_irqs').iterdir())
        require(len(vec)==1 and vec[0].read_text().strip()=='msi', 'expected a single MSI')
        irq = vec[0].name
        require(read(x,0x3014)&3==1 and read(user,4)&2, 'MSI not enabled in FPGA')
        require(read(x,0x2004)&1 and not read(x,0x2040)&1,'IRQ0 masked or busy')
        event = node('events_0')
        poll = select.poll()
        poll.register(event,select.POLLIN)
        for i in range(a.count):
            require(not poll.poll(0) and not read(user,4)&4, 'stale IRQ')
            before, ack = irq_count(irq), read(user,12)
            write(user,8,1)
            events = poll.poll(1000)
            after, state, sent = irq_count(irq), read(user,4), read(user,12)
            ok = bool(events and events[0][1]&select.POLLIN and os.read(event,4)==struct.pack('<I',1))
            if not ok or i==0:
                print('IRQ {} Linux {} -> {}, FPGA ACK {} -> {}, status={:#x}, request={}, pending={}, event={}'.format(
                    irq,before,after,ack,sent,state,read(x,0x2040),read(x,0x2048),int(ok)),flush=True)
            require(state&4 and sent==(ack+1)&0xffffffff,'missing FPGA ACK, inspect device')
            write(user,8,2)
            deadline=time.monotonic()+0.1
            while read(user,4)&4:
                require(time.monotonic()<deadline,'IRQ remained high')
            require(ok and after>before,'MSI delivery failed')
        print('PASS {} MSI events'.format(a.count))


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('test',choices=['registers','dma','msi'])
    parser.add_argument('--bdf',required=True)
    parser.add_argument('--device',required=True)
    parser.add_argument('--confirm-image',choices=['add','sub','mux','xor'],required=True)
    parser.add_argument('--legacy',action='store_true',help='verified old lab passthrough only')
    parser.add_argument('--count',type=int,default=1)
    args=parser.parse_args()
    if args.count<1:
        parser.error('positive count required')
    try:
        run(args)
    except (RuntimeError, OSError) as error:
        parser.exit(1, "FAIL {}\n".format(error))

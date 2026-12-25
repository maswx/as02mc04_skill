#!/usr/bin/env python3
"""Build a fresh KU3P platform or independently implement one replacement RM."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import secrets
import subprocess
import sys

SRC = Path(__file__).resolve().parent
HOST = SRC / 'host' / 'dfx.py'
DEFAULT = SRC.parent / 'build' / 'dfx'
ADD = 0x41444431
XOR = 0x584f5231


def vivado(work, step, *args):
    cmd = [os.environ.get('VIVADO_BIN', 'vivado'), '-mode', 'batch', '-source',
           str(SRC / 'tcl' / (step + '.tcl'))]
    if args:
        cmd.extend(['-tclargs'] + [str(a) for a in args])
    log = work / (step + '.log')
    print('Running {} in {} (log {})'.format(step, work, log), flush=True)
    with log.open('w') as stream:
        rc = subprocess.call(cmd, cwd=str(work), stdout=stream, stderr=subprocess.STDOUT)
    lines = log.read_text(errors='replace').splitlines()
    if rc or any(line.startswith(('ERROR:', 'CRITICAL WARNING:')) for line in lines):
        for line in lines:
            if line.startswith(('ERROR:', 'CRITICAL WARNING:')):
                print(line, file=sys.stderr)
        raise RuntimeError('Vivado failed or reported a critical warning. See ' + str(log))
    for line in lines:
        if line.startswith(('ROUTE_PASS ', 'PR_VERIFY_PASS', 'IMAGE_PASS ')):
            print(line)


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def platform_record(root):
    return dict(shell_id=(root / 'shell.id').read_text().strip(),
                base_sha256=digest(root / 'base.dcp'),
                locked_sha256=digest(root / 'locked.dcp'))


def emit(root, name, mid):
    work = root / name
    is_base = name == 'add'
    checkpoint = root / 'base.dcp' if is_base else work / 'routed.dcp'
    vivado(work, 'images', checkpoint, name)
    subprocess.check_call([sys.executable, str(HOST), 'pack', '--bin', str(work / (name + '.bin')),
                           '--out', str(work / (name + '.json')), '--shell-id',
                           (root / 'shell.id').read_text().strip(), '--module-id', hex(mid),
                           '--name', name, '--partial', '--baseline' if is_base else '--pr-verified'])


def build_module(root, name, mid, rtl, sim_script=None):
    if not re.fullmatch('[A-Za-z][A-Za-z0-9_-]*', name) or name.lower() in ('core','add'):
        raise ValueError('Choose a unique RM name, excluding add/core')
    if not 0 <= mid <= 0xffffffff or mid == ADD:
        raise ValueError('Use a distinct uint32 module ID')
    if json.loads((root / 'platform.json').read_text()) != platform_record(root):
        raise ValueError('Checkpoints or shell.id changed since platform build')
    work = root / name
    work.mkdir()
    if sim_script is None:
        vivado(work, 'rm', rtl.resolve(), 'user.dcp')
    else:
        # Check the actual out-of-context netlist before spending time on DFX routing.
        vivado(work, 'rm', rtl.resolve(), 'user.dcp', 'user_funcsim.v')
        print('Checking synthesized user_top with the project testbench', flush=True)
        subprocess.check_call(['bash', str(sim_script), str(work / 'user_funcsim.v')], cwd=str(work))
    vivado(work, 'module')
    emit(root, name, mid)


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--out', type=Path, default=DEFAULT, help='Platform build directory')
    actions = p.add_subparsers(dest='command')
    actions.add_parser('base', help='Build a new static design plus the initial ADD module')
    actions.add_parser('demo', help='Build a new base and independently implement XOR')
    rm = actions.add_parser('module', help='Reuse a verified base, without rebuilding XDMA')
    rm.add_argument('name')
    rm.add_argument('module_id', type=lambda s: int(s, 0))
    rm.add_argument('rtl', type=Path)
    a = p.parse_args()
    root = a.out.resolve()
    if a.command == 'module':
        return build_module(root, a.name, a.module_id, a.rtl)
    if not a.command:
        p.error('choose base, demo or module')
    root.mkdir(parents=True, exist_ok=False)
    sid = secrets.token_hex(16)
    (root / 'shell.id').write_text(sid + '\n')
    (root / 'add').mkdir()
    vivado(root, 'ip')
    vivado(root / 'add', 'rm', SRC / 'rm' / 'add', 'user.dcp')
    vivado(root, 'static', sid)
    vivado(root, 'base')
    (root / 'platform.json').write_text(json.dumps(platform_record(root), indent=2) + '\n')
    emit(root, 'add', ADD)
    if a.command == 'demo':
        build_module(root, 'xor', XOR, SRC / 'rm' / 'xor')


if __name__ == '__main__':
    try:
        main()
    except (ValueError, RuntimeError, OSError, subprocess.CalledProcessError) as exc:
        sys.exit(str(exc))

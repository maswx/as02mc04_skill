#!/usr/bin/env python3
"""Prepare an AS02MC04 IP lab or use the bundled golden platform directly."""
import argparse
import json
import os
from pathlib import Path
import re
import shutil
import sys

sys.dont_write_bytecode = True
ROOT = Path(__file__).resolve().parent
sys.path[:0] = [str(ROOT / 'platform'), str(ROOT / 'platform/host')]
import build
import dfx
import golden
import guide
import swap_test

BUNDLE = ROOT / 'assets/golden'
WORK = ROOT / 'build/dfx'
# Pin the revision independently of a writable project and its generated modules.
RELEASE = '2cfbdde92cd097bcea43736c2d6c6c1dda092e56849bb2c5841df3480a0b584a'
EXAMPLES = {'add': build.ADD, 'xor': build.XOR, 'sub': 0x53554231, 'mul': 0x4d554c31}


def verify(root, full=False):
    sums = root / 'SHA256SUMS'
    if not sums.is_file() or build.digest(sums) != RELEASE:
        raise ValueError('missing or mismatched golden release at ' + str(root))
    files = []
    for line in sums.read_text().splitlines():
        sha, name = line.split('  ', 1)
        path = root / name
        if path.is_symlink() or not path.is_file() or build.digest(path) != sha:
            raise ValueError('missing or damaged golden file: ' + name)
        files.append(name)
    record = build.platform_record(root)
    if json.loads((root / 'platform.json').read_text()) != record:
        raise ValueError('DCPs and platform.json disagree')
    sid = record['shell_id']
    for name, mid in EXAMPLES.items():
        m, _ = dfx.manifest(root / name / (name + '.json'))
        if m['shell_id'] != sid or m['module_id'] != mid or m['name'] != name:
            raise ValueError('wrong example identity: ' + name)
    if full and golden.payload(root / 'add/boot.bit') != golden.decode_mcs(root / 'add/golden.mcs'):
        raise ValueError('boot.bit and golden.mcs differ')
    return sid, files


def init(dest):
    if not BUNDLE.is_dir():
        raise ValueError('run init from the installed skill, not a generated workspace')
    dest = dest.expanduser().resolve()
    if dest.exists():
        raise ValueError('choose a new project directory, existing paths are never replaced')
    if ROOT == dest or ROOT in dest.parents:
        raise ValueError('choose a project directory outside the installed skill')
    sid, names = verify(BUNDLE, full=True)
    dest.mkdir(parents=True)
    ignore = shutil.ignore_patterns('build', '__pycache__', '.Xil', '*.jou', '*.log', '*.pyc')
    for name in ('platform', 'examples', 'as02mc04', 'field'):
        shutil.copytree(str(ROOT / name), str(dest / name), ignore=ignore)
    for name in ('lab.py', 'LICENSE', '.gitignore'):
        shutil.copy2(str(ROOT / name), str(dest / name))
    shutil.copytree(str(ROOT / 'platform/starter'), str(dest / 'ip'), ignore=ignore)
    shutil.copyfile(str(ROOT / 'templates/workspace.md.in'), str(dest / 'README.md'))
    target = dest / 'build/dfx'
    for name in names + ['SHA256SUMS']:
        (target / name).parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(str(BUNDLE / name), str(target / name))
    verify(target)
    print('Ready: {}\nDFX golden shell: {}\nSee README.md. For masw Field Updates run python3 lab.py guide stage2.'.format(dest, sid))


def module_name(value):
    if not re.fullmatch('[A-Za-z][A-Za-z0-9_-]*', value):
        raise argparse.ArgumentTypeError('use a module name, not a path')
    return value


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest='action')
    docs = commands.add_parser('guide', help='list topics or print one workflow section offline')
    docs.add_argument('topic', nargs='?', choices=sorted(guide.TOPICS))
    evidence = commands.add_parser('report', help='summarize a Vivado report directory offline, without signoff')
    evidence.add_argument('directory', type=Path)
    commands.add_parser('verify', help='offline integrity check of golden, checkpoints and examples')
    setup = commands.add_parser('init', help='create a standalone project in a new directory')
    setup.add_argument('directory', type=Path)
    compile_ip = commands.add_parser('build', help='compile only a new user module in an initialized project')
    compile_ip.add_argument('name', type=module_name)
    compile_ip.add_argument('module_id', type=dfx.number, help='constant at user offset 0, e.g. 0x4d554c31')
    compile_ip.add_argument('--rtl', type=Path, default=ROOT / 'ip/rtl', help='directory with user_top and IP RTL')
    for name, help_text in [('status', 'read shell and module IDs and check compatibility'),
                            ('demo', 'replace ADD with XOR then restore ADD, resetting user state'),
                            ('load', 'replace the user module with a verified partial image')]:
        command = commands.add_parser(name, help=help_text)
        if name == 'load':
            command.add_argument('name', type=module_name)
        command.add_argument('--bdf', required=True)
        command.add_argument('--allow-legacy-id', action='store_true',
                             help='only for a confirmed VMware passthrough mapping showing dabc:1017')
    args = parser.parse_args()
    if not args.action:
        parser.error('choose a command')
    if args.action == 'guide':
        print(guide.guide(args.topic))
        return
    if args.action == 'report':
        return guide.report(args.directory)
    if args.action == 'init':
        return init(args.directory)
    root = BUNDLE if BUNDLE.is_dir() else WORK
    sid, files = verify(root, full=args.action == 'verify')
    if args.action == 'verify':
        print('PASS: {} golden files, matching BIT/MCS, shell {}'.format(len(files), sid))
        print('Golden: ' + str(root / 'add/boot.bit'))
        print('Vivado (only for compilation or programming): ' + (shutil.which('vivado') or 'not on PATH'))
        return
    if args.action == 'build':
        if root != WORK:
            raise ValueError('run init first, then build in the new project')
        if not args.rtl.is_dir() or not (any(args.rtl.glob('*.v')) or any(args.rtl.glob('*.sv'))):
            raise ValueError('no Verilog/SystemVerilog sources in ' + str(args.rtl))
        if (root / args.name).exists():
            raise ValueError('module directory exists, choose a new name for each revision')
        if not shutil.which('vivado') and not os.environ.get('VIVADO_BIN'):
            raise ValueError('set up Vivado 2025.2 before compiling a new IP')
        sim = ROOT / 'ip/sim.sh' if args.rtl.resolve() == (ROOT / 'ip/rtl').resolve() else None
        if sim is None:
            print('External RTL: run the project-specific simulation separately.', flush=True)
        build.build_module(root, args.name, args.module_id, args.rtl, sim_script=sim)
        print('Built {}. Check module.log, timing.rpt and drc.rpt before loading.'.format(root / args.name))
        return
    dev = dfx.Device(args.bdf, args.allow_legacy_id)
    live = dfx.status(dev)
    if args.action == 'status':
        print(json.dumps(live, indent=2))
    if live['shell_id'] != sid:
        raise ValueError('expected golden shell ' + sid + ', found ' + live['shell_id'])
    if not live['link'] or not live['icap_available'] or live['isolated'] or live['busy'] or live['error']:
        raise ValueError('platform unavailable, check status and recovery instructions before loading')
    if args.action == 'demo':
        pair = [dfx.manifest(root / name / (name + '.json')) for name in ('add', 'xor')]
        swap_test.run(dev, pair, 1, 30)
    elif args.action == 'load':
        m, data = dfx.manifest(root / args.name / (args.name + '.json'))
        if m['name'] != args.name:
            raise ValueError('module name mismatch')
        print(json.dumps(dfx.load(dev, m, data, 30), indent=2))


if __name__ == '__main__':
    try:
        main()
    except Exception as exc:
        sys.exit('ERROR: ' + str(exc))

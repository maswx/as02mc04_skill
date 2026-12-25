#!/usr/bin/env python3
"""Inspect or explicitly remove/rescan the confirmed example endpoint."""
import argparse
import json
import re
from pathlib import Path

parser=argparse.ArgumentParser(description=__doc__)
parser.add_argument('action',choices=['inspect','remove','rescan','enable'])
parser.add_argument('--bdf',required=True)
parser.add_argument('--snapshot',type=Path,required=True)
args=parser.parse_args()
bdf=args.bdf.lower()
if re.fullmatch(r'[0-9a-f]{2}:[0-9a-f]{2}\.[0-7]',bdf):
    bdf='0000:'+bdf
if not re.fullmatch(r'[0-9a-f]{4}:[0-9a-f]{2}:[0-1][0-9a-f]\.[0-7]',bdf):
    parser.error('Invalid BDF')
endpoint=Path('/sys/bus/pci/devices')/bdf

if args.action in ('inspect','remove','enable'):
    identity=[endpoint.joinpath(key).read_text().strip() for key in ('vendor','device')]
    # Legacy identity is specific to this board's original image, confirmed by user.
    if identity not in [['0xdabc','0x1017'],['0x10ee','0xa004']]:
        raise SystemExit('Refusing unexpected endpoint identity: '+str(identity))
    if (endpoint/'driver').exists():
        raise SystemExit('Refusing: endpoint has a bound kernel driver')
    if args.action=='enable':
        if identity!=['0x10ee','0xa004']:
            raise SystemExit('Enable requires the reference image identity 10ee:a004')
        if int((endpoint/'enable').read_text().strip())==0:
            (endpoint/'enable').write_text('1\n')
        print('Enabled '+bdf)
        raise SystemExit(0)
    state={'bdf':bdf,'identity':identity,'parent':str(endpoint.resolve().parent),
           'resource':(endpoint/'resource').read_text()}
    if args.action=='inspect':
        args.snapshot.parent.mkdir(parents=True,exist_ok=True)
        args.snapshot.write_text(json.dumps(state,indent=2)+'\n')
        print(json.dumps(state,indent=2))
    else:
        saved=json.loads(args.snapshot.read_text())
        if any(saved[k]!=state[k] for k in ('bdf','identity','parent')):
            raise SystemExit('Endpoint differs from saved inspection')
        (endpoint/'remove').write_text('1\n')
        print('Removed '+bdf+'; program FPGA, then rescan its saved parent bridge')
else:
    state=json.loads(args.snapshot.read_text())
    if state['bdf']!=bdf:
        raise SystemExit('Snapshot BDF mismatch')
    parent=Path(state['parent'])
    if not parent.is_dir() or not str(parent).startswith('/sys/devices/pci'):
        raise SystemExit('Saved upstream bridge no longer exists')
    (parent/'rescan').write_text('1\n')
    print('Rescanned '+str(parent)+'; confirm the new BDF and 10ee:a004 before BAR access')

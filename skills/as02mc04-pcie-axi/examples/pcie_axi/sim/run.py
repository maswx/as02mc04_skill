#!/usr/bin/env python3
"""Run the self-checking AXI-Lite testbench using Vivado's simulator."""
import os
from pathlib import Path
import shutil
import subprocess

root = Path(__file__).resolve().parents[3]
work = root / 'build' / 'axi_sim'
work.mkdir(parents=True, exist_ok=True)
vivado = Path(os.environ.get('VIVADO_BIN') or shutil.which('vivado') or '')
if not vivado.is_file():
    raise SystemExit('Set VIVADO_BIN to the Vivado executable')
bin_dir = vivado.parent
commands = [
    [str(bin_dir/'xvlog'), '-sv', str(root/'examples/pcie_axi/rtl/axi_lite_regs.sv'),
     str(Path(__file__).resolve().with_name('tb_axi_lite_regs.sv'))],
    [str(bin_dir/'xelab'), 'tb_axi_lite_regs', '-s', 'axi_regs_tb'],
    [str(bin_dir/'xsim'), 'axi_regs_tb', '-runall'],
]
with (work/'transcript.txt').open('w') as transcript:
    for command in commands:
        result = subprocess.run(command, cwd=work, stdout=subprocess.PIPE,
                                stderr=subprocess.STDOUT, universal_newlines=True)
        transcript.write(result.stdout)
        transcript.flush()
        print(result.stdout, end='')
        if result.returncode:
            raise SystemExit(result.returncode)
        if command[0].endswith('xsim') and 'PASS: AXI-Lite' not in result.stdout:
            raise SystemExit('Simulation did not reach the PASS marker')

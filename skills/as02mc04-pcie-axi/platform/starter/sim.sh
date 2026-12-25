#!/usr/bin/env bash
# No argument: RTL. Optional argument: Vivado write_verilog -mode funcsim output.
set -euo pipefail
src=$(cd -- "$(dirname -- "$0")" && pwd)
if (( $# > 1 )); then echo "Usage: bash sim.sh [user_funcsim.v]" >&2; exit 2; fi
if (( $# )); then netlist=$(realpath "$1"); fi
mkdir -p build
out=$(mktemp -d "$PWD/build/ip-sim.XXXXXXXX")
echo "XSim logs: $out"
cd "$out"
if (( $# )); then
    xvlog --sv "$src/tb.sv"
    xvlog "$netlist"
    xelab -L unisims_ver -L unimacro_ver -L secureip tb glbl -s ip_test
else
    shopt -s nullglob
    xvlog --sv -i "$src/rtl" "$src"/rtl/*.{sv,v} "$src/tb.sv"
    xelab tb -s ip_test
fi
xsim ip_test -runall | tee result.log
if grep -Eq 'Fatal:|Error:|^ERROR:' result.log || ! grep -q '^PASS' result.log; then
    echo "Simulation failed. See $out/result.log" >&2
    exit 1
fi

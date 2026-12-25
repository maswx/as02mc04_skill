#!/usr/bin/env bash
set -euo pipefail
sim_dir=$(cd -- "$(dirname -- "$0")" && pwd)
build_root="$sim_dir/../../build/dfx_sim"
for variant in add xor sub; do
  mkdir -p "$build_root/$variant"
  cd "$build_root/$variant"
  define=()
  if [[ $variant == xor ]]; then define=(--define XOR_RM); fi
  if [[ $variant == sub ]]; then define=(--define SUB_RM); fi
  xvlog --sv "${define[@]}" "$sim_dir/../rtl/shell_regs.sv" "$sim_dir/../rm/$variant/user_top.sv" "$sim_dir/tb_shell.sv"
  xelab tb_shell -s shell_test
  xsim shell_test -runall > result.log 2>&1
  cat result.log
  if grep -Eq 'Fatal:|Error:' result.log || ! grep -q '^PASS shell/RM' result.log; then exit 1; fi
done
mkdir -p "$build_root/icap"
cd "$build_root/icap"
xvlog --sv "$sim_dir/../rtl/icap_port.sv" "$sim_dir/tb_icap.sv"
xelab tb_icap -s icap_test
xsim icap_test -runall > result.log 2>&1
cat result.log
if grep -Eq 'Fatal:|Error:' result.log || ! grep -q '^PASS ICAP' result.log; then exit 1; fi
mkdir -p "$build_root/vpd"
cd "$build_root/vpd"
xvlog --sv "$sim_dir/../rtl/masw_vpd.sv" "$sim_dir/tb_vpd.sv"
xelab tb_vpd -s vpd_test
xsim vpd_test -runall > result.log 2>&1
cat result.log
if grep -Eq 'Fatal:|Error:' result.log || ! grep -q '^PASS: VPD' result.log; then exit 1; fi

#!/usr/bin/env bash
# Tool-flow smoke test: one trivial module through Icarus, cocotb, Yosys and
# nextpnr-ecp5. Run from the repository root inside WSL:
#   source ~/pulsar_env.sh && bash scripts/smoke_flow.sh
set -eu -o pipefail

cd "$(dirname "$0")/../verif/smoke"
BUILD=/tmp/pulsar_smoke
mkdir -p "$BUILD"

echo "--- [1/4] Icarus simulation"
iverilog -g2012 -o "$BUILD/smoke.vvp" blinker.sv smoke_tb.sv
vvp "$BUILD/smoke.vvp" | tee "$BUILD/icarus.out"
grep -q SMOKE_TB_PASS "$BUILD/icarus.out"

echo "--- [2/4] cocotb test"
make -B SIM=icarus SIM_BUILD="$BUILD/cocotb" | tail -5

echo "--- [3/4] Yosys synthesis (ECP5)"
yosys -q -p "read_verilog -sv blinker.sv; synth_ecp5 -top blinker -json $BUILD/blinker.json"

echo "--- [4/4] nextpnr-ecp5 place-and-route (LFE5U-85F)"
nextpnr-ecp5 --85k --package CABGA381 --speed 6 --json "$BUILD/blinker.json" \
  --freq 100 2>&1 | grep -E "Max frequency|Device utilisation.*(TRELLIS_FF|LUT)" | head -5

echo "SMOKE_FLOW_PASS"

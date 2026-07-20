#!/usr/bin/env bash
# Run the official RISC-V architecture compliance suite (riscof) on the
# pipelined core against the sail-riscv reference simulator.
#   bash scripts/run_compliance.sh [I|Zifencei|privilege]
# Produces docs/compliance/report_<suite>.html plus the riscof summary line.
set -eu -o pipefail

SUITE="${1:-I}"
REPO="$(cd "$(dirname "$0")/.." && pwd)"
ARCH_TEST="$HOME/riscv-arch-test"
SAIL_BIN="$HOME/sail-riscv/sail-riscv-Linux-x86_64/bin"
RUN_DIR="$HOME/pv-build/riscof-run-$SUITE"
BUILD="$HOME/pv-build"

command -v riscof >/dev/null || { echo "riscof not on PATH (activate the venv)"; exit 1; }
[ -d "$ARCH_TEST" ] || riscof arch-test --clone --dir "$ARCH_TEST"

# Build the Verilator simulator for the pipelined core
mkdir -p "$BUILD/vl_pipe_compliance"
verilator --binary -j 4 -Wall -Wno-UNUSEDPARAM --top-module tb_pipe \
  -o tb_pipe_bin --Mdir "$BUILD/vl_pipe_compliance" "+incdir+$REPO/rtl" \
  "$REPO"/rtl/pulsar_alu.sv "$REPO"/rtl/pulsar_regfile.sv \
  "$REPO"/rtl/pulsar_decoder.sv "$REPO"/rtl/pulsar_csr.sv \
  "$REPO"/rtl/pulsar_btb.sv "$REPO"/rtl/pulsar_hazard.sv \
  "$REPO"/rtl/pulsar_core.sv \
  "$REPO"/verif/tb/pulsar_mem_model.sv "$REPO"/verif/tb/tb_pipe.sv > /dev/null

export PULSAR_SIM="$BUILD/vl_pipe_compliance/tb_pipe_bin"
export PULSAR_ELF2HEX="$REPO/scripts/elf2hex.py"
export PATH="$SAIL_BIN:$PATH"

rm -rf "$RUN_DIR"
mkdir -p "$RUN_DIR"
cat > "$RUN_DIR/config.ini" <<EOF
[RISCOF]
ReferencePlugin=sail_cSim
ReferencePluginPath=$REPO/compliance/sail_cSim
DUTPlugin=pulsar
DUTPluginPath=$REPO/compliance/pulsar

[pulsar]
pluginpath=$REPO/compliance/pulsar
ispec=$REPO/compliance/pulsar/pulsar_isa.yaml
pspec=$REPO/compliance/pulsar/pulsar_platform.yaml
target_run=1

[sail_cSim]
pluginpath=$REPO/compliance/sail_cSim
PATH=$SAIL_BIN
jobs=8
EOF

cd "$RUN_DIR"
riscof run --config config.ini \
  --suite "$ARCH_TEST/riscv-test-suite/rv32i_m/$SUITE" \
  --env "$ARCH_TEST/riscv-test-suite/env" \
  --no-browser

mkdir -p "$REPO/docs/compliance"
cp riscof_work/report.html "$REPO/docs/compliance/report_$SUITE.html"
[ -d riscof_work/assets ] && cp -r riscof_work/assets "$REPO/docs/compliance/" || true
grep -oE "[0-9]+ out of [0-9]+ .*" riscof_work/report.html | head -2 || true
echo "COMPLIANCE_DONE suite=$SUITE"

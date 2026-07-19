#!/usr/bin/env bash
# Style lint (Verible) plus frontend acceptance across every tool in the flow:
# Icarus (distro build used by cocotb), Verilator, and Yosys.
#   source ~/pulsar_env.sh && bash scripts/lint.sh
set -eu -o pipefail
cd "$(dirname "$0")/.."

RTL=$(find rtl -name '*.sv' | sort)
TB=$(find verif/tb verif/smoke -name '*.sv' | sort)

echo "--- verible-verilog-lint"
# shellcheck disable=SC2086
verible-verilog-lint --rules_config_search $RTL rtl/pulsar_defs.svh $TB

echo "--- iverilog (distro) elaboration of tb_sc"
/usr/bin/iverilog -g2012 -I rtl -o /tmp/lint_tb_sc.vvp \
  rtl/pulsar_alu.sv rtl/pulsar_regfile.sv rtl/pulsar_decoder.sv rtl/pulsar_csr.sv \
  rtl/pulsar_sc_core.sv verif/tb/pulsar_mem_model.sv verif/tb/tb_sc.sv

echo "--- verilator lint of tb_sc and tb_sc_cocotb"
verilator --lint-only -Wall -Wno-UNUSEDPARAM +incdir+rtl --top-module tb_sc \
  rtl/pulsar_alu.sv rtl/pulsar_regfile.sv rtl/pulsar_decoder.sv rtl/pulsar_csr.sv \
  rtl/pulsar_sc_core.sv verif/tb/pulsar_mem_model.sv verif/tb/tb_sc.sv
verilator --lint-only -Wall -Wno-UNUSEDPARAM +incdir+rtl --top-module tb_sc_cocotb \
  rtl/pulsar_alu.sv rtl/pulsar_regfile.sv rtl/pulsar_decoder.sv rtl/pulsar_csr.sv \
  rtl/pulsar_sc_core.sv verif/tb/pulsar_mem_model.sv verif/tb/tb_sc_cocotb.sv

echo "--- yosys elaboration + ECP5 synth of pulsar_sc_core"
yosys -q -p "read_verilog -sv -I rtl rtl/pulsar_alu.sv rtl/pulsar_regfile.sv \
  rtl/pulsar_decoder.sv rtl/pulsar_csr.sv rtl/pulsar_sc_core.sv; \
  synth_ecp5 -top pulsar_sc_core -noflatten" 2>&1 | grep -E "Error|Warning" | head -20 || true
yosys -q -p "read_verilog -sv -I rtl rtl/pulsar_alu.sv rtl/pulsar_regfile.sv \
  rtl/pulsar_decoder.sv rtl/pulsar_csr.sv rtl/pulsar_sc_core.sv; \
  synth_ecp5 -top pulsar_sc_core -noflatten" > /dev/null

echo "LINT_PASS"

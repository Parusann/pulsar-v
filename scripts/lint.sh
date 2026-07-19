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

SC_SRC="rtl/pulsar_alu.sv rtl/pulsar_regfile.sv rtl/pulsar_decoder.sv rtl/pulsar_csr.sv \
  rtl/pulsar_sc_core.sv"
PIPE_SRC="rtl/pulsar_alu.sv rtl/pulsar_regfile.sv rtl/pulsar_decoder.sv rtl/pulsar_csr.sv \
  rtl/pulsar_btb.sv rtl/pulsar_hazard.sv rtl/pulsar_core.sv"

echo "--- iverilog (distro) elaboration of both testbenches"
# shellcheck disable=SC2086
/usr/bin/iverilog -g2012 -I rtl -o /tmp/lint_tb_sc.vvp \
  $SC_SRC verif/tb/pulsar_mem_model.sv verif/tb/tb_sc.sv
# shellcheck disable=SC2086
/usr/bin/iverilog -g2012 -I rtl -o /tmp/lint_tb_pipe.vvp \
  $PIPE_SRC verif/tb/pulsar_mem_model.sv verif/tb/tb_pipe.sv

echo "--- verilator lint of all four testbench tops"
for cfg in "tb_sc:$SC_SRC:tb_sc.sv" "tb_sc_cocotb:$SC_SRC:tb_sc_cocotb.sv" \
           "tb_pipe:$PIPE_SRC:tb_pipe.sv" "tb_pipe_cocotb:$PIPE_SRC:tb_pipe_cocotb.sv"; do
  top="${cfg%%:*}"; rest="${cfg#*:}"; srcs="${rest%%:*}"; tbf="${rest##*:}"
  # shellcheck disable=SC2086
  verilator --lint-only -Wall -Wno-UNUSEDPARAM +incdir+rtl --top-module "$top" \
    $srcs verif/tb/pulsar_mem_model.sv "verif/tb/$tbf"
done

echo "--- verilator lint of both cores with RISCV_FORMAL"
# shellcheck disable=SC2086
verilator --lint-only -Wall -Wno-UNUSEDPARAM +incdir+rtl -DRISCV_FORMAL \
  --top-module pulsar_sc_core $SC_SRC
# shellcheck disable=SC2086
verilator --lint-only -Wall -Wno-UNUSEDPARAM +incdir+rtl -DRISCV_FORMAL \
  --top-module pulsar_core $PIPE_SRC

echo "--- yosys elaboration + ECP5 synth of both cores"
yosys -q -p "read_verilog -sv -I rtl $SC_SRC; synth_ecp5 -top pulsar_sc_core -noflatten" \
  > /dev/null
yosys -q -p "read_verilog -sv -I rtl $PIPE_SRC; synth_ecp5 -top pulsar_core -noflatten" \
  > /dev/null

echo "LINT_PASS"

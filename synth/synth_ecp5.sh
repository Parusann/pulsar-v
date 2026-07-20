#!/usr/bin/env bash
# Synthesize and place-and-route both cores for a Lattice ECP5-85F
# (LFE5U-85F, CABGA381, speed grade 6 - the ULX3S part) and commit the
# evidence: Yosys resource stats, nextpnr utilisation, achieved Fmax, and the
# full critical-path report.
#
#   bash synth/synth_ecp5.sh [sc|pipe|all]
#
# The cores are synthesized standalone: instruction/data memories sit outside
# the netlist behind the imem/dmem ports (BRAM in a real SoC), so the numbers
# measure the core logic itself. A fixed placer seed keeps runs reproducible.
set -eu -o pipefail

TARGET="${1:-all}"
REPO="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="$REPO/synth/build"
REPORTS="$REPO/synth/reports"
mkdir -p "$BUILD" "$REPORTS"

SC_SRC="rtl/pulsar_alu.sv rtl/pulsar_regfile.sv rtl/pulsar_decoder.sv rtl/pulsar_csr.sv \
rtl/pulsar_sc_core.sv synth/synth_top_sc.sv"
PIPE_SRC="rtl/pulsar_alu.sv rtl/pulsar_regfile.sv rtl/pulsar_decoder.sv rtl/pulsar_csr.sv \
rtl/pulsar_btb.sv rtl/pulsar_hazard.sv rtl/pulsar_core.sv synth/synth_top_pipe.sv"

run_one() {
  local name="$1" top="$2" srcs="$3" freq="$4"
  echo "=== $name: yosys synth_ecp5"
  # shellcheck disable=SC2086
  yosys -q -p "read_verilog -sv -I $REPO/rtl $srcs; \
    synth_ecp5 -top $top -json $BUILD/$name.json; \
    tee -o $REPORTS/${name}_yosys_stat.txt stat" \
    > "$BUILD/${name}_yosys.log" 2>&1

  echo "=== $name: nextpnr-ecp5 (LFE5U-85F-6, CABGA381, target ${freq} MHz)"
  nextpnr-ecp5 --85k --package CABGA381 --speed 6 \
    --json "$BUILD/$name.json" --freq "$freq" \
    --seed 1 --timing-allow-fail \
    > "$BUILD/${name}_nextpnr.log" 2>&1

  # Committed evidence: device utilisation, all clock Fmax lines, and the
  # critical path with its logic/routing breakdown. awk everywhere: head/tail
  # closing a pipe would SIGPIPE the producer under pipefail.
  {
    echo "nextpnr-ecp5 --85k --package CABGA381 --speed 6 --freq $freq --seed 1"
    echo "top: $top"
    echo
    awk "/Device utilisation/,/^Info: *$/" "$BUILD/${name}_nextpnr.log" \
      | grep -E "TRELLIS_FF|LUT4|TRELLIS_COMB|DP16KD|MULT18|EHXPLL|TRELLIS_IO|Device" || true
    echo
    grep -E "Max frequency for clock" "$BUILD/${name}_nextpnr.log" | awk "END{print prev; print} {prev=\$0}"
    echo
    awk "/Critical path report/{on=1} on{n++; print} n>=80{exit}" "$BUILD/${name}_nextpnr.log"
  } > "$REPORTS/${name}_nextpnr.txt"

  grep -E "Max frequency for clock" "$BUILD/${name}_nextpnr.log" | awk "END{print}"
}

cd "$REPO"
if [ "$TARGET" = "sc" ] || [ "$TARGET" = "all" ]; then
  run_one sc synth_top_sc "$SC_SRC" 50
fi
if [ "$TARGET" = "pipe" ] || [ "$TARGET" = "all" ]; then
  run_one pipe synth_top_pipe "$PIPE_SRC" 100
fi
echo "SYNTH_DONE"

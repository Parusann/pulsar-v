#!/usr/bin/env bash
# Compile the simulation-only wrapper around the production RTL for the browser.
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
cd "$repo"
command -v verilator >/dev/null
command -v em++ >/dev/null

verilator_root="$(verilator --getenv VERILATOR_ROOT)"
build="$(mktemp -d)"
trap 'rm -rf -- "$build"' EXIT

verilator --cc --top-module lab_top --Mdir "$build" --threads 1 \
  --x-initial 0 --x-assign 0 -Irtl -DRISCV_FORMAL lab/lab_top.sv \
  rtl/pulsar_alu.sv rtl/pulsar_regfile.sv rtl/pulsar_decoder.sv rtl/pulsar_csr.sv \
  rtl/pulsar_btb.sv rtl/pulsar_hazard.sv rtl/pulsar_core.sv

# WebAssembly executes this model on a single thread.
em++ -std=c++20 -O3 --no-entry -DVL_IGNORE_UNKNOWN_ARCH \
  -I"$build" -I"$verilator_root/include" -I"$verilator_root/include/vltstd" \
  "$build"/*.cpp "$verilator_root/include/verilated.cpp" \
  "$verilator_root/include/verilated_threads.cpp" lab/sim.cpp \
  -sMODULARIZE=1 -sEXPORT_ES6=1 -sENVIRONMENT=web,node \
  -sEXPORTED_FUNCTIONS='["_lab_init","_lab_program","_lab_reset","_lab_cycle"]' \
  -sEXPORTED_RUNTIME_METHODS='["HEAPU32"]' \
  -o "$build/core.mjs"

mkdir -p docs/lab
cp "$build/core.mjs" "$build/core.wasm" docs/lab/
sha256sum scripts/build_lab.sh lab/lab_top.sv lab/sim.cpp rtl/pulsar_defs.svh \
  rtl/pulsar_{alu,btb,core,csr,decoder,hazard,regfile}.sv \
  docs/lab/core.{mjs,wasm} > docs/lab/build.sha256

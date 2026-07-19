# Pulsar-V

An RV32I CPU in SystemVerilog, built in two stages: a single-cycle core and a
5-stage pipeline with full forwarding, a load-use interlock, and a branch
target buffer. Verified with cocotb unit tests against Python golden models,
the riscv-tests suite, the official RISC-V architecture compliance suite
(riscof), and riscv-formal proofs under SymbiYosys. Synthesized and
place-and-routed for a Lattice ECP5-85F with Yosys and nextpnr.

Work in progress; this README will grow with the proof artifacts.

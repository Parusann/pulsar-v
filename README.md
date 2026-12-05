# Pulsar-V

[![ci](https://github.com/Parusann/pulsar-v/actions/workflows/ci.yml/badge.svg)](https://github.com/Parusann/pulsar-v/actions/workflows/ci.yml)

An RV32I CPU in SystemVerilog, built twice: a **single-cycle core** as the
measured baseline and a **5-stage pipeline** (IF/ID/EX/MEM/WB) with full
forwarding, a load-use interlock, and a branch target buffer with 2-bit
saturating counters.

## Interactive CPU lab

[Open the Pulsar-V CPU Lab](https://parusann.github.io/pulsar-v/)

**Situation.** The two CPU implementations had reproducible verification and
performance reports, but inspecting a pipeline hazard required running the
simulation toolchain and reading waveforms.

**Task.** Make it possible to run a small RISC-V program and inspect the
pipelined core one clock at a time in a browser.

**Action.** Built a WebAssembly model of the existing SystemVerilog core
with Verilator, a synchronous memory model, and an RV32I assembly editor.
Connected the core's stage and retirement signals to a rotatable 3D
pipeline, a register inspector, and a memory access history.

**Result.** The lab runs editable assembly entirely in the browser. Seven
automated checks cover assembly encoding and validation, forwarding, memory
timing, byte operations, branches, traps, and reset behavior. The load-use
example matches the native Icarus trace, including the stall at cycle 5,
the load of 21 into x3 at cycle 8, and the write of 42 into x4 at cycle 10.

Run the published version, or serve the committed build locally with
`python3 -m http.server 8000 --bind 127.0.0.1 --directory docs` and open
`http://127.0.0.1:8000/`. The lab accepts up to 128 instructions from
its supported RV32I subset and captures up to 256 simulated clock cycles.

To rebuild after RTL or simulator changes, load Verilator and Emscripten in
the shell and run `bash scripts/build_lab.sh`. The committed build uses
Verilator 5.051 (`f7ce38dbc`, OSS CAD Suite) and Emscripten 4.0.21.
Run `sha256sum -c docs/lab/build.sha256` and `node --test lab/test.mjs`
to verify the build inputs and test the browser model. See
[runtime notices](docs/lab/NOTICE.md) for the bundled components.

## The proof stack

Every claim in this README is backed by a committed artifact:

| Claim | Evidence |
|---|---|
| Passes the official RISC-V architecture compliance suite: rv32i_m/I **38/38** and rv32i_m/Zifencei **1/1** against the sail-riscv reference model | [docs/compliance/report_I.html](docs/compliance/report_I.html), [docs/compliance/report_Zifencei.html](docs/compliance/report_Zifencei.html) |
| riscv-tests rv32ui: **41/41** on the single-cycle core, **41/41** on the pipeline | [docs/results/riscv_tests_sc.txt](docs/results/riscv_tests_sc.txt), [docs/results/riscv_tests_pipe.txt](docs/results/riscv_tests_pipe.txt) |
| riscv-formal bounded proofs, **43/43 checks on each core** (every rv32i instruction, register consistency, PC chaining, uniqueness, causality, reachability cover) | [verif/formal/logs/pipe/summary.txt](verif/formal/logs/pipe/summary.txt), [verif/formal/logs/sc/summary.txt](verif/formal/logs/sc/summary.txt) |
| Synthesized and place-and-routed for a Lattice ECP5-85F: **38.82 MHz** pipelined, **48.18 MHz** single-cycle (registered-IO methodology — see the timing section for what each number means) | [synth/reports/pipe_nextpnr.txt](synth/reports/pipe_nextpnr.txt), [synth/reports/sc_nextpnr.txt](synth/reports/sc_nextpnr.txt) |
| Measured CPI, stall/flush breakdown and predictor accuracy on four kernels | [docs/results/benchmarks.txt](docs/results/benchmarks.txt), [docs/results/benchmarks.json](docs/results/benchmarks.json) |
| cocotb unit + core-level suites vs Python golden models, self-checking | [verif/cocotb/](verif/cocotb/) (`make -C verif/cocotb`) |

Runs used: Yosys/nextpnr/SymbiYosys/Verilator/Icarus from the YosysHQ
oss-cad-suite, riscof with the **sail-riscv prebuilt reference simulator**,
and riscv-none-elf-gcc (xPack). Exact versions of every tool are recorded in
[docs/results/toolchain_versions.txt](docs/results/toolchain_versions.txt);
`scripts/setup_toolchain.sh` reproduces the environment.

## Architecture

```mermaid
flowchart LR
    subgraph core["pulsar_core (5-stage)"]
        IF["IF<br/>fetch PC + BTB"] --> ID["ID<br/>decode + regfile read"]
        ID --> EX["EX<br/>ALU / branch resolve /<br/>CSR + traps"]
        EX --> MEM["MEM<br/>data memory access"]
        MEM --> WB["WB<br/>load extract +<br/>regfile write"]
        HZ["hazard unit<br/>forward + interlock"] -.-> ID
        HZ -.-> EX
        HZ -.-> MEM
        BTB["BTB 32 x<br/>2-bit counters"] -.-> IF
        EX -. "resolve/update" .-> BTB
        CSR["CSR file +<br/>10 event counters"] --- EX
    end
    IMEM["instruction memory<br/>(sync read)"] --> IF
    MEM <--> DMEM["data memory<br/>(sync read)"]
```

Both cores share the decoder, ALU, register file and CSR file
([rtl/](rtl/)). Memories are **external to the core** behind simple
word-oriented ports (registered/BRAM-style for the pipeline, combinational
for the single-cycle core); the testbench provides them in simulation and a
BRAM would in an SoC.

Design decisions worth naming:

- **Single clock domain, synchronous reset.** There is deliberately no CDC
  in the core. See the anticipated questions for where CDC would enter.
- **Misaligned data accesses trap** (address-misaligned exceptions), a legal
  EEI choice matched by the reference model configuration in the compliance
  run; the riscv-tests `ma_data` test assumes hardware misaligned support and
  is skipped with that justification recorded in the runner.
- **M-mode only** with the CSR set needed by real trap-handling code:
  mstatus/mtvec/mepc/mcause/mtval/mscratch/mie/mip, misa, cycle/instret and
  their shadows, plus eight custom event counters (0x7c0..0x7c7).
  Unimplemented CSRs raise illegal-instruction exceptions.
- **Plain SystemVerilog subset** (localparam include instead of packages):
  the same sources parse in Icarus 12, Verilator, Yosys read_verilog (used
  by SymbiYosys) and Verible without per-tool forks.

## Pipeline hazard handling

```mermaid
flowchart TB
    subgraph fwd["forwarding into EX"]
        MEMr["MEM result<br/>(ALU/CSR/link, not loads)"] -->|"priority 1"| EXm["EX operand muxes"]
        WBr["WB result<br/>(includes load data)"] -->|"priority 2"| EXm
    end
    WBr -->|"store-data forward"| MEMs["MEM store data"]
    WBr -->|"write-through bypass"| IDr["ID regfile read"]
```

| Hazard | Resolution | Cost |
|---|---|---|
| ALU/CSR/link producer, consumer 1 or 2 behind | forward from MEM (newer) or WB, MEM wins | 0 cycles |
| Load producer, dependent consumer immediately behind (rs1, or rs2 in EX) | load-use interlock: one bubble, then WB forward | 1 cycle |
| Load producer, store consuming it **only as store data** | no stall; WB-to-MEM store-data forward | 0 cycles |
| Producer 3 behind (in WB during ID) | register-file write-through bypass | 0 cycles |
| Branch/jump mispredict or BTB-stale hit | flush IF/ID, redirect | 2 cycles |
| Trap / mret / fence.i | flush + redirect (mtvec / mepc / pc+4) | 2 cycles |
| Write to x0 | suppressed at the register file, never forwarded | — |

Branches resolve in EX **on forwarded operands**. The fetch stage keeps an
instruction-hold register so a stalled ID slot never depends on the memory
holding its output, which also keeps the formal wrapper free of memory
assumptions.

### Branch target buffer

32 direct-mapped entries indexed by `pc[6:2]` with a **full tag**
(`pc[31:7]`), so two different PCs never alias. Each entry: target, 2-bit
saturating counter, and a jump flag (jal/jalr predict taken immediately;
branches start at weak-taken). A predicted-taken hit on a PC that turns out
not to be a control-flow instruction (stale entry after self-modifying code)
redirects to pc+4 and kills the entry — self-correcting, at one flush of
cost. A trained-taken branch that finally falls through (loop exit) is the
classic "mispredicted not-taken" case: it redirects to pc+4 and weakens the
counter, and there is a dedicated cocotb test plus a waveform figure for it.

## Measured performance

Counters (all CSR-readable, deltas printed by each benchmark): cycles,
instret, load-use stall cycles, mispredict flushes, control-flow retired /
taken, conditional branches retired / taken, BTB fetch hits, fully-correct
predictions.

| kernel | CPI (pipeline) | CPI (single-cycle) | BTB accuracy | static not-taken |
|---|---|---|---|---|
| sort | 1.2742 | 1.0000 | 83.8% | 24.6% |
| matmul | 1.0818 | 1.0000 | 87.9% | 40.3% |
| crc32 | 1.0001 | 1.0000 | 99.6% | 0.2% |
| dhry | 1.0715 | 1.0000 | 84.2% | 22.7% |

Reading the numbers: rv32i has no hardware multiply, so matmul's inner
product runs through libgcc's software `__mulsi3` — the loop-heavy call
pattern is intentional and the BTB learns its returns. crc32 sits at CPI
1.0001 because the compiler emits the bit-update branchlessly at -O2; the
remaining control flow is loop branches the BTB predicts almost perfectly.
sort is the hazard stress case: data-dependent compare-and-swap branches
(83.8% predicted vs 24.6% for static not-taken) plus a load-use interlock
inside the swap.

![CPI per kernel](docs/img/bench_cpi.png)
![Cycle breakdown](docs/img/bench_breakdown.png)
![Predictor accuracy](docs/img/bench_predictor.png)

Checksums of every kernel are verified against independent Python models by
`scripts/run_benchmarks.py`, so the measured runs are also correctness runs.

## Three pipeline events, on the wire

Rendered from Icarus VCD dumps by `scripts/wave_figs.py` (no hand-drawn
timing):

**Forwarding** — both EX operands arrive from MEM and WB bypasses:

![forwarding](docs/img/fig_forwarding.png)

**Load-use interlock** — one bubble, then the WB forward delivers the loaded
value:

![load-use](docs/img/fig_load_use.png)

**Branch flushes** — first-encounter mispredict trains the BTB, the loop
exit mispredicts not-taken:

![mispredict](docs/img/fig_mispredict.png)

## Formal verification

Both cores expose the RISC-V Formal Interface (RVFI) under
`` `ifdef RISCV_FORMAL `` and run the full riscv-formal check suite under
SymbiYosys (bounded model checking, smtbmc with boolector/yices):
per-instruction semantics for every rv32i instruction, register consistency
(`reg`), PC chaining (`pc_fwd`/`pc_bwd`), commit uniqueness and causality,
plus a standalone reachability cover proving commits actually occur at the
proof depths (anti-vacuity). Memory inputs are entirely unconstrained — no
stability assumptions.

Formal earned its place in this project: the `reg` and store-instruction
checks produced a genuine counterexample against the pipeline — a store
whose data arrives through the WB-to-MEM store-data forward reported the
stale EX-time rs2 value on its RVFI trace, visible only when the store
simultaneously **trapped** on a misaligned address (the datapath squashes
the store, the trace still must report the architecturally-read value).
Simulation had no test for that three-way corner; bounded model checking
found it in seconds. The fix and the passing logs are both in the history.

## Compliance

`scripts/run_compliance.sh` drives **riscof** over the official
riscv-arch-test rv32i_m/I suite: each test runs on the Verilator-built
pipelined core and on the **sail-riscv 0.12 prebuilt reference simulator**
(`--rv32`), and the signature regions are compared word-for-word. The HTML
report is committed at [docs/compliance/report_I.html](docs/compliance/report_I.html).
The rv32i_m/Zifencei suite (`fence.i`, 1/1) runs through the same flow; its
report is committed at [docs/compliance/report_Zifencei.html](docs/compliance/report_Zifencei.html).

One toolchain finding worth recording: with linker relaxation enabled,
alignment padding inside the generated tests is emitted as 2-byte `c.nop`
fill. The sail model (C extension enabled by default) walks straight through
it; an RV32I-only core correctly traps. The DUT plugin therefore compiles
with `-mno-relax` — the kind of detail a compliance flow exists to surface.

## Synthesis and timing (ECP5-85F)

Yosys + nextpnr-ecp5, LFE5U-85F (speed grade 6, CABGA381 — the ULX3S part),
fixed placer seed. Both cores are wrapped with **registered IO boundaries**
(`synth/synth_top_*.sv`) so the numbers measure internal register-to-register
paths, modeling the BRAM/bus registers that surround a core in an SoC,
rather than routing to arbitrary auto-placed pins.

| | 5-stage pipeline | single-cycle |
|---|---|---|
| Fmax (post-route, achieved) | **38.82 MHz** | **48.18 MHz** |
| logic cells (TRELLIS_COMB) | 5804 (6%) | 3460 (4%) |
| flip-flops | 1323 | 770 |
| block RAM | 0 | 0 |

Full utilisation and the complete critical-path traces:
[synth/reports/](synth/reports/).

**Read the two Fmax numbers carefully — they measure different things.**
The single-cycle core *requires* combinational memories: its fetch→decode→
execute→load→writeback chain runs through both memories in one cycle. The
registered-IO wrapper necessarily chops those memory round trips at the
boundary, so 48.18 MHz is an upper bound that excludes the memory latency
its own architecture demands twice per cycle; with any real memory its
system cycle time is far worse. The pipeline's 38.82 MHz is complete: every
path in its cycle, including a full synchronous-memory access per stage, is
inside the measurement. That asymmetry — not the raw ratio — is the honest
comparison, and it is exactly why the pipeline exists.

Critical-path narrative (pipeline): the path starts at the WB-stage load
registers (`w_byte_off_q` and the returning data), runs through the load
byte/halfword extraction and the writeback mux, through the WB-to-EX
forwarding mux into the ALU operand and along the adder's carry chain, and
terminates in the branch-resolution fan-out at the **BTB update port** (the
tag write enable). In other words: the price of a one-cycle load-use
penalty with synchronous memories is that "extract the loaded value,
forward it, add with it, and decide what the branch predictor should learn"
all share one cycle. See the first anticipated question for the improvement
options and their costs.

## Anticipated questions

**Where does the critical path run, and how would you improve it?**
WB load extraction → forwarding mux → ALU carry chain, as above. The
options, in order of how I would take them: (1) *retime the extraction*:
compute the four byte/half/word variants speculatively in parallel and
select late, shortening the serial mux depth — cheap, helps somewhat.
(2) *Split the forward*: register the extracted load value and forward it
one cycle later, turning the load-use penalty from 1 into 2 cycles — trades
~4% CPI (sort's interlock count says how much) for a large timing gain;
whether that wins depends on the achieved Fmax delta, which this repo's
counters and reports let you compute rather than guess. (3) *Carry-select
or partial ALU* for the forwarded operand path. (4) The heavyweight answer
is a 6-stage organization with a dedicated align stage. None of these are
speculative claims: option 2 is a two-line hazard-unit change, and the
benchmark harness would price it immediately.

**Why a single clock domain? Where would CDC enter?**
A CPU core plus tightly-coupled memory has no reason to cross clock domains;
one domain removes an entire bug class from a one-person project. CDC enters
the day a peripheral with its own timing appears — a UART, SPI flash
controller, or SDRAM PHY. The interfaces here are already
request/acknowledge-shaped, so the standard entry points are an async FIFO
on the bus boundary or 2-flop synchronizers on sideband signals; reset would
become async-assert/sync-release per domain.

**How does the BTB index and what about aliasing?**
Index `pc[6:2]` (32 entries), tag `pc[31:7]` — full tag, so distinct PCs
never alias by construction. The remaining "aliasing" case is a stale entry
for the *same* PC whose code changed (fence.i / self-modifying code): the
next execution mispredicts once, redirects to pc+4, and the entry is killed.
Doubling entries or adding direction hysteresis are measured next steps —
the counters isolate predictor contribution per kernel already.

**Why are the memories outside the core?**
Because that is where they are in every real deployment of a core like this
(BRAM behind registers, or a bus). Simulation supplies behavioral memories;
synthesis measures the core through registered IO boundaries. The
single-cycle core's combinational-memory assumption is exactly why its
system-level cycle time would be worse than even its reported Fmax — which
is the honest way to present a single-cycle baseline.

**Why does misaligned data access trap?**
It is a legal EEI choice, it keeps the load/store unit a single-state
machine, and it matches the reference model configuration in the compliance
run. Hardware misaligned support would need a two-beat state machine in MEM
and stall plumbing — a documented next step, not an oversight.

**Interrupts?**
Not implemented: mie/mip exist as architectural storage, and mstatus.MIE
does the bookkeeping on traps, but no interrupt lines enter the core. Wiring
a timer interrupt through the existing trap machinery (mtvec redirect at the
EX boundary) is the natural extension.

## Reproducing every claim

Everything runs inside WSL2/Linux with the toolchain from
`scripts/setup_toolchain.sh` (downloads oss-cad-suite, xPack gcc, Verible,
the sail-riscv release binary; creates the Python venv; clones riscv-tests
and riscv-formal):

```bash
bash scripts/setup_toolchain.sh          # once
source ~/pulsar_env.sh                   # every shell

bash scripts/lint.sh                     # Verible + all four frontends
bash scripts/smoke_flow.sh               # tool-flow sanity
make -C verif/cocotb                     # unit + core-level suites
python3 scripts/run_isa_tests.py --core sc   --out docs/results/riscv_tests_sc.txt
python3 scripts/run_isa_tests.py --core pipe --out docs/results/riscv_tests_pipe.txt
bash scripts/run_compliance.sh I         # riscof vs sail -> docs/compliance/
bash scripts/run_compliance.sh Zifencei
bash verif/formal/run_formal.sh pipe     # riscv-formal -> verif/formal/logs/pipe/
bash verif/formal/run_formal.sh sc
bash synth/synth_ecp5.sh all             # -> synth/reports/
python3 scripts/run_benchmarks.py        # -> docs/results/benchmarks.*
python3 scripts/plot_benchmarks.py       # -> docs/img/bench_*.png
python3 scripts/wave_figs.py             # -> docs/img/fig_*.png
```

CI (GitHub Actions) runs the fast subset on every push: Verible lint, the
smoke flow, the full cocotb suite, and synthesis elaboration of both cores.
The heavyweight runs (compliance, formal, place-and-route) execute locally
and their reports are committed.

## Repository layout

```
rtl/            core RTL (shared units + both cores)
verif/cocotb/   unit and core-level tests, golden models, ISS
verif/tb/       simulation testbenches and memory model
verif/formal/   riscv-formal wrappers, configs, runner, committed logs
compliance/     riscof DUT plugin + adapted sail reference plugin
synth/          synthesis wrappers, flow script, committed reports
sw/             bare-metal runtime and benchmark kernels
scripts/        build/run/measure/render tooling
docs/           committed evidence: results, compliance report, figures
```

## License

MIT — see [LICENSE](LICENSE).

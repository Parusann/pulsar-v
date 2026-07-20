#!/usr/bin/env python3
"""Build and run the riscv-tests ISA suite on a Pulsar-V core.

Each test assembles against the standard riscv-tests "p" environment, converts
to a word-hex image, and runs on the Verilator-compiled (default) or Icarus
testbench. Pass/fail comes from the tohost protocol.

  python3 scripts/run_isa_tests.py --core sc --out docs/results/riscv_tests_sc.txt
"""

import argparse
import glob
import json
import os
import subprocess
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
HOME = Path.home()
TESTS = HOME / "riscv-tests"
BUILD = HOME / "pv-build"

MARCH = "rv32i_zicsr_zifencei"
GCC = "riscv-none-elf-gcc"

# ma_data provides no trap handler: it requires hardware misaligned data
# access. Pulsar-V raises address-misaligned exceptions instead (a legal EEI
# choice, matched by the compliance reference model configuration), so the
# test does not apply to this implementation.
SKIP = {"rv32ui": {"ma_data": "requires hardware misaligned access; core traps by design"}}

CORE_SOURCES = {
    "sc": [
        "rtl/pulsar_alu.sv", "rtl/pulsar_regfile.sv", "rtl/pulsar_decoder.sv",
        "rtl/pulsar_csr.sv", "rtl/pulsar_sc_core.sv",
        "verif/tb/pulsar_mem_model.sv", "verif/tb/tb_sc.sv",
    ],
    "pipe": [
        "rtl/pulsar_alu.sv", "rtl/pulsar_regfile.sv", "rtl/pulsar_decoder.sv",
        "rtl/pulsar_csr.sv", "rtl/pulsar_btb.sv", "rtl/pulsar_hazard.sv",
        "rtl/pulsar_core.sv",
        "verif/tb/pulsar_mem_model.sv", "verif/tb/tb_pipe.sv",
    ],
}


def run(cmd, **kw):
    return subprocess.run(cmd, check=True, text=True, capture_output=True, **kw)


def build_verilator(core):
    top = f"tb_{core}"
    mdir = BUILD / f"vl_{core}"
    exe = mdir / f"{top}_bin"
    srcs = [str(REPO / s) for s in CORE_SOURCES[core]]
    stamps = [os.path.getmtime(s) for s in srcs]
    if exe.exists() and os.path.getmtime(exe) > max(stamps):
        return exe
    mdir.mkdir(parents=True, exist_ok=True)
    run([
        "verilator", "--binary", "-j", "4", "-Wall", "-Wno-UNUSEDPARAM",
        "--top-module", top, "-o", f"{top}_bin", "--Mdir", str(mdir),
        f"+incdir+{REPO}/rtl",
    ] + srcs)
    return exe


def build_icarus(core):
    top = f"tb_{core}"
    out = BUILD / f"iv_{core}.vvp"
    srcs = [str(REPO / s) for s in CORE_SOURCES[core]]
    out.parent.mkdir(parents=True, exist_ok=True)
    run(["iverilog", "-g2012", f"-I{REPO}/rtl", "-s", top, "-o", str(out)] + srcs)
    return out


def compile_test(src, outdir):
    name = Path(src).stem
    elf = outdir / f"{name}.elf"
    hexf = outdir / f"{name}.hex"
    meta = outdir / f"{name}.json"
    env_p = TESTS / "env" / "p"
    macros = TESTS / "isa" / "macros" / "scalar"
    run([
        GCC, f"-march={MARCH}", "-mabi=ilp32", "-static", "-mcmodel=medany",
        "-fvisibility=hidden", "-nostdlib", "-nostartfiles", "-mno-relax",
        f"-I{env_p}", f"-I{macros}", f"-T{env_p / 'link.ld'}", str(src),
        "-o", str(elf),
    ])
    run([sys.executable, str(REPO / "scripts" / "elf2hex.py"), str(elf),
         "-o", str(hexf), "--meta", str(meta)])
    return name, hexf, json.loads(meta.read_text())


def run_test(sim, sim_bin, hexf, tohost, max_cycles):
    plusargs = [f"+hex={hexf}", f"+tohost={tohost:x}", f"+max_cycles={max_cycles}"]
    if sim == "verilator":
        cmd = [str(sim_bin)] + plusargs
    else:
        cmd = ["vvp", str(sim_bin)] + plusargs
    proc = subprocess.run(cmd, text=True, capture_output=True)
    out = proc.stdout
    if "TOHOST_PASS" in out:
        cycles = out.split("TOHOST_PASS cycles=")[1].split()[0]
        return "PASS", int(cycles)
    if "TOHOST_FAIL" in out:
        num = out.split("testnum=")[1].split()[0]
        return f"FAIL(test {num})", 0
    return "TIMEOUT", 0


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--core", choices=("sc", "pipe"), default="sc")
    ap.add_argument("--sim", choices=("verilator", "icarus"), default="verilator")
    ap.add_argument("--suite", default="rv32ui")
    ap.add_argument("--max-cycles", type=int, default=1_000_000)
    ap.add_argument("--out", default=None, help="also write the report here")
    args = ap.parse_args()

    srcs = sorted(glob.glob(str(TESTS / "isa" / args.suite / "*.S")))
    if not srcs:
        sys.exit(f"no tests found for suite {args.suite}")

    sim_bin = (build_verilator if args.sim == "verilator" else build_icarus)(args.core)
    outdir = BUILD / "isa" / args.suite
    outdir.mkdir(parents=True, exist_ok=True)

    lines = [f"riscv-tests {args.suite} on core={args.core} sim={args.sim} "
             f"march={MARCH}"]
    passed = failed = 0
    for src in srcs:
        stem = Path(src).stem
        if stem in SKIP.get(args.suite, {}):
            lines.append(f"  {stem:24s} SKIP ({SKIP[args.suite][stem]})")
            continue
        name, hexf, meta = compile_test(src, outdir)
        status, cycles = run_test(args.sim, sim_bin, hexf, meta["tohost"],
                                  args.max_cycles)
        lines.append(f"  {name:24s} {status:14s} {cycles:8d} cycles")
        if status == "PASS":
            passed += 1
        else:
            failed += 1
    lines.append(f"SUMMARY: {passed}/{passed + failed} passed")
    report = "\n".join(lines)
    print(report)
    if args.out:
        out = Path(args.out)
        out.parent.mkdir(parents=True, exist_ok=True)
        out.write_text(report + "\n")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()

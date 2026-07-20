#!/usr/bin/env python3
"""Build the benchmark kernels, run them on both cores, verify checksums
against independent Python models, and emit the measurement tables.

  python3 scripts/run_benchmarks.py
Writes docs/results/benchmarks.json and docs/results/benchmarks.txt.
"""

import json
import re
import subprocess
import sys
from pathlib import Path

from run_isa_tests import BUILD, GCC, REPO, build_verilator

KERNELS = ["sort", "matmul", "crc32", "dhry"]
M32 = 0xFFFFFFFF


# --- independent checksum models -------------------------------------------
def lcg_stream(seed):
    while True:
        seed = (seed * 1664525 + 1013904223) & M32
        yield seed


def model_sort():
    g = lcg_stream(0x12345678)
    a = [next(g) & 0xFFFF for _ in range(150)]
    a.sort()
    return sum(v * (i + 1) for i, v in enumerate(a)) & M32


def model_matmul():
    g = lcg_stream(0xCAFEBABE)
    n = 16
    ma = [[0] * n for _ in range(n)]
    mb = [[0] * n for _ in range(n)]
    for i in range(n):
        for j in range(n):
            ma[i][j] = (next(g) & 0xFF) - 128
            mb[i][j] = (next(g) & 0xFF) - 128
    x = 0
    for i in range(n):
        for j in range(n):
            acc = sum(ma[i][k] * mb[k][j] for k in range(n))
            x ^= acc & M32
    return x


def model_crc32():
    g = lcg_stream(0xDEADBEEF)
    crc = M32
    for _ in range(512):
        crc ^= next(g) >> 24
        for _ in range(8):
            crc = (crc >> 1) ^ 0xEDB88320 if crc & 1 else crc >> 1
    return crc ^ M32


def model_dhry():
    names = ["alpha", "bravo", "charlie", "delta"]
    acc = 0
    for it in range(100):
        fn = (lambda v: v * 7 + 3) if it & 1 else (lambda v: v * 13 + 1)
        pool = []
        for i in range(8):
            pool.append({
                "next": (i + 3) & 7,
                "kind": it & 3,
                "value": fn(it + i) & M32,
                "name": names[i & 3],
            })
        p = 0
        for _ in range(8):
            acc = (acc + pool[p]["value"]) & M32
            if pool[p]["kind"] == 2 and pool[p]["name"] == "charlie":
                acc ^= 0x5A5A
            p = pool[p]["next"]
        acc = (acc + len(names[it & 3])) & M32
    return acc


MODELS = {"sort": model_sort, "matmul": model_matmul, "crc32": model_crc32,
          "dhry": model_dhry}


# --- build and run ----------------------------------------------------------
def build_kernel(name, outdir):
    elf = outdir / f"{name}.elf"
    hexf = outdir / f"{name}.hex"
    meta = outdir / f"{name}.json"
    subprocess.run([
        GCC, "-O2", "-march=rv32i_zicsr", "-mabi=ilp32", "-mno-relax",
        "-static", "-mcmodel=medany", "-nostdlib", "-nostartfiles",
        "-ffreestanding",  # keep gcc from turning our loops into libc calls
        "-I", str(REPO / "sw" / "common"),
        "-T", str(REPO / "sw" / "common" / "link.ld"),
        str(REPO / "sw" / "common" / "crt0.S"),
        str(REPO / "sw" / "bench" / f"{name}.c"),
        "-o", str(elf),
        # rv32i has no hardware multiply/divide; pull in libgcc's soft routines
        "-lgcc",
    ], check=True, capture_output=True, text=True)
    subprocess.run([
        sys.executable, str(REPO / "scripts" / "elf2hex.py"), str(elf),
        "-o", str(hexf), "--meta", str(meta),
    ], check=True)
    return hexf


def run_on(sim_bin, hexf):
    proc = subprocess.run(
        [str(sim_bin), f"+hex={hexf}", "+max_cycles=20000000"],
        capture_output=True, text=True, check=True)
    m = re.search(r"BENCH (\w+) (.*?) checksum=(0x[0-9a-f]+)", proc.stdout)
    if not m:
        raise RuntimeError(f"no BENCH line in output:\n{proc.stdout}")
    fields = dict(kv.split("=") for kv in m.group(2).split())
    fields = {k: int(v) for k, v in fields.items()}
    fields["checksum"] = int(m.group(3), 16)
    if "TB_EXIT code=0" not in proc.stdout:
        raise RuntimeError(f"nonzero exit:\n{proc.stdout}")
    return fields


def main():
    outdir = BUILD / "bench"
    outdir.mkdir(parents=True, exist_ok=True)
    sims = {"pipe": build_verilator("pipe"), "sc": build_verilator("sc")}

    results = {}
    for name in KERNELS:
        hexf = build_kernel(name, outdir)
        expected = MODELS[name]()
        results[name] = {}
        for core, sim in sims.items():
            r = run_on(sim, hexf)
            assert r["checksum"] == expected, (
                f"{name}/{core}: checksum {r['checksum']:#x} != model {expected:#x}")
            r["cpi"] = round(r["cycles"] / r["instret"], 4)
            if r["cf"]:
                r["btb_acc"] = round(r["btbright"] / r["cf"], 4)
                r["static_nt_acc"] = round((r["cf"] - r["cftaken"]) / r["cf"], 4)
                r["mispredicts"] = r["cf"] - r["btbright"]
            results[name][core] = r
            print(f"{name:8s} {core:4s} cycles={r['cycles']:8d} "
                  f"instret={r['instret']:8d} CPI={r['cpi']:.4f}")

    resdir = REPO / "docs" / "results"
    resdir.mkdir(parents=True, exist_ok=True)
    (resdir / "benchmarks.json").write_text(json.dumps(results, indent=2))

    lines = [
        "Benchmark measurements (pipelined vs single-cycle core)",
        "checksums verified against independent Python models",
        "",
        f"{'kernel':8s} {'core':5s} {'cycles':>9s} {'instret':>9s} {'CPI':>7s} "
        f"{'ldstall':>8s} {'flush':>6s} {'BTB acc':>8s} {'staticNT':>9s}",
    ]
    for name in KERNELS:
        for core in ("pipe", "sc"):
            r = results[name][core]
            lines.append(
                f"{name:8s} {core:5s} {r['cycles']:9d} {r['instret']:9d} "
                f"{r['cpi']:7.4f} {r['ldstall']:8d} {r['flush']:6d} "
                f"{r.get('btb_acc', 0):8.4f} {r.get('static_nt_acc', 0):9.4f}")
    (resdir / "benchmarks.txt").write_text("\n".join(lines) + "\n")
    print("\n".join(lines))


if __name__ == "__main__":
    main()

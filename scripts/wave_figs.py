#!/usr/bin/env python3
"""Render pipeline-event waveform figures from Icarus VCD dumps.

Three directed programs demonstrate the classic hazard mechanisms; each runs
on the pipelined core under Icarus with +vcd, and the resulting VCD is drawn
as a cycle-accurate stage/control chart:

  fig_forwarding.png  - EX operands forwarded from MEM and WB
  fig_load_use.png    - one-cycle load-use interlock bubble
  fig_mispredict.png  - BTB training and the mispredicted not-taken exit

Usage: python3 scripts/wave_figs.py   (inside the WSL environment)
"""

import re
import subprocess
import sys
from pathlib import Path

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt  # noqa: E402
from matplotlib.patches import Rectangle  # noqa: E402
from vcdvcd import VCDVCD  # noqa: E402

REPO = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(REPO / "verif" / "cocotb" / "golden"))
import encode as e  # noqa: E402

BUILD = Path.home() / "pv-build" / "waves"
IMG = REPO / "docs" / "img"
BASE = 0x80000000

PIPE_SRC = [
    "rtl/pulsar_alu.sv", "rtl/pulsar_regfile.sv", "rtl/pulsar_decoder.sv",
    "rtl/pulsar_csr.sv", "rtl/pulsar_btb.sv", "rtl/pulsar_hazard.sv",
    "rtl/pulsar_core.sv", "verif/tb/pulsar_mem_model.sv", "verif/tb/tb_pipe.sv",
]


def program_forwarding():
    words = [
        e.addi(1, 0, 5),      # x1 = 5
        e.addi(2, 1, 3),      # x2 = 8   (x1 forwarded from MEM)
        e.add(3, 2, 1),       # x3 = 13  (x2 from MEM, x1 from WB)
        e.nop(),
        e.nop(),
        e.nop(),
    ]
    labels = ["addi x1,x0,5", "addi x2,x1,3", "add x3,x2,x1", "nop", "nop", "nop"]
    return words, labels, (0, 11), "Forwarding: MEM and WB results feed EX"


def program_load_use():
    words = [
        e.lui(1, 0x80020),    # x1 = data base
        e.sw(1, 0, 1),        # mem[base] = x1 (some value)
        e.lw(2, 0, 1),        # x2 = load
        e.add(3, 2, 2),       # dependent consumer: 1-cycle interlock
        e.nop(),
        e.nop(),
    ]
    labels = ["lui x1", "sw x1,0(x1)", "lw x2,0(x1)", "add x3,x2,x2", "nop", "nop"]
    return words, labels, (0, 12), "Load-use interlock: one bubble, then WB forward"


def program_mispredict():
    words = [
        e.addi(1, 0, 2),      # loop counter
        e.addi(2, 2, 1),      # loop body
        e.addi(1, 1, -1),
        e.bne(1, 0, -8),      # taken, taken, then not-taken exit
        e.addi(3, 0, 7),      # fall-through path
        e.nop(),
        e.nop(),
    ]
    labels = ["addi x1,x0,2", "addi x2,x2,1", "addi x1,x1,-1", "bne x1,x0,-8",
              "addi x3,x0,7", "nop", "nop"]
    return words, labels, (0, 18), "Branch: first-encounter and not-taken-exit flushes"


PROGRAMS = {
    "fig_forwarding": program_forwarding,
    "fig_load_use": program_load_use,
    "fig_mispredict": program_mispredict,
}


def build_sim():
    exe = BUILD / "tb_pipe_iv.vvp"
    BUILD.mkdir(parents=True, exist_ok=True)
    subprocess.run(
        ["/usr/bin/iverilog", "-g2012", f"-I{REPO}/rtl", "-s", "tb_pipe",
         "-o", str(exe)] + [str(REPO / s) for s in PIPE_SRC],
        check=True, capture_output=True, text=True)
    return exe


def run_program(exe, name, words):
    hexf = BUILD / f"{name}.hex"
    vcdf = BUILD / f"{name}.vcd"
    with open(hexf, "w") as f:
        f.write("@0\n")
        for w in words:
            f.write(f"{w:08x}\n")
    subprocess.run(
        ["/usr/bin/vvp", str(exe), f"+hex={hexf}", f"+vcd={vcdf}",
         "+max_cycles=300"],
        check=False, capture_output=True, text=True)
    return vcdf


class Trace:
    def __init__(self, vcdf):
        self.vcd = VCDVCD(str(vcdf))
        self.names = list(self.vcd.references_to_ids)

    def sig(self, suffix):
        # vector references carry a trailing [msb:lsb] in the VCD name
        pat = re.compile(re.escape(suffix) + r"(\[\d+:\d+\])?$")
        m = [n for n in self.names if pat.search(n)]
        return sorted(m, key=len)[0] if m else None

    def sample(self, suffix, times):
        name = self.sig(suffix)
        out = []
        tv = self.vcd[name].tv if name else []
        i, cur = 0, None
        for t in times:
            while i < len(tv) and tv[i][0] <= t:
                cur = tv[i][1]
                i += 1
            if cur is None or "x" in cur or "z" in cur:
                out.append(None)
            else:
                out.append(int(cur, 2))
        return out


FWD_NAMES = {0: "", 1: "MEM", 2: "WB"}


def render(name, vcdf, labels, window, title, words):
    tr = Trace(vcdf)
    # reset releases just after the posedge at t=45ns; the first active cycle
    # begins at the t=55ns posedge. Sample 3ns after each posedge so
    # nonblocking updates have settled unambiguously.
    c0, c1 = window
    times = [58 + 10 * (c0 + i) for i in range(c1 - c0)]
    ncyc = len(times)

    pc_by_stage = {
        "IF": tr.sample("fetch_pc_q", times),
        "ID": tr.sample("d_pc_q", times),
        "EX": tr.sample("e_pc_q", times),
    }
    valid = {
        "IF": [1] * ncyc,
        "ID": tr.sample("d_valid_q", times),
        "EX": tr.sample("e_valid_q", times),
    }
    stall = tr.sample(".stall", times)
    redirect = tr.sample(".redirect", times)
    fwd_a = tr.sample("fwd_a_sel", times)
    fwd_b = tr.sample("fwd_b_sel", times)

    def label_for(pc):
        if pc is None:
            return "?"
        idx = (pc - BASE) // 4
        if 0 <= idx < len(labels):
            return labels[idx]
        return f"+{4 * idx:x}"

    rows = ["IF", "ID", "EX", "stall", "redirect", "fwd A", "fwd B"]
    fig, ax = plt.subplots(figsize=(1.6 + 1.15 * ncyc, 0.62 * len(rows) + 1.2))
    ax.set_xlim(0, ncyc)
    ax.set_ylim(0, len(rows))
    ax.invert_yaxis()
    ax.set_yticks([i + 0.5 for i in range(len(rows))], rows)
    ax.set_xticks([i + 0.5 for i in range(ncyc)],
                  [str(c0 + i) for i in range(ncyc)])
    ax.set_xlabel("cycle")
    ax.set_title(title, fontsize=11)
    ax.tick_params(length=0)
    for spine in ax.spines.values():
        spine.set_visible(False)

    stage_color = {"IF": "#dbe9f6", "ID": "#e7f0dc", "EX": "#fdebd3"}
    for r, st in enumerate(("IF", "ID", "EX")):
        for i in range(ncyc):
            v = valid[st][i]
            pc = pc_by_stage[st][i]
            if not v or pc is None:
                ax.add_patch(Rectangle((i + 0.04, r + 0.08), 0.92, 0.84,
                                       fill=True, color="#f2f2f2", zorder=1))
                ax.text(i + 0.5, r + 0.5, "bubble", ha="center", va="center",
                        fontsize=6.5, color="#999999", style="italic")
            else:
                ax.add_patch(Rectangle((i + 0.04, r + 0.08), 0.92, 0.84,
                                       fill=True, color=stage_color[st], zorder=1))
                ax.text(i + 0.5, r + 0.5, label_for(pc), ha="center",
                        va="center", fontsize=6.5)

    def bit_row(r, series, color):
        for i in range(ncyc):
            if series[i]:
                ax.add_patch(Rectangle((i + 0.04, r + 0.2), 0.92, 0.6,
                                       fill=True, color=color, zorder=1))
                ax.text(i + 0.5, r + 0.5, "1", ha="center", va="center",
                        fontsize=7, color="white", weight="bold")

    bit_row(3, stall, "#c0504d")
    bit_row(4, redirect, "#8064a2")

    for r, series in ((5, fwd_a), (6, fwd_b)):
        for i in range(ncyc):
            v = FWD_NAMES.get(series[i] or 0, "")
            if v:
                ax.add_patch(Rectangle((i + 0.04, r + 0.2), 0.92, 0.6,
                                       fill=True, color="#4f81bd", zorder=1))
                ax.text(i + 0.5, r + 0.5, v, ha="center", va="center",
                        fontsize=7, color="white", weight="bold")

    fig.tight_layout()
    IMG.mkdir(parents=True, exist_ok=True)
    fig.savefig(IMG / f"{name}.png", dpi=160)
    plt.close(fig)
    print(f"wrote {IMG / (name + '.png')}")


def main():
    exe = build_sim()
    for name, builder in PROGRAMS.items():
        words, labels, window, title = builder()
        full = words + [e.jal(0, 0)]  # park
        vcdf = run_program(exe, name, full)
        render(name, vcdf, labels, window, title, full)


if __name__ == "__main__":
    main()

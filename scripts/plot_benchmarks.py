#!/usr/bin/env python3
"""Render the benchmark measurement charts from docs/results/benchmarks.json:
CPI per kernel, pipeline cycle breakdown, and branch predictor accuracy.
"""

import json
from pathlib import Path

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt  # noqa: E402

REPO = Path(__file__).resolve().parent.parent
IMG = REPO / "docs" / "img"


def annotate(ax, bars, fmt="{:.3f}"):
    for b in bars:
        ax.annotate(fmt.format(b.get_height()),
                    (b.get_x() + b.get_width() / 2, b.get_height()),
                    ha="center", va="bottom", fontsize=8)


def main():
    data = json.loads((REPO / "docs" / "results" / "benchmarks.json").read_text())
    kernels = list(data.keys())
    x = range(len(kernels))
    IMG.mkdir(parents=True, exist_ok=True)

    # --- CPI ---------------------------------------------------------------
    fig, ax = plt.subplots(figsize=(7, 4))
    w = 0.38
    pipe = [data[k]["pipe"]["cpi"] for k in kernels]
    sc = [data[k]["sc"]["cpi"] for k in kernels]
    b1 = ax.bar([i - w / 2 for i in x], pipe, w, label="5-stage pipeline")
    b2 = ax.bar([i + w / 2 for i in x], sc, w, label="single-cycle")
    annotate(ax, b1)
    annotate(ax, b2)
    ax.set_xticks(list(x), kernels)
    ax.set_ylabel("cycles per instruction")
    ax.set_title("CPI per kernel")
    ax.set_ylim(0, 1.6)
    ax.legend()
    ax.grid(axis="y", alpha=0.3)
    fig.tight_layout()
    fig.savefig(IMG / "bench_cpi.png", dpi=150)

    # --- cycle breakdown (pipeline) ---------------------------------------
    fig, ax = plt.subplots(figsize=(7, 4))
    useful = [data[k]["pipe"]["instret"] for k in kernels]
    stall = [data[k]["pipe"]["ldstall"] for k in kernels]
    flushp = [2 * data[k]["pipe"]["flush"] for k in kernels]
    other = [data[k]["pipe"]["cycles"] - u - s - f
             for k, u, s, f in zip(kernels, useful, stall, flushp)]
    bottom = [0] * len(kernels)
    for series, label in ((useful, "instructions retired"),
                          (stall, "load-use stall cycles"),
                          (flushp, "mispredict flush cycles (2/flush)"),
                          (other, "other")):
        ax.bar(kernels, series, bottom=bottom, label=label)
        bottom = [b + s for b, s in zip(bottom, series)]
    ax.set_ylabel("cycles")
    ax.set_title("Pipeline cycle breakdown per kernel")
    ax.legend(fontsize=8)
    ax.grid(axis="y", alpha=0.3)
    fig.tight_layout()
    fig.savefig(IMG / "bench_breakdown.png", dpi=150)

    # --- predictor accuracy ------------------------------------------------
    fig, ax = plt.subplots(figsize=(7, 4))
    btb = [100 * data[k]["pipe"]["btb_acc"] for k in kernels]
    nt = [100 * data[k]["pipe"]["static_nt_acc"] for k in kernels]
    b1 = ax.bar([i - w / 2 for i in x], btb, w, label="BTB + 2-bit counters")
    b2 = ax.bar([i + w / 2 for i in x], nt, w, label="static not-taken")
    annotate(ax, b1, "{:.1f}")
    annotate(ax, b2, "{:.1f}")
    ax.set_xticks(list(x), kernels)
    ax.set_ylabel("control-flow prediction accuracy [%]")
    ax.set_title("Predictor accuracy: BTB vs static not-taken")
    ax.set_ylim(0, 110)
    ax.legend()
    ax.grid(axis="y", alpha=0.3)
    fig.tight_layout()
    fig.savefig(IMG / "bench_predictor.png", dpi=150)

    print(f"wrote 3 charts to {IMG}")


if __name__ == "__main__":
    main()

"""BTB vs. a Python golden model: allocation, 2-bit counter saturation,
jump saturation, kill, and full-tag matching (no aliasing)."""

import random

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge, RisingEdge

ENTRIES = 32


class BtbModel:
    def __init__(self):
        self.e = {}  # idx -> dict(tag, target, ctr, jump)

    @staticmethod
    def split(pc):
        return (pc >> 2) % ENTRIES, pc >> 7

    def lookup(self, pc):
        idx, tag = self.split(pc)
        ent = self.e.get(idx)
        if ent is None or ent["tag"] != tag:
            return False, False, None
        taken = ent["jump"] or ent["ctr"] >= 2
        return True, taken, ent["target"]

    def update(self, pc, taken, target, is_jump, kill):
        idx, tag = self.split(pc)
        ent = self.e.get(idx)
        match = ent is not None and ent["tag"] == tag
        if kill:
            self.e.pop(idx, None)
            return
        if taken:
            if is_jump:
                ctr = 3
            elif not match:
                ctr = 2
            else:
                ctr = min(3, ent["ctr"] + 1)
            self.e[idx] = {"tag": tag, "target": target & ~3, "ctr": ctr,
                           "jump": is_jump}
        elif match:
            ent["ctr"] = max(0, ent["ctr"] - 1)


@cocotb.test()
async def btb_matches_golden_model(dut):
    rng = random.Random(13)
    cocotb.start_soon(Clock(dut.clk_i, 10, "ns").start())
    model = BtbModel()

    dut.rst_i.value = 1
    dut.up_en_i.value = 0
    dut.up_kill_i.value = 0
    for _ in range(3):
        await RisingEdge(dut.clk_i)
    dut.rst_i.value = 0

    # A small PC pool covering index collisions with different tags
    pcs = [0x80000000 + 4 * i for i in range(8)]
    pcs += [0x80000000 + 128 + 4 * i for i in range(4)]   # same idx, other tag
    pcs += [0x80001000 + 4 * i for i in range(4)]
    targets = [0x80000200 + 16 * i for i in range(8)]

    for step in range(4000):
        pc = rng.choice(pcs)
        do_update = rng.random() < 0.5
        kill = do_update and rng.random() < 0.1
        taken = rng.random() < 0.6
        target = rng.choice(targets)
        is_jump = rng.random() < 0.3

        await RisingEdge(dut.clk_i)
        dut.lookup_pc_i.value = pc
        dut.up_en_i.value = int(do_update and not kill)
        dut.up_kill_i.value = int(kill)
        dut.up_pc_i.value = pc
        dut.up_taken_i.value = int(taken)
        dut.up_target_i.value = target
        dut.up_is_jump_i.value = int(is_jump)

        await FallingEdge(dut.clk_i)
        hit, pred_taken, tgt = model.lookup(pc)
        assert int(dut.hit_o.value) == int(hit), f"step {step} pc={pc:#x} hit"
        assert int(dut.pred_taken_o.value) == int(hit and pred_taken), (
            f"step {step} pc={pc:#x} pred_taken"
        )
        if hit and pred_taken:
            assert int(dut.target_o.value) == tgt, f"step {step} pc={pc:#x} target"

        if do_update:
            model.update(pc, taken, target, is_jump, kill)

    dut.up_en_i.value = 0
    dut.up_kill_i.value = 0

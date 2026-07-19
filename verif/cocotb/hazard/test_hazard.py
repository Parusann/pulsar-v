"""Hazard/forwarding unit vs. a Python golden model, random traffic."""

import random

import cocotb
from cocotb.triggers import Timer

FWD_NONE, FWD_MEM, FWD_WB = 0, 1, 2


def golden(s):
    mem_ok = s["mem_writes_rd"] and not s["mem_is_load"] and s["mem_rd"] != 0
    wb_ok = s["wb_writes_rd"] and s["wb_rd"] != 0

    def fwd(rs):
        if mem_ok and s["mem_rd"] == rs:
            return FWD_MEM
        if wb_ok and s["wb_rd"] == rs:
            return FWD_WB
        return FWD_NONE

    stall = (
        s["ex_is_load"]
        and s["ex_rd"] != 0
        and ((s["id_uses_rs1"] and s["id_rs1"] == s["ex_rd"])
             or (s["id_uses_rs2_ex"] and s["id_rs2"] == s["ex_rd"]))
    )
    fwd_store = s["mem_is_store"] and wb_ok and s["wb_rd"] == s["mem_rs2"]
    return fwd(s["ex_rs1"]), fwd(s["ex_rs2"]), fwd_store, stall


@cocotb.test()
async def hazard_matches_golden_model(dut):
    rng = random.Random(11)
    for step in range(5000):
        # Small register space so collisions are frequent
        s = {
            "id_rs1": rng.randrange(4),
            "id_uses_rs1": rng.random() < 0.8,
            "id_rs2": rng.randrange(4),
            "id_uses_rs2_ex": rng.random() < 0.5,
            "ex_is_load": rng.random() < 0.4,
            "ex_rd": rng.randrange(4),
            "ex_rs1": rng.randrange(4),
            "ex_rs2": rng.randrange(4),
            "mem_writes_rd": rng.random() < 0.7,
            "mem_is_load": rng.random() < 0.3,
            "mem_rd": rng.randrange(4),
            "mem_is_store": rng.random() < 0.4,
            "mem_rs2": rng.randrange(4),
            "wb_writes_rd": rng.random() < 0.7,
            "wb_rd": rng.randrange(4),
        }
        for k, v in s.items():
            getattr(dut, f"{k}_i").value = int(v)
        await Timer(1, "ns")
        want = golden(s)
        got = (
            int(dut.fwd_a_sel_o.value),
            int(dut.fwd_b_sel_o.value),
            int(dut.fwd_store_o.value),
            int(dut.stall_o.value),
        )
        assert got == want, f"step {step}: {s}\n got={got} want={want}"

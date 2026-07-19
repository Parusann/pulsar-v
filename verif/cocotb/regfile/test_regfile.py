"""Register file vs. a dict model: x0 semantics, random read/write traffic,
and the write-through bypass in both parameterizations (BYPASS env var)."""

import os
import random

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge, RisingEdge

BYPASS = int(os.environ.get("BYPASS", "0"))


@cocotb.test()
async def regfile_matches_model(dut):
    rng = random.Random(7)
    cocotb.start_soon(Clock(dut.clk_i, 10, "ns").start())
    model = [0] * 32

    # Deterministic start: write zero everywhere
    for i in range(32):
        dut.we_i.value = 1
        dut.waddr_i.value = i
        dut.wdata_i.value = 0
        await RisingEdge(dut.clk_i)
    dut.we_i.value = 0

    for step in range(3000):
        we = rng.random() < 0.7
        waddr = rng.randrange(32)
        wdata = rng.getrandbits(32)
        raddr1 = rng.randrange(32)
        raddr2 = rng.choice([raddr1, rng.randrange(32)])

        await RisingEdge(dut.clk_i)
        dut.we_i.value = int(we)
        dut.waddr_i.value = waddr
        dut.wdata_i.value = wdata
        dut.raddr1_i.value = raddr1
        dut.raddr2_i.value = raddr2

        await FallingEdge(dut.clk_i)
        for raddr, port in ((raddr1, dut.rdata1_o), (raddr2, dut.rdata2_o)):
            if raddr == 0:
                want = 0
            elif BYPASS and we and waddr == raddr and waddr != 0:
                want = wdata
            else:
                want = model[raddr]
            got = int(port.value)
            assert got == want, (
                f"step {step}: raddr={raddr} we={we} waddr={waddr} "
                f"got={got:#x} want={want:#x} (BYPASS={BYPASS})"
            )

        if we and waddr != 0:
            model[waddr] = wdata

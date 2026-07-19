"""cocotb smoke test: tick_o must stay in each phase for exactly DIV cycles.

All sampling happens on falling clock edges, so successive tick_o value
changes are observed exactly DIV samples apart. The first (partial) phase
after reset is discarded.
"""

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, FallingEdge

DIV = 4


async def cycles_to_next_change(dut, prev: int):
    n = 0
    while True:
        await FallingEdge(dut.clk_i)
        n += 1
        v = int(dut.tick_o.value)
        if v != prev:
            return n, v


@cocotb.test()
async def tick_toggles_every_div_cycles(dut):
    cocotb.start_soon(Clock(dut.clk_i, 10, "ns").start())
    dut.rst_i.value = 1
    await ClockCycles(dut.clk_i, 2)
    dut.rst_i.value = 0

    await FallingEdge(dut.clk_i)
    _, level = await cycles_to_next_change(dut, int(dut.tick_o.value))
    for _ in range(3):
        n, level = await cycles_to_next_change(dut, level)
        assert n == DIV, f"phase lasted {n} cycles, expected {DIV}"

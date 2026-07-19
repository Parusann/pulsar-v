"""Shared core-level test harness: run a program on the DUT wrapper and
compare final architectural state against the golden ISS."""

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, RisingEdge

from iss import Iss, MEM_BASE
from proggen import SANDBOX, SANDBOX_WORDS


async def run_program(dut, words, max_cycles=30000):
    dut.rst_i.value = 1
    cocotb.start_soon(Clock(dut.clk_i, 10, "ns").start())

    mem = dut.u_mem.mem
    for i, w in enumerate(words):
        mem[i].value = w
    sandbox_base_idx = (SANDBOX - MEM_BASE) // 4
    for i in range(SANDBOX_WORDS):
        mem[sandbox_base_idx + i].value = 0

    await ClockCycles(dut.clk_i, 5)
    dut.rst_i.value = 0
    for _ in range(max_cycles):
        await RisingEdge(dut.clk_i)
        if int(dut.exit_hit_o.value) == 1:
            return int(dut.exit_code_o.value)
    raise AssertionError("program did not reach the exit MMIO write")


async def compare_with_iss(dut, words, tag, settle=0):
    iss = Iss()
    for i, w in enumerate(words):
        iss.mem[MEM_BASE + 4 * i] = w
    assert iss.run(max_steps=100000), f"{tag}: ISS did not exit"

    code = await run_program(dut, words)
    if settle:
        await ClockCycles(dut.clk_i, settle)
    assert code == iss.exit_code, f"{tag}: exit code {code} != {iss.exit_code}"

    # Only registers the program wrote: the register file has no reset, so
    # untouched registers legitimately keep values from earlier tests in the
    # same simulator process. Random programs initialize all 31, so phantom
    # writes are still caught there.
    regs = dut.u_core.u_regfile.regs
    for r in sorted(iss.reg_writes):
        got = int(regs[r].value)
        want = iss.regs[r]
        assert got == want, f"{tag}: x{r} dut={got:#010x} iss={want:#010x}"

    mem = dut.u_mem.mem
    for waddr in sorted(iss.mem_writes):
        idx = (waddr - MEM_BASE) // 4
        got = int(mem[idx].value)
        want = iss.mem[waddr]
        assert got == want, f"{tag}: mem[{waddr:#010x}] dut={got:#010x} iss={want:#010x}"
    return iss

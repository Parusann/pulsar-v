"""Pipelined core: constrained-random ISS lockstep plus directed tests for
the classic pipeline hazards, with performance-counter sanity checks.

Directed coverage:
  - forwarding priority (MEM result must beat WB result),
  - load-use interlock feeding an ALU op and a store address,
  - store-data forwarding from WB into MEM (no stall path),
  - a branch consuming a just-loaded value,
  - BTB training on a bounded loop, including the mispredicted
    not-taken exit of a trained branch,
  - writes to x0 never observable,
  - jalr link/target with an auipc-built address,
  - fence.i visibility of self-modifying code through the flush path.
"""

import random

import cocotb
from cocotb.triggers import ClockCycles

import encode as e
from coretest import compare_with_iss
from proggen import SANDBOX, epilogue, gen_program, li32

BASE = SANDBOX + 4096  # x1 anchors here in every program


def counters(dut):
    csr = dut.u_core.u_csr
    return {
        "ldstall": int(csr.cnt_ldstall_q.value),
        "flush": int(csr.cnt_flush_q.value),
        "cf": int(csr.cnt_cf_q.value),
        "br": int(csr.cnt_br_q.value),
        "brtaken": int(csr.cnt_brtaken_q.value),
        "btbhit": int(csr.cnt_btbhit_q.value),
        "btbright": int(csr.cnt_btbright_q.value),
    }


@cocotb.test()
async def random_programs_match_iss(dut):
    for seed in range(5):
        rng = random.Random(200 + seed)
        words = gen_program(rng)
        await compare_with_iss(dut, words, f"seed {seed}", settle=6)


@cocotb.test()
async def fwd_mem_has_priority_over_wb(dut):
    body = [
        e.addi(2, 0, 1),      # x2 = 1 (older producer)
        e.addi(2, 2, 1),      # x2 = 2 (newer producer, in MEM at consume time)
        e.add(3, 2, 2),       # must see x2 == 2 from MEM, not 1 from WB
    ]
    words = li32(1, BASE) + body + epilogue()
    await compare_with_iss(dut, words, "fwd_priority", settle=6)
    assert int(dut.u_core.u_regfile.regs[3].value) == 4


@cocotb.test()
async def load_use_interlock_alu(dut):
    body = li32(5, 0x1234) + [
        e.sw(5, 0, 1),
        e.lw(2, 0, 1),
        e.add(3, 2, 2),       # immediate consumer: exactly one stall cycle
    ]
    words = li32(1, BASE) + body + epilogue()
    await compare_with_iss(dut, words, "load_use_alu", settle=6)
    assert int(dut.u_core.u_regfile.regs[3].value) == 0x2468
    assert counters(dut)["ldstall"] == 1


@cocotb.test()
async def load_to_store_data_forwards_without_stall(dut):
    body = li32(5, 0xCAFE0001) + [
        e.sw(5, 0, 1),
        e.lw(2, 0, 1),
        e.sw(2, 8, 1),        # store data only: WB-to-MEM forward, no stall
    ]
    words = li32(1, BASE) + body + epilogue()
    iss = await compare_with_iss(dut, words, "load_store_data", settle=6)
    assert iss.mem[BASE + 8] == 0xCAFE0001
    assert counters(dut)["ldstall"] == 0


@cocotb.test()
async def load_to_store_address_stalls(dut):
    body = li32(4, BASE + 64) + li32(5, 0xDEAD0055) + [
        e.sw(4, 0, 1),
        e.lw(2, 0, 1),
        e.sw(5, 0, 2),        # store ADDRESS from the load: interlock path
    ]
    words = li32(1, BASE) + body + epilogue()
    iss = await compare_with_iss(dut, words, "load_store_addr", settle=6)
    assert iss.mem[BASE + 64] == 0xDEAD0055
    assert counters(dut)["ldstall"] == 1


@cocotb.test()
async def branch_consumes_loaded_value(dut):
    body = li32(6, 5) + li32(7, 5) + [
        e.sw(6, 0, 1),
        e.lw(2, 0, 1),
        e.beq(2, 7, 12),      # taken iff the load-use path delivered 5
        e.addi(8, 0, 111),    # skipped when taken
        e.nop(),
        e.addi(9, 0, 222),    # landing pad
    ]
    words = li32(1, BASE) + body + epilogue()
    await compare_with_iss(dut, words, "branch_after_load", settle=6)
    regs = dut.u_core.u_regfile.regs
    assert int(regs[9].value) == 222
    assert int(regs[8].value) != 111


@cocotb.test()
async def btb_trains_and_catches_nottaken_exit(dut):
    body = [
        e.addi(2, 0, 4),      # loop counter
        e.addi(3, 3, 1),      # loop body (x3 accumulates)
        e.addi(2, 2, -1),
        e.bne(2, 0, -8),      # taken 3x (training), then not-taken exit
    ]
    words = li32(3, 0) + li32(1, BASE) + body + epilogue()
    await compare_with_iss(dut, words, "btb_loop", settle=6)
    c = counters(dut)
    assert int(dut.u_core.u_regfile.regs[3].value) == 4
    assert c["br"] == 4 and c["brtaken"] == 3, c
    # first encounter mispredicts; the trained not-taken exit must also flush
    assert c["flush"] >= 2, c
    assert c["btbright"] >= 1, c
    assert c["btbhit"] >= 2, c


@cocotb.test()
async def x0_writes_never_observable(dut):
    body = [
        e.addi(0, 0, 7),      # architectural no-op
        e.add(2, 0, 0),       # must not forward a phantom x0=7
        e.sltiu(3, 0, 1),     # x0 == 0 check
    ]
    words = li32(1, BASE) + body + epilogue()
    await compare_with_iss(dut, words, "x0", settle=6)
    regs = dut.u_core.u_regfile.regs
    assert int(regs[2].value) == 0
    assert int(regs[3].value) == 1


@cocotb.test()
async def jalr_link_and_target(dut):
    body = [
        e.auipc(4, 0),        # x4 = pc
        e.addi(4, 4, 20),     # x4 = pc + 20 (landing pad)
        e.jalr(5, 4, 0),      # jump there, link in x5
        e.addi(6, 0, 111),    # skipped
        e.nop(),
        e.addi(7, 0, 222),    # landing pad (pc + 20)
    ]
    words = li32(1, BASE) + body + epilogue()
    await compare_with_iss(dut, words, "jalr", settle=6)
    regs = dut.u_core.u_regfile.regs
    assert int(regs[7].value) == 222
    assert int(regs[6].value) != 111


@cocotb.test()
async def fence_i_sees_selfmodified_code(dut):
    # Overwrite the placeholder slot (initially addi x8,x0,111) with
    # addi x8,x0,77, then fence.i and execute it.
    patch = e.addi(8, 0, 77)
    body = (
        li32(4, 0)            # x4 = patch word, built below
        + li32(5, 0)          # x5 = patch address, built below
        + [
            e.sw(4, 0, 5),
            e.fence_i(),
            e.addi(8, 0, 111),  # the placeholder that gets patched
        ]
    )
    words = li32(1, BASE) + body + epilogue()
    # Fix up x4/x5 constants now that positions are known: the placeholder is
    # the last body word.
    patch_idx = len(li32(1, BASE)) + len(body) - 1
    words[2:4] = li32(4, patch)
    words[4:6] = li32(5, 0x80000000 + 4 * patch_idx)
    await compare_with_iss(dut, words, "fence_i", settle=6)
    assert int(dut.u_core.u_regfile.regs[8].value) == 77

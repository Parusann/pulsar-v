"""ALU vs. a Python golden model over random and corner-case operands."""

import random

import cocotb
from cocotb.triggers import Timer

MASK32 = 0xFFFFFFFF

ALU_ADD, ALU_SUB, ALU_SLL, ALU_SLT, ALU_SLTU = 0, 1, 2, 3, 4
ALU_XOR, ALU_SRL, ALU_SRA, ALU_OR, ALU_AND = 5, 6, 7, 8, 9


def s32(v):
    v &= MASK32
    return v - (1 << 32) if v & (1 << 31) else v


def golden(op, a, b):
    sh = b & 0x1F
    if op == ALU_ADD:
        return (a + b) & MASK32
    if op == ALU_SUB:
        return (a - b) & MASK32
    if op == ALU_SLL:
        return (a << sh) & MASK32
    if op == ALU_SLT:
        return 1 if s32(a) < s32(b) else 0
    if op == ALU_SLTU:
        return 1 if a < b else 0
    if op == ALU_XOR:
        return a ^ b
    if op == ALU_SRL:
        return a >> sh
    if op == ALU_SRA:
        return (s32(a) >> sh) & MASK32
    if op == ALU_OR:
        return a | b
    return a & b  # ALU_AND


EDGE = [0, 1, 2, 0x7FFFFFFF, 0x80000000, 0xFFFFFFFF, 0xAAAAAAAA, 0x55555555]


@cocotb.test()
async def alu_matches_golden_model(dut):
    rng = random.Random(1)
    ops = [ALU_ADD, ALU_SUB, ALU_SLL, ALU_SLT, ALU_SLTU,
           ALU_XOR, ALU_SRL, ALU_SRA, ALU_OR, ALU_AND]
    cases = [(op, a, b) for op in ops for a in EDGE for b in EDGE]
    cases += [
        (rng.choice(ops), rng.getrandbits(32), rng.getrandbits(32)) for _ in range(2000)
    ]
    for op, a, b in cases:
        dut.op_i.value = op
        dut.a_i.value = a
        dut.b_i.value = b
        await Timer(1, "ns")
        got = int(dut.y_o.value)
        want = golden(op, a, b)
        assert got == want, f"op={op} a={a:#x} b={b:#x}: dut={got:#x} model={want:#x}"

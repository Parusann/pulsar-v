"""Decoder vs. expected control bundles for every RV32I instruction class,
plus negative tests for every illegal-encoding rule."""

import random

import cocotb
from cocotb.triggers import Timer

import encode as e

MASK32 = 0xFFFFFFFF

ALU_ADD, ALU_SUB, ALU_SLL, ALU_SLT, ALU_SLTU = 0, 1, 2, 3, 4
ALU_XOR, ALU_SRL, ALU_SRA, ALU_OR, ALU_AND = 5, 6, 7, 8, 9
A_RS1, A_PC, A_ZERO = 0, 1, 2
WB_ALU, WB_LOAD, WB_PC4, WB_CSR = 0, 1, 2, 3


def sext(v, bits):
    v &= (1 << bits) - 1
    return v - (1 << bits) if v & (1 << (bits - 1)) else v


async def check(dut, instr, **want):
    dut.instr_i.value = instr
    await Timer(1, "ns")
    if want.get("illegal"):
        assert int(dut.illegal_o.value) == 1, f"instr {instr:#010x} should be illegal"
        return
    assert int(dut.illegal_o.value) == 0, f"instr {instr:#010x} wrongly illegal"
    for name, expected in want.items():
        got = int(getattr(dut, f"{name}_o").value)
        if name == "imm":
            expected &= MASK32
        assert got == expected, (
            f"instr {instr:#010x}: {name}={got:#x} expected {expected:#x}"
        )


@cocotb.test()
async def decode_all_classes(dut):
    rng = random.Random(3)
    for _ in range(200):
        rd, rs1, rs2 = (rng.randrange(32) for _ in range(3))
        imm12 = rng.randrange(-2048, 2048)
        imm20 = rng.getrandbits(20)
        sh = rng.randrange(32)
        boff = rng.randrange(-2048, 2048) * 2
        joff = rng.randrange(-(1 << 19), 1 << 19) * 2

        await check(dut, e.lui(rd, imm20), rd=rd, writes_rd=1, alu_a_sel=A_ZERO,
                    alu_b_imm=1, imm=imm20 << 12, wb_sel=WB_ALU, uses_rs1=0, uses_rs2=0)
        await check(dut, e.auipc(rd, imm20), rd=rd, writes_rd=1, alu_a_sel=A_PC,
                    imm=imm20 << 12, wb_sel=WB_ALU)
        await check(dut, e.jal(rd, joff), rd=rd, is_jal=1, writes_rd=1,
                    alu_a_sel=A_PC, imm=joff, wb_sel=WB_PC4)
        await check(dut, e.jalr(rd, rs1, imm12), rd=rd, rs1=rs1, is_jalr=1,
                    writes_rd=1, uses_rs1=1, alu_a_sel=A_RS1, imm=imm12, wb_sel=WB_PC4)
        await check(dut, e.beq(rs1, rs2, boff), rs1=rs1, rs2=rs2, is_branch=1,
                    branch_fn=0, uses_rs1=1, uses_rs2=1, uses_rs2_ex=1,
                    alu_a_sel=A_PC, imm=boff, writes_rd=0)
        await check(dut, e.bgeu(rs1, rs2, boff), is_branch=1, branch_fn=7, imm=boff)
        await check(dut, e.lw(rd, imm12, rs1), rd=rd, rs1=rs1, is_load=1, mem_fn=2,
                    uses_rs1=1, writes_rd=1, wb_sel=WB_LOAD, imm=imm12, alu_op=ALU_ADD)
        await check(dut, e.lbu(rd, imm12, rs1), is_load=1, mem_fn=4, wb_sel=WB_LOAD)
        await check(dut, e.sw(rs2, imm12, rs1), rs1=rs1, rs2=rs2, is_store=1, mem_fn=2,
                    uses_rs1=1, uses_rs2=1, uses_rs2_ex=0, writes_rd=0, imm=imm12)
        await check(dut, e.addi(rd, rs1, imm12), alu_op=ALU_ADD, alu_b_imm=1,
                    writes_rd=1, imm=imm12)
        await check(dut, e.slti(rd, rs1, imm12), alu_op=ALU_SLT)
        await check(dut, e.sltiu(rd, rs1, imm12), alu_op=ALU_SLTU)
        await check(dut, e.xori(rd, rs1, imm12), alu_op=ALU_XOR)
        await check(dut, e.ori(rd, rs1, imm12), alu_op=ALU_OR)
        await check(dut, e.andi(rd, rs1, imm12), alu_op=ALU_AND)
        await check(dut, e.slli(rd, rs1, sh), alu_op=ALU_SLL)
        await check(dut, e.srli(rd, rs1, sh), alu_op=ALU_SRL)
        await check(dut, e.srai(rd, rs1, sh), alu_op=ALU_SRA)
        await check(dut, e.add(rd, rs1, rs2), alu_op=ALU_ADD, alu_b_imm=0,
                    uses_rs1=1, uses_rs2=1, uses_rs2_ex=1, writes_rd=1)
        await check(dut, e.sub(rd, rs1, rs2), alu_op=ALU_SUB, alu_b_imm=0)
        await check(dut, e.sra(rd, rs1, rs2), alu_op=ALU_SRA, alu_b_imm=0)
        await check(dut, e.sltu(rd, rs1, rs2), alu_op=ALU_SLTU, alu_b_imm=0)
        await check(dut, e.csrrw(rd, 0x340, rs1), is_csr=1, csr_op=1, csr_use_imm=0,
                    csr_wen=1, wb_sel=WB_CSR, uses_rs1=1, writes_rd=1)
        await check(dut, e.csrrs(rd, 0x340, 0), is_csr=1, csr_op=2, csr_wen=0)
        await check(dut, e.csrrci(rd, 0x340, 5), is_csr=1, csr_op=3, csr_use_imm=1,
                    csr_wen=1, uses_rs1=0)
        await check(dut, e.fence(), is_fence_i=0, writes_rd=0)
        await check(dut, e.fence_i(), is_fence_i=1)
        await check(dut, e.ecall(), is_ecall=1)
        await check(dut, e.ebreak(), is_ebreak=1)
        await check(dut, e.mret(), is_mret=1)
        await check(dut, e.wfi(), is_ecall=0, is_ebreak=0, is_mret=0, is_csr=0,
                    writes_rd=0, is_branch=0)


@cocotb.test()
async def decode_illegal_encodings(dut):
    rng = random.Random(4)
    cases = [
        e.jalr(1, 2, 0) | (1 << 12),          # jalr funct3 != 0
        e.beq(1, 2, 8) | (2 << 12),           # branch funct3 == 2
        e.beq(1, 2, 8) | (3 << 12),           # branch funct3 == 3
        e.lw(1, 0, 2) | (3 << 12),            # load funct3 == 3
        e.lw(1, 0, 2) | (6 << 12),            # lwu is RV64
        e.sw(1, 0, 2) | (3 << 12),            # store funct3 == 3
        e.slli(1, 2, 3) | (1 << 25),          # slli funct7 != 0
        e.srli(1, 2, 3) | (1 << 30) | (1 << 25),  # srai with extra bit
        e.add(1, 2, 3) | (1 << 25),           # mul (M extension absent)
        e.sub(1, 2, 3) | (1 << 26),           # bad funct7
        e.fence() | (2 << 12),                # misc-mem funct3 == 2
        0x00200073,                           # uret-like system encoding
        0x10200073,                           # sret (no S-mode)
        0x00000073 | (4 << 12),               # system funct3 == 4
        0x00000000,                           # all zeros
        0xFFFFFFFF,                           # all ones
        0x0000006F & ~3,                      # 16-bit-style encoding (low bits != 11)
    ]
    for instr in cases:
        await check(dut, instr, illegal=True)
    for _ in range(500):
        instr = (rng.getrandbits(30) << 2) | rng.choice([0, 1, 2])
        await check(dut, instr, illegal=True)

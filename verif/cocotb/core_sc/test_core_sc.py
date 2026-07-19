"""Single-cycle core vs. the golden ISS on constrained-random programs.

The same program image runs on both; afterwards every architectural register
and every memory word the ISS wrote must match. Programs are poked straight
into the memory model during reset, so no files are involved.
"""

import random

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, RisingEdge

import encode as e
from iss import Iss, MEM_BASE

SANDBOX = 0x80020000
SANDBOX_WORDS = 2048
CSR_SAFE = [0x305, 0x340, 0x341, 0x342, 0x343, 0x304]  # mtvec..mie: plain storage


def li32(rd, value):
    """lui+addi pair loading an arbitrary 32-bit constant."""
    hi = ((value + 0x800) >> 12) & 0xFFFFF
    lo = value & 0xFFF
    if lo >= 0x800:
        lo -= 0x1000
    return [e.lui(rd, hi), e.addi(rd, rd, lo)]


def gen_program(rng, n_body=300):
    prog = []
    for r in range(1, 32):
        prog += li32(r, rng.getrandbits(32))
    prog += li32(1, SANDBOX + 4096)  # x1 = sandbox center; offsets are 12-bit signed

    def pick_rd():
        # any destination except x1, which anchors the data sandbox
        r = rng.randrange(31)
        return 0 if r == 0 else r + 1

    body = []
    k = 0
    while k < n_body:
        pick = rng.random()
        rd = pick_rd()
        rs1 = rng.randrange(32)
        rs2 = rng.randrange(32)
        if pick < 0.35:  # register-register ALU
            op = rng.choice([e.add, e.sub, e.sll, e.slt, e.sltu, e.xor, e.srl,
                             e.sra, e.or_, e.and_])
            body.append(op(rd, rs1, rs2))
        elif pick < 0.55:  # immediates
            op = rng.choice([e.addi, e.slti, e.sltiu, e.xori, e.ori, e.andi])
            body.append(op(rd, rs1, rng.randrange(-2048, 2048)))
            if rng.random() < 0.3:
                body.append(rng.choice([e.slli, e.srli, e.srai])(
                    rd, rs1, rng.randrange(32)))
        elif pick < 0.70:  # loads/stores in the sandbox via x1
            size = rng.choice([0, 1, 2])
            off = rng.randrange(-2048, 2048) & ~((1 << size) - 1)
            if rng.random() < 0.5:
                op = [e.sb, e.sh, e.sw][size]
                body.append(op(rs2, off, 1))
            else:
                op = rng.choice([[e.lb, e.lbu], [e.lh, e.lhu], [e.lw]][size])
                body.append(op(rd, off, 1))
        elif pick < 0.82:  # forward branch over 1..4 instructions
            skip = rng.randrange(1, 5)
            op = rng.choice([e.beq, e.bne, e.blt, e.bge, e.bltu, e.bgeu])
            body.append(op(rs1, rs2, 4 * (skip + 1)))
            for _ in range(skip):
                body.append(e.addi(pick_rd(), rng.randrange(32),
                                   rng.randrange(-2048, 2048)))
                k += 1
        elif pick < 0.90:  # jumps
            if rng.random() < 0.5:
                skip = rng.randrange(1, 4)
                body.append(e.jal(rng.choice([0, rd]), 4 * (skip + 1)))
                for _ in range(skip):
                    body.append(e.nop())
                    k += 1
            else:
                # auipc/jalr bundle: jump to pc_of_auipc + 12, over one filler
                t = rng.randrange(2, 32)
                body.append(e.auipc(t, 0))
                body.append(e.jalr(rng.choice([0, rd]), t, 12))
                body.append(e.nop())
                k += 2
        elif pick < 0.97:  # CSR traffic on plain-storage CSRs
            csr = rng.choice(CSR_SAFE)
            style = rng.randrange(6)
            if style == 0:
                body.append(e.csrrw(rd, csr, rs1))
            elif style == 1:
                body.append(e.csrrs(rd, csr, rs1))
            elif style == 2:
                body.append(e.csrrc(rd, csr, rs1))
            elif style == 3:
                body.append(e.csrrwi(rd, csr, rng.randrange(32)))
            elif style == 4:
                body.append(e.csrrsi(rd, csr, rng.randrange(32)))
            else:
                body.append(e.csrrci(rd, csr, rng.randrange(32)))
        else:  # architectural no-ops
            body.append(rng.choice([e.nop(), e.fence(), e.fence_i(), e.wfi()]))
        k += 1

    epilogue = li32(31, 0x10000008) + [e.sw(0, 0, 31)]  # exit MMIO, code 0
    return prog + body + epilogue


async def run_program(dut, words):
    dut.rst_i.value = 1
    clock = Clock(dut.clk_i, 10, "ns")
    cocotb.start_soon(clock.start())

    mem = dut.u_mem.mem
    for i, w in enumerate(words):
        mem[i].value = w
    sandbox_base_idx = (SANDBOX - MEM_BASE) // 4
    for i in range(SANDBOX_WORDS):
        mem[sandbox_base_idx + i].value = 0

    await ClockCycles(dut.clk_i, 5)
    dut.rst_i.value = 0
    for _ in range(20000):
        await RisingEdge(dut.clk_i)
        if int(dut.exit_hit_o.value) == 1:
            return int(dut.exit_code_o.value)
    raise AssertionError("program did not reach the exit MMIO write")


@cocotb.test()
async def random_programs_match_iss(dut):
    for seed in range(5):
        rng = random.Random(100 + seed)
        words = gen_program(rng)

        iss = Iss()
        for i, w in enumerate(words):
            iss.mem[MEM_BASE + 4 * i] = w
        assert iss.run(max_steps=50000), f"seed {seed}: ISS did not exit"

        code = await run_program(dut, words)
        assert code == iss.exit_code, f"seed {seed}: exit code {code} != {iss.exit_code}"

        regs = dut.u_core.u_regfile.regs
        for r in range(1, 32):
            got = int(regs[r].value)
            want = iss.regs[r]
            assert got == want, (
                f"seed {seed}: x{r} dut={got:#010x} iss={want:#010x}"
            )

        mem = dut.u_mem.mem
        for waddr in sorted(iss.mem_writes):
            idx = (waddr - MEM_BASE) // 4
            got = int(mem[idx].value)
            want = iss.mem[waddr]
            assert got == want, (
                f"seed {seed}: mem[{waddr:#010x}] dut={got:#010x} iss={want:#010x}"
            )

"""Constrained-random RV32I program generator shared by the core-level tests.

Programs initialize every register, run a random body (ALU ops, sandboxed
loads/stores, forward branches, jumps, bounded backward loops, CSR traffic),
then write the exit MMIO register and park in a self-loop so a pipelined
core's in-flight tail cannot disturb architectural state.
"""

import encode as e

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


def epilogue():
    # exit MMIO write, then a parking self-loop for the pipeline's tail
    return li32(31, 0x10000008) + [e.sw(0, 0, 31), e.jal(0, 0), e.nop(), e.nop()]


def gen_program(rng, n_body=300, loops=True):
    prog = []
    for r in range(1, 32):
        prog += li32(r, rng.getrandbits(32))
    prog += li32(1, SANDBOX + 4096)  # x1 = sandbox center; offsets are 12-bit signed

    def pick_rd(exclude=(1,)):
        while True:
            r = rng.randrange(32)
            if r not in exclude:
                return r

    body = []
    k = 0
    while k < n_body:
        pick = rng.random()
        rd = pick_rd()
        rs1 = rng.randrange(32)
        rs2 = rng.randrange(32)
        if pick < 0.30:  # register-register ALU
            op = rng.choice([e.add, e.sub, e.sll, e.slt, e.sltu, e.xor, e.srl,
                             e.sra, e.or_, e.and_])
            body.append(op(rd, rs1, rs2))
        elif pick < 0.48:  # immediates
            op = rng.choice([e.addi, e.slti, e.sltiu, e.xori, e.ori, e.andi])
            body.append(op(rd, rs1, rng.randrange(-2048, 2048)))
            if rng.random() < 0.3:
                body.append(rng.choice([e.slli, e.srli, e.srai])(
                    rd, rs1, rng.randrange(32)))
        elif pick < 0.65:  # loads/stores in the sandbox via x1
            size = rng.choice([0, 1, 2])
            off = rng.randrange(-2048, 2048) & ~((1 << size) - 1)
            if rng.random() < 0.5:
                op = [e.sb, e.sh, e.sw][size]
                body.append(op(rs2, off, 1))
            else:
                op = rng.choice([[e.lb, e.lbu], [e.lh, e.lhu], [e.lw]][size])
                body.append(op(rd, off, 1))
            # follow some loads/stores with an immediate consumer to stress
            # the load-use interlock and store-data forwarding
            if rng.random() < 0.5:
                body.append(rng.choice([
                    e.add(pick_rd(), rd, rs2),
                    e.sw(rd, (rng.randrange(-256, 256) & ~3), 1),
                    e.sltu(pick_rd(), rd, rd),
                ]))
                k += 1
        elif pick < 0.77:  # forward branch over 1..4 instructions
            skip = rng.randrange(1, 5)
            op = rng.choice([e.beq, e.bne, e.blt, e.bge, e.bltu, e.bgeu])
            body.append(op(rs1, rs2, 4 * (skip + 1)))
            for _ in range(skip):
                body.append(e.addi(pick_rd(), rng.randrange(32),
                                   rng.randrange(-2048, 2048)))
                k += 1
        elif pick < 0.85 and loops:  # bounded backward loop (BTB training)
            c = pick_rd()
            n_iter = rng.randrange(1, 9)
            fill = rng.randrange(0, 3)
            body.append(e.addi(c, 0, n_iter))
            for _ in range(fill):
                body.append(e.addi(pick_rd(exclude=(1, c)), rng.randrange(32),
                                   rng.randrange(-2048, 2048)))
            body.append(e.addi(c, c, -1))
            body.append(e.bne(c, 0, -4 * (fill + 1)))
            k += fill + 2
        elif pick < 0.92:  # jumps
            if rng.random() < 0.5:
                skip = rng.randrange(1, 4)
                body.append(e.jal(rng.choice([0, rd]), 4 * (skip + 1)))
                for _ in range(skip):
                    body.append(e.nop())
                    k += 1
            else:
                # auipc/jalr bundle: jump to pc_of_auipc + 12, over one filler
                t = pick_rd(exclude=(0, 1))
                body.append(e.auipc(t, 0))
                body.append(e.jalr(rng.choice([0, rd]), t, 12))
                body.append(e.nop())
                k += 2
        elif pick < 0.985:  # CSR traffic on plain-storage CSRs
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

    return prog + body + epilogue()

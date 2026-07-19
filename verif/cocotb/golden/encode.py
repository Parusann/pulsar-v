"""RV32I instruction encoders shared by the cocotb tests and the ISS tests.

Register arguments are integers 0..31; immediates are Python ints in the
natural signed range for the format. Store/branch argument order follows
assembly syntax: sw(rs2, off, rs1) encodes "sw rs2, off(rs1)".
"""


def _field(v, width):
    return v & ((1 << width) - 1)


def _r(f7, rs2, rs1, f3, rd, op):
    return (f7 << 25) | (rs2 << 20) | (rs1 << 15) | (f3 << 12) | (rd << 7) | op


def _i(imm, rs1, f3, rd, op):
    return (_field(imm, 12) << 20) | (rs1 << 15) | (f3 << 12) | (rd << 7) | op


def _s(imm, rs2, rs1, f3, op):
    imm = _field(imm, 12)
    return ((imm >> 5) << 25) | (rs2 << 20) | (rs1 << 15) | (f3 << 12) | ((imm & 0x1F) << 7) | op


def _b(imm, rs2, rs1, f3):
    imm = _field(imm, 13)
    return (
        ((imm >> 12) << 31)
        | (((imm >> 5) & 0x3F) << 25)
        | (rs2 << 20)
        | (rs1 << 15)
        | (f3 << 12)
        | (((imm >> 1) & 0xF) << 8)
        | (((imm >> 11) & 1) << 7)
        | 0x63
    )


def _u(imm20, rd, op):
    return (_field(imm20, 20) << 12) | (rd << 7) | op


def _j(imm, rd):
    imm = _field(imm, 21)
    return (
        ((imm >> 20) << 31)
        | (((imm >> 1) & 0x3FF) << 21)
        | (((imm >> 11) & 1) << 20)
        | (((imm >> 12) & 0xFF) << 12)
        | (rd << 7)
        | 0x6F
    )


# R-type
def add(rd, rs1, rs2):
    return _r(0x00, rs2, rs1, 0, rd, 0x33)


def sub(rd, rs1, rs2):
    return _r(0x20, rs2, rs1, 0, rd, 0x33)


def sll(rd, rs1, rs2):
    return _r(0x00, rs2, rs1, 1, rd, 0x33)


def slt(rd, rs1, rs2):
    return _r(0x00, rs2, rs1, 2, rd, 0x33)


def sltu(rd, rs1, rs2):
    return _r(0x00, rs2, rs1, 3, rd, 0x33)


def xor(rd, rs1, rs2):
    return _r(0x00, rs2, rs1, 4, rd, 0x33)


def srl(rd, rs1, rs2):
    return _r(0x00, rs2, rs1, 5, rd, 0x33)


def sra(rd, rs1, rs2):
    return _r(0x20, rs2, rs1, 5, rd, 0x33)


def or_(rd, rs1, rs2):
    return _r(0x00, rs2, rs1, 6, rd, 0x33)


def and_(rd, rs1, rs2):
    return _r(0x00, rs2, rs1, 7, rd, 0x33)


# I-type ALU
def addi(rd, rs1, imm):
    return _i(imm, rs1, 0, rd, 0x13)


def slti(rd, rs1, imm):
    return _i(imm, rs1, 2, rd, 0x13)


def sltiu(rd, rs1, imm):
    return _i(imm, rs1, 3, rd, 0x13)


def xori(rd, rs1, imm):
    return _i(imm, rs1, 4, rd, 0x13)


def ori(rd, rs1, imm):
    return _i(imm, rs1, 6, rd, 0x13)


def andi(rd, rs1, imm):
    return _i(imm, rs1, 7, rd, 0x13)


def slli(rd, rs1, shamt):
    return _r(0x00, shamt, rs1, 1, rd, 0x13)


def srli(rd, rs1, shamt):
    return _r(0x00, shamt, rs1, 5, rd, 0x13)


def srai(rd, rs1, shamt):
    return _r(0x20, shamt, rs1, 5, rd, 0x13)


# U/J-type
def lui(rd, imm20):
    return _u(imm20, rd, 0x37)


def auipc(rd, imm20):
    return _u(imm20, rd, 0x17)


def jal(rd, off):
    return _j(off, rd)


def jalr(rd, rs1, imm):
    return _i(imm, rs1, 0, rd, 0x67)


# Branches
def beq(rs1, rs2, off):
    return _b(off, rs2, rs1, 0)


def bne(rs1, rs2, off):
    return _b(off, rs2, rs1, 1)


def blt(rs1, rs2, off):
    return _b(off, rs2, rs1, 4)


def bge(rs1, rs2, off):
    return _b(off, rs2, rs1, 5)


def bltu(rs1, rs2, off):
    return _b(off, rs2, rs1, 6)


def bgeu(rs1, rs2, off):
    return _b(off, rs2, rs1, 7)


# Loads: lw(rd, off, rs1) encodes "lw rd, off(rs1)"
def lb(rd, off, rs1):
    return _i(off, rs1, 0, rd, 0x03)


def lh(rd, off, rs1):
    return _i(off, rs1, 1, rd, 0x03)


def lw(rd, off, rs1):
    return _i(off, rs1, 2, rd, 0x03)


def lbu(rd, off, rs1):
    return _i(off, rs1, 4, rd, 0x03)


def lhu(rd, off, rs1):
    return _i(off, rs1, 5, rd, 0x03)


# Stores: sw(rs2, off, rs1) encodes "sw rs2, off(rs1)"
def sb(rs2, off, rs1):
    return _s(off, rs2, rs1, 0, 0x23)


def sh(rs2, off, rs1):
    return _s(off, rs2, rs1, 1, 0x23)


def sw(rs2, off, rs1):
    return _s(off, rs2, rs1, 2, 0x23)


# System
def csrrw(rd, csr, rs1):
    return _i(csr, rs1, 1, rd, 0x73)


def csrrs(rd, csr, rs1):
    return _i(csr, rs1, 2, rd, 0x73)


def csrrc(rd, csr, rs1):
    return _i(csr, rs1, 3, rd, 0x73)


def csrrwi(rd, csr, zimm):
    return _i(csr, zimm, 5, rd, 0x73)


def csrrsi(rd, csr, zimm):
    return _i(csr, zimm, 6, rd, 0x73)


def csrrci(rd, csr, zimm):
    return _i(csr, zimm, 7, rd, 0x73)


def ecall():
    return 0x00000073


def ebreak():
    return 0x00100073


def mret():
    return 0x30200073


def wfi():
    return 0x10500073


def fence():
    return 0x0000000F


def fence_i():
    return 0x0000100F


def nop():
    return addi(0, 0, 0)

"""Golden-model RV32I + Zicsr instruction-set simulator.

Mirrors the Pulsar-V core's architectural behavior exactly: same CSR set,
same illegal-instruction rules, misaligned loads/stores/jumps trap, wfi and
fence retire as no-ops. Timing (cycle counters) is not modeled; programs
checked against this model must not read cycle CSRs or the event counters.

Memory is a word-indexed dict. MMIO: a store to 0x1000_0000 appends the low
byte to stdout_buf; a store to 0x1000_0008 sets exited/exit_code.
"""

MASK32 = 0xFFFFFFFF
MEM_BASE = 0x80000000
MMIO_PUTCHAR = 0x10000000
MMIO_EXIT = 0x10000008

CAUSE_MISALIGNED_FETCH = 0
CAUSE_ILLEGAL = 2
CAUSE_BREAKPOINT = 3
CAUSE_MISALIGNED_LOAD = 4
CAUSE_MISALIGNED_STORE = 6
CAUSE_ECALL_M = 11

MISA_VALUE = 0x40000100

# CSR address -> storage key (None: handled specially)
CSR_MSTATUS = 0x300
CSR_MISA = 0x301
CSR_MIE = 0x304
CSR_MTVEC = 0x305
CSR_MSTATUSH = 0x310
CSR_MSCRATCH = 0x340
CSR_MEPC = 0x341
CSR_MCAUSE = 0x342
CSR_MTVAL = 0x343
CSR_MIP = 0x344
CSR_MCYCLE = 0xB00
CSR_MINSTRET = 0xB02
CSR_MCYCLEH = 0xB80
CSR_MINSTRETH = 0xB82
CSR_CYCLE = 0xC00
CSR_INSTRET = 0xC02
CSR_CYCLEH = 0xC80
CSR_INSTRETH = 0xC82
CSR_MVENDORID = 0xF11
CSR_MARCHID = 0xF12
CSR_MIMPID = 0xF13
CSR_MHARTID = 0xF14
CSR_CUSTOM = tuple(range(0x7C0, 0x7C8))

KNOWN_CSRS = frozenset(
    [
        CSR_MSTATUS, CSR_MISA, CSR_MIE, CSR_MTVEC, CSR_MSTATUSH, CSR_MSCRATCH,
        CSR_MEPC, CSR_MCAUSE, CSR_MTVAL, CSR_MIP, CSR_MCYCLE, CSR_MINSTRET,
        CSR_MCYCLEH, CSR_MINSTRETH, CSR_CYCLE, CSR_INSTRET, CSR_CYCLEH,
        CSR_INSTRETH, CSR_MVENDORID, CSR_MARCHID, CSR_MIMPID, CSR_MHARTID,
    ]
    + list(CSR_CUSTOM)
)


def sext(value, bits):
    value &= (1 << bits) - 1
    if value & (1 << (bits - 1)):
        value -= 1 << bits
    return value


def u32(value):
    return value & MASK32


def s32(value):
    return sext(value, 32)


class Trap(Exception):
    def __init__(self, cause, tval):
        super().__init__(f"trap cause={cause}")
        self.cause = cause
        self.tval = tval


class Iss:
    def __init__(self, reset_pc=MEM_BASE, trace=False):
        self.trace_en = trace
        self.trace = []  # (pc, instr, (rd, wdata) or None) per instruction
        self._wr_log = None
        self.pc = reset_pc
        self.regs = [0] * 32
        self.mem = {}
        self.mstatus_mie = 0
        self.mstatus_mpie = 0
        self.mtvec = 0
        self.mscratch = 0
        self.mepc = 0
        self.mcause = 0
        self.mtval = 0
        self.mie = 0
        self.custom = {a: 0 for a in CSR_CUSTOM}
        self.instret = 0
        self.stdout_buf = bytearray()
        self.exited = False
        self.exit_code = 0
        self.mem_writes = set()  # word addresses touched by stores
        self.reg_writes = set()  # registers architecturally written

    # -- memory ------------------------------------------------------------
    def read_word(self, waddr):
        return self.mem.get(waddr & ~3, 0)

    def write_word(self, waddr, value, strb):
        waddr &= ~3
        if waddr == MMIO_PUTCHAR:
            self.stdout_buf.append(value & 0xFF)
            return
        if waddr == MMIO_EXIT:
            self.exited = True
            self.exit_code = value
            return
        old = self.mem.get(waddr, 0)
        new = old
        for i in range(4):
            if strb & (1 << i):
                mask = 0xFF << (8 * i)
                new = (new & ~mask) | (value & mask)
        self.mem[waddr] = new
        self.mem_writes.add(waddr)

    # -- CSRs --------------------------------------------------------------
    def csr_read(self, addr):
        if addr == CSR_MSTATUS:
            return (0b11 << 11) | (self.mstatus_mpie << 7) | (self.mstatus_mie << 3)
        if addr == CSR_MISA:
            return MISA_VALUE
        if addr == CSR_MIE:
            return self.mie
        if addr == CSR_MTVEC:
            return self.mtvec & ~3
        if addr == CSR_MSCRATCH:
            return self.mscratch
        if addr == CSR_MEPC:
            return self.mepc & ~3
        if addr == CSR_MCAUSE:
            return self.mcause
        if addr == CSR_MTVAL:
            return self.mtval
        if addr in (CSR_MSTATUSH, CSR_MIP, CSR_MVENDORID, CSR_MARCHID, CSR_MIMPID,
                    CSR_MHARTID):
            return 0
        if addr in (CSR_MCYCLE, CSR_MCYCLEH, CSR_CYCLE, CSR_CYCLEH):
            return 0  # cycle timing is not modeled
        if addr in (CSR_MINSTRET, CSR_INSTRET):
            return u32(self.instret)
        if addr in (CSR_MINSTRETH, CSR_INSTRETH):
            return u32(self.instret >> 32)
        if addr in CSR_CUSTOM:
            return self.custom[addr]
        raise Trap(CAUSE_ILLEGAL, 0)  # unreachable: execute() checks KNOWN_CSRS first

    def csr_write(self, addr, value):
        if addr == CSR_MSTATUS:
            self.mstatus_mie = (value >> 3) & 1
            self.mstatus_mpie = (value >> 7) & 1
        elif addr == CSR_MTVEC:
            self.mtvec = value & ~3
        elif addr == CSR_MSCRATCH:
            self.mscratch = value
        elif addr == CSR_MEPC:
            self.mepc = value & ~3
        elif addr == CSR_MCAUSE:
            self.mcause = value
        elif addr == CSR_MTVAL:
            self.mtval = value
        elif addr == CSR_MIE:
            self.mie = value
        elif addr == CSR_MINSTRET:
            self.instret = (self.instret & ~MASK32) | value
            self._instret_written = True  # write precedence over the increment
        elif addr == CSR_MINSTRETH:
            self.instret = (self.instret & MASK32) | (value << 32)
            self._instret_written = True
        elif addr in CSR_CUSTOM:
            self.custom[addr] = value
        # misa/mstatush/mip/mcycle(h): legal writes, ignored or timing-only

    # -- execution ---------------------------------------------------------
    def take_trap(self, cause, tval):
        self.mepc = self.pc
        self.mcause = cause
        self.mtval = u32(tval)
        self.mstatus_mpie = self.mstatus_mie
        self.mstatus_mie = 0
        self.pc = self.mtvec & ~3

    def step(self):
        """Execute one instruction; returns the instruction word."""
        instr = self.read_word(self.pc)
        pc = self.pc
        self._wr_log = None
        self._instret_written = False
        try:
            next_pc = self.execute(instr)
            if not self._instret_written:
                self.instret += 1
            self.pc = next_pc
        except Trap as t:
            self.take_trap(t.cause, t.tval)
        if self.trace_en:
            self.trace.append((pc, instr, self._wr_log))
        return instr

    def execute(self, instr):
        pc = self.pc
        if instr & 3 != 3:
            raise Trap(CAUSE_ILLEGAL, instr)
        opcode = instr & 0x7F
        rd = (instr >> 7) & 0x1F
        f3 = (instr >> 12) & 7
        rs1 = (instr >> 15) & 0x1F
        rs2 = (instr >> 20) & 0x1F
        f7 = instr >> 25
        r1 = self.regs[rs1]
        r2 = self.regs[rs2]
        imm_i = sext(instr >> 20, 12)
        next_pc = u32(pc + 4)

        def wr(value):
            if rd != 0:
                self.regs[rd] = u32(value)
                self.reg_writes.add(rd)
                self._wr_log = (rd, u32(value))

        if opcode == 0x37:  # lui
            wr(instr & 0xFFFFF000)
        elif opcode == 0x17:  # auipc
            wr(pc + (instr & 0xFFFFF000))
        elif opcode == 0x6F:  # jal
            imm = sext(
                ((instr >> 31) << 20)
                | (((instr >> 12) & 0xFF) << 12)
                | (((instr >> 20) & 1) << 11)
                | (((instr >> 21) & 0x3FF) << 1),
                21,
            )
            target = u32(pc + imm)
            if target & 3:
                raise Trap(CAUSE_MISALIGNED_FETCH, target)
            wr(pc + 4)
            next_pc = target
        elif opcode == 0x67:  # jalr
            if f3 != 0:
                raise Trap(CAUSE_ILLEGAL, instr)
            target = u32(r1 + imm_i) & ~1
            if target & 3:
                raise Trap(CAUSE_MISALIGNED_FETCH, target)
            wr(pc + 4)
            next_pc = target
        elif opcode == 0x63:  # branches
            if f3 in (2, 3):
                raise Trap(CAUSE_ILLEGAL, instr)
            imm = sext(
                ((instr >> 31) << 12)
                | (((instr >> 7) & 1) << 11)
                | (((instr >> 25) & 0x3F) << 5)
                | (((instr >> 8) & 0xF) << 1),
                13,
            )
            taken = {
                0: r1 == r2,
                1: r1 != r2,
                4: s32(r1) < s32(r2),
                5: s32(r1) >= s32(r2),
                6: r1 < r2,
                7: r1 >= r2,
            }[f3]
            if taken:
                target = u32(pc + imm)
                if target & 3:
                    raise Trap(CAUSE_MISALIGNED_FETCH, target)
                next_pc = target
        elif opcode == 0x03:  # loads
            if f3 in (3, 6, 7):
                raise Trap(CAUSE_ILLEGAL, instr)
            addr = u32(r1 + imm_i)
            size = f3 & 3
            if (size == 1 and addr & 1) or (size == 2 and addr & 3):
                raise Trap(CAUSE_MISALIGNED_LOAD, addr)
            word = self.read_word(addr)
            off = addr & 3
            if size == 0:
                val = (word >> (8 * off)) & 0xFF
                wr(sext(val, 8) if f3 == 0 else val)
            elif size == 1:
                val = (word >> (16 * (off >> 1))) & 0xFFFF
                wr(sext(val, 16) if f3 == 1 else val)
            else:
                wr(word)
        elif opcode == 0x23:  # stores
            if f3 > 2:
                raise Trap(CAUSE_ILLEGAL, instr)
            imm = sext(((instr >> 25) << 5) | ((instr >> 7) & 0x1F), 12)
            addr = u32(r1 + imm)
            if (f3 == 1 and addr & 1) or (f3 == 2 and addr & 3):
                raise Trap(CAUSE_MISALIGNED_STORE, addr)
            off = addr & 3
            if f3 == 0:
                self.write_word(addr, (r2 & 0xFF) * 0x01010101, 1 << off)
            elif f3 == 1:
                self.write_word(addr, (r2 & 0xFFFF) * 0x00010001, 0b11 << off)
            else:
                self.write_word(addr, r2, 0b1111)
        elif opcode == 0x13:  # ALU immediates
            if f3 == 1:
                if f7 != 0x00:
                    raise Trap(CAUSE_ILLEGAL, instr)
                wr(r1 << (rs2 & 0x1F))
            elif f3 == 5:
                if f7 == 0x00:
                    wr(r1 >> (rs2 & 0x1F))
                elif f7 == 0x20:
                    wr(s32(r1) >> (rs2 & 0x1F))
                else:
                    raise Trap(CAUSE_ILLEGAL, instr)
            else:
                wr(self.alu_op(f3, 0, r1, u32(imm_i)))
        elif opcode == 0x33:  # ALU register
            if f7 == 0x00:
                wr(self.alu_op(f3, 0, r1, r2))
            elif f7 == 0x20:
                if f3 == 0:
                    wr(r1 - r2)
                elif f3 == 5:
                    wr(s32(r1) >> (r2 & 0x1F))
                else:
                    raise Trap(CAUSE_ILLEGAL, instr)
            else:
                raise Trap(CAUSE_ILLEGAL, instr)
        elif opcode == 0x0F:  # fence / fence.i
            if f3 not in (0, 1):
                raise Trap(CAUSE_ILLEGAL, instr)
        elif opcode == 0x73:  # system
            if f3 == 0:
                if instr == 0x00000073:
                    raise Trap(CAUSE_ECALL_M, 0)
                if instr == 0x00100073:
                    raise Trap(CAUSE_BREAKPOINT, pc)
                if instr == 0x30200073:  # mret
                    self.mstatus_mie = self.mstatus_mpie
                    self.mstatus_mpie = 1
                    next_pc = self.mepc & ~3
                elif instr == 0x10500073:  # wfi
                    pass
                else:
                    raise Trap(CAUSE_ILLEGAL, instr)
            elif f3 == 4:
                raise Trap(CAUSE_ILLEGAL, instr)
            else:
                csr = instr >> 20
                op = f3 & 3
                wen = op == 1 or rs1 != 0
                if csr not in KNOWN_CSRS or (wen and (csr >> 10) == 3):
                    raise Trap(CAUSE_ILLEGAL, instr)
                old = self.csr_read(csr)
                wdata = rs1 if f3 & 4 else r1
                if wen:
                    if op == 1:
                        newval = wdata
                    elif op == 2:
                        newval = old | wdata
                    else:
                        newval = old & ~wdata
                    self.csr_write(csr, u32(newval))
                wr(old)
        else:
            raise Trap(CAUSE_ILLEGAL, instr)
        return next_pc

    @staticmethod
    def alu_op(f3, _f7bit, a, b):
        if f3 == 0:
            return a + b
        if f3 == 1:
            return a << (b & 0x1F)
        if f3 == 2:
            return 1 if s32(a) < s32(b) else 0
        if f3 == 3:
            return 1 if u32(a) < u32(b) else 0
        if f3 == 4:
            return a ^ b
        if f3 == 5:
            return a >> (b & 0x1F)
        if f3 == 6:
            return a | b
        return a & b

    def run(self, max_steps=100000):
        for _ in range(max_steps):
            if self.exited:
                return True
            self.step()
        return self.exited

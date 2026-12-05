export const programBase = 0x80000000;
export const breakpoint = 0x00100073;
export const maxInstructions = 128;

const registerNames = [
  "zero", "ra", "sp", "gp", "tp", "t0", "t1", "t2",
  "s0", "s1", "a0", "a1", "a2", "a3", "a4", "a5",
  "a6", "a7", "s2", "s3", "s4", "s5", "s6", "s7",
  "s8", "s9", "s10", "s11", "t3", "t4", "t5", "t6"
];

const registerOps = new Map(Object.entries({
  add: [0, 0], sub: [0, 0x20], sll: [1, 0], slt: [2, 0], sltu: [3, 0],
  xor: [4, 0], srl: [5, 0], sra: [5, 0x20], or: [6, 0], and: [7, 0]
}));
const immediateOps = new Map(Object.entries({addi: 0, slti: 2, sltiu: 3, xori: 4, ori: 6, andi: 7}));
const shiftOps = new Map(Object.entries({slli: [1, 0], srli: [5, 0], srai: [5, 0x20]}));
const loadOps = new Map(Object.entries({lb: 0, lh: 1, lw: 2, lbu: 4, lhu: 5}));
const storeOps = new Map(Object.entries({sb: 0, sh: 1, sw: 2}));
const branchOps = new Map(Object.entries({beq: 0, bne: 1, blt: 4, bge: 5, bltu: 6, bgeu: 7}));
const fixedOps = new Map(Object.entries({nop: 0x13, ecall: 0x73, ebreak: breakpoint, ret: 0x8067}));

function register(token) {
  const name = token.toLowerCase();
  const index = /^x(?:[0-9]|[12][0-9]|3[01])$/.test(name) ? Number(name.slice(1))
    : name === "fp" ? 8 : registerNames.indexOf(name);
  if (index < 0) throw new Error("Unknown register " + token);
  return index;
}

function integer(token, min, max) {
  const magnitude = /^[+-]?(?:0x[0-9a-f]+|0b[01]+|\d+)$/i.test(token)
    ? Number(token.replace(/^[+-]/, "")) : NaN;
  const value = token.startsWith("-") ? -magnitude : magnitude;
  if (!Number.isInteger(value) || value < min || value > max) {
    throw new Error("Expected an integer from " + min + " to " + max + ", got " + token);
  }
  return value;
}

function address(token) {
  const parts = /^([^()]+)\(\s*([a-z0-9]+)\s*\)$/i.exec(token.trim());
  if (!parts) throw new Error("Expected offset(register), got " + token);
  return [integer(parts[1].trim(), -2048, 2047), register(parts[2])];
}

function target(token, pc, labels, min, max) {
  const value = labels.has(token) ? labels.get(token) - pc : integer(token, min, max);
  if (value < min || value > max || value % 2 !== 0) {
    throw new Error("Expected an even branch offset from " + min + " to " + max);
  }
  return value;
}

function iType(opcode, rd, funct3, rs1, immediate) {
  return (immediate & 0xfff) << 20 | rs1 << 15 | funct3 << 12 | rd << 7 | opcode;
}

function encode(text, pc, labels) {
  const [, operation, operandText] = /^(\S+)(?:\s+(.*))?$/.exec(text);
  const op = operation.toLowerCase();
  const args = operandText ? operandText.split(",").map(token => token.trim()) : [];
  const operands = (count) => {
    if (args.length !== count || args.some(token => !token)) {
      throw new Error(op + " expects " + count + (count === 1 ? " operand" : " operands"));
    }
    return args;
  };

  if (fixedOps.has(op)) {
    operands(0);
    return fixedOps.get(op);
  }
  if (registerOps.has(op)) {
    const [rd, rs1, rs2] = operands(3).map(register);
    const [funct3, funct7] = registerOps.get(op);
    return funct7 << 25 | rs2 << 20 | rs1 << 15 | funct3 << 12 | rd << 7 | 0x33;
  }
  if (immediateOps.has(op) || shiftOps.has(op)) {
    const [rd, rs1, immediate] = operands(3);
    const shift = shiftOps.get(op);
    const value = shift ? shift[1] << 5 | integer(immediate, 0, 31) : integer(immediate, -2048, 2047);
    return iType(0x13, register(rd), shift ? shift[0] : immediateOps.get(op), register(rs1), value);
  }
  if (loadOps.has(op) || storeOps.has(op) || op === "jalr") {
    const [reg, operand] = operands(2);
    const index = register(reg);
    const [offset, rs1] = address(operand);
    if (loadOps.has(op)) return iType(0x03, index, loadOps.get(op), rs1, offset);
    if (op === "jalr") return iType(0x67, index, 0, rs1, offset);
    const value = offset & 0xfff;
    return (value >>> 5) << 25 | index << 20 | rs1 << 15 | storeOps.get(op) << 12 | (value & 31) << 7 | 0x23;
  }
  if (branchOps.has(op)) {
    const [rs1, rs2, label] = operands(3);
    const offset = target(label, pc, labels, -4096, 4094) & 0x1fff;
    return (offset >>> 12) << 31 | ((offset >>> 5) & 63) << 25 |
      register(rs2) << 20 | register(rs1) << 15 | branchOps.get(op) << 12 |
      ((offset >>> 1) & 15) << 8 | ((offset >>> 11) & 1) << 7 | 0x63;
  }
  if (op === "jal" || op === "j") {
    const [rd, label] = op === "j" ? ["x0", ...operands(1)] : operands(2);
    const offset = target(label, pc, labels, -1048576, 1048574) & 0x1fffff;
    return (offset >>> 20) << 31 | ((offset >>> 1) & 1023) << 21 |
      ((offset >>> 11) & 1) << 20 | ((offset >>> 12) & 255) << 12 | register(rd) << 7 | 0x6f;
  }
  if (op === "lui" || op === "auipc") {
    const [rd, value] = operands(2);
    return (integer(value, -524288, 1048575) & 0xfffff) << 12 | register(rd) << 7 | (op === "lui" ? 0x37 : 0x17);
  }
  throw new Error("Unsupported instruction " + operation);
}

export function assemble(source) {
  if (source.length > 16384) throw new Error("This lab accepts up to 16,384 characters of assembly.");
  const labels = new Map();
  const instructions = [];
  for (const [index, line] of source.split(/\r?\n/).entries()) {
    let text = line.split(/#|\/\//, 1)[0].trim();
    const pc = programBase + instructions.length * 4;
    const label = /^([a-z_][a-z0-9_]*):\s*/i.exec(text);
    if (label) {
      if (labels.has(label[1])) throw new Error("Line " + (index + 1) + " · Duplicate label " + label[1]);
      labels.set(label[1], pc);
      text = text.slice(label[0].length);
    }
    if (text) instructions.push({pc, text, line: index + 1});
  }
  if (!instructions.length || instructions.length > maxInstructions) {
    throw new Error("Enter between 1 and " + maxInstructions + " instructions.");
  }
  return instructions.map(instruction => {
    try {
      const word = encode(instruction.text, instruction.pc, labels) >>> 0;
      return {...instruction, word};
    } catch (error) {
      throw new Error("Line " + instruction.line + " · " + error.message);
    }
  });
}

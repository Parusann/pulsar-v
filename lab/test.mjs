import assert from "node:assert/strict";
import {test} from "node:test";
import {assemble, maxInstructions} from "../docs/lab/assembler.mjs";
import {cycleLimit, loadCore, simulate} from "../docs/lab/simulate.mjs";

const core = await loadCore();
const run = (source) => simulate(core, assemble(source));

test("assembler encodes register aliases, labels and signed immediates", () => {
  const program = assemble("loop: addi a0, zero, -0x1 # comment\n sw a0, -4(sp)\n bne a0, zero, loop\n ret");
  assert.deepEqual(program.map(row => row.word), [0xfff00513, 0xfea12e23, 0xfe051ce3, 0x00008067]);
});

test("assembler reports line-specific mistakes and enforces its program limit", () => {
  assert.throws(() => assemble("nop\naddi x32, x0, 1"), /Line 2.*Unknown register/);
  assert.throws(() => assemble("addi x1, x0, 2048"), /Line 1.*2047/);
  assert.throws(() => assemble("j nowhere"), /Line 1.*nowhere/);
  assert.throws(() => assemble("label: nop\nlabel: nop"), /Line 2.*Duplicate label/);
  assert.throws(() => assemble(".include \"input\""), /Unsupported instruction/);
  assert.throws(() => assemble("nop\n".repeat(maxInstructions + 1)), /128 instructions/);
});

test("pipelined RTL forwards simultaneously from MEM and WB", () => {
  const {frames, outcome} = run("addi x1,x0,5\naddi x2,x1,3\nadd x3,x2,x1");
  assert.equal(outcome, "breakpoint");
  assert.equal(frames.at(-1).registers[3], 13);
  assert(frames.some(frame => frame.forward[0] === 1 && frame.forward[1] === 2));
});

test("registered memory matches the native testbench on stores, load-use, and retirement", () => {
  const {frames} = run("lui x1,0x80001\naddi x2,x0,21\nsw x2,0(x1)\nlw x3,0(x1)\nadd x4,x3,x3\nsw x4,4(x1)");
  assert.deepEqual(frames.filter(frame => frame.stall).map(frame => frame.cycle), [5]);
  assert.equal(frames[5].stages[2], null);
  const writes = frames.flatMap(frame => frame.retire?.rd ? [[frame.cycle, frame.retire.rd, frame.retire.rdValue]] : []);
  assert.deepEqual(writes, [[5, 1, 0x80001000], [6, 2, 21], [8, 3, 21], [10, 4, 42]]);
  assert.deepEqual(frames.at(-1).accesses.map(({address, word, writeMask}) => [address, word, writeMask]),
    [[0x80001004, 42, 15], [0x80001000, 21, 0]]);
});

test("byte enables preserve the word and signed loads extend the selected byte", () => {
  const {frames} = run("lui x1,0x80001\naddi x2,x0,-1\nsb x2,1(x1)\nlb x3,1(x1)\nlbu x4,1(x1)");
  assert(frames.some(frame => frame.access?.writeMask === 2 && frame.access.word === 0xff00));
  assert.equal(frames.at(-1).registers[3], 0xffffffff);
  assert.equal(frames.at(-1).registers[4], 0xff);
});

test("loop predicts taken and flushes on its first taken branch and final exit", () => {
  const {frames, outcome} = run("addi x1,x0,4\naddi x2,x0,0\nloop: addi x2,x2,1\naddi x1,x1,-1\nbne x1,x0,loop\nadd x3,x2,x0");
  assert.equal(outcome, "breakpoint");
  assert.equal(frames.at(-1).registers[3], 4);
  assert.deepEqual(frames.filter(frame => frame.mispredict).map(frame => frame.redirect),
    [0x80000008, 0x80000014]);
  assert(frames.some(frame => frame.predictTaken));
});

test("runs have fresh state and stop on traps or at the cycle budget", () => {
  run("lui x1,0x80001\naddi x2,x0,21\nsw x2,0(x1)");
  const clean = run("lui x1,0x80001\nlw x3,0(x1)\naddi x0,x0,7\necall");
  assert.deepEqual([...clean.frames.at(-1).registers.slice(0, 4)], [0, 0x80001000, 0, 0]);
  assert.equal(clean.outcome, "trap");
  assert.equal(run("ebreak").outcome, "breakpoint");
  const loop = run("loop: j loop");
  assert.equal(loop.outcome, "cycle limit");
  assert.equal(loop.frames.length, cycleLimit);
});

import createCore from "./core.mjs";
import {breakpoint, programBase} from "./assembler.mjs";

export const cycleLimit = 256;
export const hex = (value) => "0x" + value.toString(16).toUpperCase().padStart(8, "0");

let corePromise;
export function loadCore() {
  corePromise ??= createCore().catch(error => {
    corePromise = undefined;
    throw error;
  });
  return corePromise;
}

export function simulate(core, instructions) {
  core._lab_init();
  core.HEAPU32.set(instructions.map(entry => entry.word), core._lab_program() / 4);
  if (!core._lab_reset(instructions.length)) throw new Error("The program does not fit the CPU lab.");
  const source = new Map(instructions.map(entry => [entry.pc, entry]));
  source.set(programBase + instructions.length * 4, {text: "ebreak", word: breakpoint});
  const decode = (address, word) => {
    const entry = source.get(address);
    return {pc: address, text: entry?.word === word ? entry.text : hex(word)};
  };
  const registers = new Uint32Array(32);
  const frames = [];
  const recent = new Map();
  const counts = {retired: 0, stalls: 0, misses: 0};
  let outcome = "cycle limit";
  for (let index = 0; index < cycleLimit; index++) {
    const start = core._lab_cycle() / 4;
    const [cycle, fetch, decodePC, execute, memory, writeback, valid,
      stall, redirect, redirectPC, mispredict, forwardA, forwardB, forwardStore, predictTaken,
      retire, retirePC, retireWord, trap, rd, rdValue, writeMask, dataAddress, dataWord,
      load, mapped, ...words] = core.HEAPU32.subarray(start, start + 31);
    const stages = [fetch, decodePC, execute, memory, writeback].map((pc, i) =>
      valid & (1 << i) ? decode(pc, words[i]) : null);
    const access = (load || writeMask) && {
      address: dataAddress, word: dataWord, writeMask, mapped: !!mapped, cycle
    };
    if (access) {
      recent.delete(dataAddress);
      recent.set(dataAddress, access);
      if (recent.size > 8) recent.delete(recent.keys().next().value);
    }
    if (retire && !trap) {
      counts.retired++;
      if (rd) registers[rd] = rdValue;
    }
    if (stall) counts.stalls++;
    if (mispredict) counts.misses++;
    frames.push({
      cycle, stages, stall: !!stall, redirect: redirect ? redirectPC : null,
      mispredict: !!mispredict, forward: [forwardA, forwardB], forwardStore: !!forwardStore,
      predictTaken: !!predictTaken, retire: retire ? {...decode(retirePC, retireWord), trap: !!trap, rd, rdValue} : null,
      registers: registers.slice(), accesses: [...recent.values()].reverse(), access, counts: {...counts}
    });
    if (retire && trap) {
      outcome = retireWord === breakpoint ? "breakpoint" : "trap";
      break;
    }
  }
  return {frames, outcome};
}

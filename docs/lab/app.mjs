import {assemble} from "./assembler.mjs";
import {drawPipeline} from "./pipeline.mjs";
import {cycleLimit, hex, loadCore, simulate} from "./simulate.mjs";

const examples = {
  forward: [
    "# Forward two earlier results.",
    "addi x1, x0, 5",
    "addi x2, x1, 3",
    "add  x3, x2, x1"
  ],
  load: [
    "# Use a load result immediately.",
    "lui  x1, 0x80001",
    "addi x2, x0, 21",
    "sw   x2, 0(x1)",
    "lw   x3, 0(x1)",
    "add  x4, x3, x3",
    "sw   x4, 4(x1)"
  ],
  branch: [
    "# Watch the predictor learn.",
    "addi x1, x0, 4",
    "addi x2, x0, 0",
    "loop: addi x2, x2, 1",
    "      addi x1, x1, -1",
    "      bne  x1, x0, loop",
    "add   x3, x2, x0"
  ]
};

const get = (id) => document.getElementById(id);
const simulation = document.querySelector(".simulation");
const scene = get("pipeline");
const example = get("example");
const editor = get("assembly");
const run = get("run");
const status = get("run-status");
const cycle = get("cycle");
const angle = get("angle");
const previous = get("previous");
const next = get("next");
const stageCells = [...get("stages").children].map(row => ({
  opcode: row.querySelector("code"), address: row.querySelector("small")
}));

function make(tag, text) {
  const element = document.createElement(tag);
  if (text !== undefined) element.textContent = text;
  return element;
}

const registerCells = Array.from({length: 32}, (_, register) => {
  const row = make("div");
  const value = make("dd", hex(0));
  row.append(make("dt", "x" + register), value);
  get("registers").append(row);
  return {row, value};
});

let hardware;
let frames = [];

function selectExample() {
  editor.value = examples[example.value].join("\n") + "\n";
}

function explain(frame, before) {
  const instruction = frame.retire;
  if (instruction?.trap) {
    return "Stopped at " + instruction.text + " · " + hex(instruction.pc);
  }
  if (frame.mispredict) return "Branch misprediction. Fetch will restart at " + hex(frame.redirect) + ".";
  if (frame.redirect !== null) return "Control redirected to " + hex(frame.redirect) + ".";
  if (frame.stall) return "Load-use stall. Fetch and Decode hold while the load advances.";
  if (before?.stall) return "Execute bubble. The held instruction enters Execute on the next clock.";
  if (before?.redirect != null) return "Fetch restarted at " + hex(frame.stages[0].pc) + ".";
  const sources = ["", "Memory", "Writeback"];
  const forwarded = frame.forward.flatMap((source, i) => source
    ? [sources[source] + " → operand " + ["A", "B"][i]] : []);
  if (frame.forwardStore) forwarded.push("Writeback → store data");
  if (forwarded.length) return "Forwarding · " + forwarded.join(" · ");
  if (frame.predictTaken) return "The branch predictor supplies the next fetch address.";
  if (instruction?.rd) return "Retired " + instruction.text + " · x" + instruction.rd + " = " + hex(instruction.rdValue);
  if (instruction) return "Retired " + instruction.text + ".";
  return frame.stages[2] ? frame.stages[2].text + " is in Execute." : "The pipeline is filling.";
}

function showMemory(frame) {
  const tbody = get("memory-rows");
  const rows = frame.accesses.map(access => {
    const row = make("tr");
    const act = access.writeMask ? "Store" : "Load";
    const address = make("td");
    const word = make("td");
    address.append(make("code", hex(access.address)));
    word.append(make("code", access.mapped ? hex(access.word) : "Unmapped"));
    row.append(address, word, make("td", act + " · cycle " + access.cycle));
    row.classList.toggle("changed", access.cycle === frame.cycle);
    return row;
  });
  tbody.replaceChildren(...rows);
  get("memory").hidden = !rows.length;
  get("memory-empty").hidden = !!rows.length;
}

function showDiagram() {
  get("angle-label").value = angle.value + "°";
  if (frames.length) drawPipeline(scene, frames[Number(cycle.value) - 1], Number(angle.value));
}

function showFrame() {
  const frame = frames[Number(cycle.value) - 1];
  if (!frame) return;
  previous.disabled = frame.cycle === 1;
  next.disabled = frame.cycle === frames.length;
  cycle.setAttribute("aria-valuetext", "Cycle " + frame.cycle + " of " + frames.length);
  get("cycle-label").textContent = "Cycle " + frame.cycle + " / " + frames.length;

  for (const [i, cell] of stageCells.entries()) {
    const instruction = frame.stages[i];
    cell.opcode.textContent = instruction?.text ?? "Bubble";
    cell.address.textContent = instruction ? hex(instruction.pc) : "";
  }

  for (const [i, cell] of registerCells.entries()) {
    cell.value.textContent = hex(frame.registers[i]);
    cell.row.classList.toggle("changed", !!frame.retire && !frame.retire.trap && frame.retire.rd === i && i !== 0);
  }

  showMemory(frame);
  get("retired-count").textContent = frame.counts.retired;
  get("stall-count").textContent = frame.counts.stalls;
  get("miss-count").textContent = frame.counts.misses;
  get("cycle-event").textContent = explain(frame, frames[frame.cycle - 2]);
  showDiagram();
}

function simulateProgram(atEvent = false) {
  if (!hardware) return;
  try {
    const result = simulate(hardware, assemble(editor.value));
    frames = result.frames;
    cycle.max = frames.length;
    cycle.disabled = false;
    const eventIndex = frames.findIndex(frame =>
      (example.value === "forward" && frame.forward.includes(1) && frame.forward.includes(2)) ||
      (example.value === "load" && frame.stall) ||
      (example.value === "branch" && frame.mispredict)
    );
    cycle.value = atEvent && eventIndex >= 0 ? eventIndex + 1 : 1;
    status.classList.remove("error");
    const outcome = result.outcome === "cycle limit" ? "Stopped at the " + cycleLimit + "-cycle limit."
      : result.outcome === "breakpoint" ? "Reached a breakpoint." : "Stopped on a CPU trap.";
    status.textContent = outcome + " " + frames.length + " cycles available.";
    showFrame();
  } catch (error) {
    status.classList.add("error");
    status.textContent = error.message;
  }
}

example.addEventListener("change", () => {
  selectExample();
  simulateProgram(true);
});
editor.addEventListener("input", () => {
  example.value = "custom";
  status.classList.remove("error");
  status.textContent = frames.length ? "Program edited. Run it to update the displayed trace." : "Run the program to capture a trace.";
});
get("program-form").addEventListener("submit", event => {
  event.preventDefault();
  simulateProgram();
});
cycle.addEventListener("input", showFrame);
angle.addEventListener("input", showDiagram);
previous.addEventListener("click", () => { cycle.stepDown(); showFrame(); });
next.addEventListener("click", () => { cycle.stepUp(); showFrame(); });
new ResizeObserver(showDiagram).observe(get("pipeline").parentElement);

selectExample();
try {
  hardware = await loadCore();
  run.disabled = false;
  simulateProgram(example.value !== "custom");
} catch {
  status.classList.add("error");
  status.textContent = "Could not load the CPU model. Reload the lab, or open it through the local HTTP server.";
} finally {
  simulation.setAttribute("aria-busy", "false");
}

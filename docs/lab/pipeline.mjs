const stages = ["IF", "ID", "EX", "MEM", "WB"];
const centers = [-6, -3, 0, 3, 6];
const chips = [
  {name: "I-MEM", x: -6, width: 1.85},
  {name: "REGS", x: -3, width: 1.85},
  {name: "BTB", x: 0, width: 1.85},
  {name: "D-MEM", x: 3, width: 1.85}
];
const svgNS = "http://www.w3.org/2000/svg";

function svg(name, attributes, content) {
  const node = document.createElementNS(svgNS, name);
  for (const [key, value] of Object.entries(attributes)) node.setAttribute(key, value);
  if (content) node.textContent = content;
  return node;
}

export function drawPipeline(scene, frame, tilt) {
  const width = scene.clientWidth;
  if (!width) return;
  const theta = tilt * Math.PI / 180;
  const cosine = Math.cos(theta);
  const sine = Math.sin(theta);
  const chipDepth = width < 560 ? -3.04 : -1.97;
  const plane = ([x, y, z]) => [x * cosine - y * sine, (x * sine + y * cosine) * .5 - z];
  const bounds = [-7.75, 7.75].flatMap(x =>
    [chipDepth - .88, 2.78].flatMap(y => [-.13, .66].map(z => plane([x, y, z]))));
  const xs = bounds.map(point => point[0]);
  const ys = bounds.map(point => point[1]);
  const scale = Math.min((width - 20) / (Math.max(...xs) - Math.min(...xs)), 52);
  const height = Math.ceil((Math.max(...ys) - Math.min(...ys)) * scale + 18);
  const project = (point) => {
    const [x, y] = plane(point);
    return [width / 2 + x * scale, 9 + (y - Math.min(...ys)) * scale];
  };
  scene.setAttribute("viewBox", "0 0 " + width + " " + height);
  scene.setAttribute("height", height);
  const picture = document.createDocumentFragment();
  const coord = (point) => project(point).map(value => value.toFixed(1)).join(",");
  const bg = "var(--panel)";
  const edge = "var(--line)";
  const trace = "var(--line)";
  const active = "var(--blue)";
  const eventColor = "var(--orange)";
  const fwdColor = "var(--teal)";
  const tint = (color, percentage) =>
    "color-mix(in srgb, " + color + " " + percentage + "%, " + bg + ")";

  function polygon(points, fill) {
    picture.append(svg("polygon", {
      points: points.map(coord).join(" "),
      fill, stroke: edge, "stroke-width": .9, "stroke-linejoin": "round"
    }));
  }

  function box(left, right, back, front, bottom, top, color, strength) {
    const side = sine >= 0 ? right : left;
    const a = [left, back, top], b = [right, back, top];
    const c = [right, front, top], d = [left, front, top];
    polygon([
      [side, back, bottom], [side, front, bottom],
      [side, front, top], [side, back, top]
    ], tint(color, strength + 6));
    polygon([[left, front, bottom], [right, front, bottom], c, d], tint(color, strength + 3));
    polygon([a, b, c, d], tint(color, strength));
  }

  function path(points, color, direction = false, strokeWidth = 1.25) {
    picture.append(svg("polyline", {
      points: points.map(coord).join(" "),
      fill: "none", stroke: color, "stroke-width": strokeWidth,
      "stroke-linecap": "round", "stroke-linejoin": "round"
    }));
    if (!direction) return;
    const [before, end] = points.slice(-2).map(project);
    const bearing = Math.atan2(end[1] - before[1], end[0] - before[0]);
    const arms = [-.57, .57].map(turn => [
      end[0] - 6 * Math.cos(bearing + turn),
      end[1] - 6 * Math.sin(bearing + turn)
    ]);
    picture.append(svg("polyline", {
      points: [arms[0], end, arms[1]].map(point => point.join(",")).join(" "),
      fill: "none", stroke: color, "stroke-width": strokeWidth,
      "stroke-linecap": "round", "stroke-linejoin": "round"
    }));
  }

  function caption(text, location) {
    const [x, y] = project(location);
    picture.append(svg("text", {x, y}, text));
  }

  box(-7.45, 7.45, chipDepth - .68, 2.52, -.13, 0, "var(--ink)", 4);
  for (const x of centers) {
    for (const offset of [-.55, 0, .55]) {
      path([[x + offset, 2.31, 0], [x + offset, 2.76, 0]], trace);
    }
  }
  for (let i = 0; i < centers.length - 1; i++) {
    const [left, right] = centers.slice(i, i + 2);
    path([[left + 1.1, .1, .02], [right - 1.14, .1, .02]], trace, true);
  }
  for (const chip of chips) {
    const to = chip.name === "BTB" ? centers[0] : chip.x;
    const port = chipDepth + .53;
    const route = chip.name === "BTB"
      ? [[chip.x, port, .025], [chip.x, -.9, .025], [to + .55, -.9, .025], [to + .55, -.55, .025]]
      : [[chip.x, port, .025], [to, -.55, .025]];
    path(route, chip.name === "BTB" && frame.predictTaken ? active : trace);
  }
  function feedback(from, to, lane, color) {
    path([[from, .72, .045], [from, lane, .045],
      [to, lane, .045], [to, .77, .045]], color, true, 2);
  }
  if (frame.forward.includes(1)) feedback(3, -.27, 1.19, fwdColor);
  if (frame.forward.includes(2)) feedback(6, .35, 1.84, fwdColor);
  if (frame.forwardStore) feedback(6, 3, 2.12, fwdColor);
  if (frame.redirect !== null) feedback(0, -6, 1.58, eventColor);
  if (frame.stall) {
    for (const x of [-6, -3]) path([[x - .53, .96, .04], [x + .53, .96, .04]], eventColor, false, 2);
  }

  const models = chips.map(chip => ({
    ...chip, y: chipDepth, depth: .95, height: .26,
    color: chip.name === "BTB" && (frame.predictTaken || frame.redirect !== null) ? eventColor : "var(--ink)",
    strength: chip.name === "BTB" && (frame.predictTaken || frame.redirect !== null) ? 20 : 7
  }));
  for (const [index, name] of stages.entries()) {
    const occupied = Boolean(frame.stages[index]);
    const interrupted = (frame.stall || frame.redirect !== null) && index < 2;
    models.push({name, x: centers[index], y: .09, width: 2.12, depth: 1.30, height: .53,
      color: interrupted ? eventColor : occupied ? active : "var(--ink)",
      strength: interrupted ? 25 : occupied ? 22 : 6});
  }
  models.sort((a, b) => (a.x - b.x) * sine + (a.y - b.y) * cosine);
  for (const model of models) {
    box(model.x - model.width / 2, model.x + model.width / 2,
      model.y - model.depth / 2, model.y + model.depth / 2,
      0, model.height, model.color, model.strength);
  }
  for (const model of models) {
    caption(model.name, [model.x, model.y, model.height]);
  }
  scene.replaceChildren(picture);
}

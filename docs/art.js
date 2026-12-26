// SPDX-License-Identifier: AGPL-3.0-only
// Port of GuitarArt.swift and Stage.swift: the guitar drawn on a canvas, in picture heights.
import { SPACING, TWELFTH, partOfFret, NECK } from "./engine.js";
const BAND = 0.034, UNIT = SPACING / BAND, NUT_W = 0.62, E = BAND * 2.5, START = 0.17, BRIDGE = -0.20;
const half = x => E * (1 + (NUT_W - 1) * x) + 0.016;
const X0 = -0.62, X1 = 1.42, H = 0.44, K = 900;
function part(draw) {
  const c = document.createElement("canvas"); c.width = (X1 - X0) * K; c.height = 2 * H * K;
  const g = c.getContext("2d"); g.scale(K, -K); g.translate(-X0, -H); draw(g); return c;
}
const grad = (g, stops) => { for (const [o, c] of stops) g.addColorStop(o, c); return g; };
const dotAt = (g, x, y, rx, ry, c) => { g.fillStyle = c; g.beginPath(); g.ellipse(x, y, rx, ry, 0, 0, 7); g.fill(); };
const box = (g, x, y, w, h, r, c) => { g.fillStyle = c; g.beginPath(); g.roundRect(x, y, w, h, r); g.fill(); };
const BODY = new Path2D("M.17 .10C.22 .17 .33 .15 .40 .255C.43 .32 .31 .35 .20 .325C.08 .30-.02 .235-.14 .275C-.34 .375-.54 .31-.56 .06C-.58-.19-.47-.36-.27-.36C-.14-.36-.07-.275 .04-.275C.13-.275 .20-.33 .29-.265C.36-.20 .27-.15 .21-.10Z");
const GUARD = new Path2D("M.19-.09C.25-.14 .29-.20 .24-.235C.10-.29-.06-.20-.22-.225C-.27-.19-.20-.11-.14-.10Z");
const shadow = (g, dy, blur, a) => { g.shadowOffsetY = dy; g.shadowBlur = blur; g.shadowColor = `rgba(0,0,0,${a})`; };

const body = part(g => {
  g.save(); shadow(g, 12, 34, .55); g.fillStyle = "#0d0305"; g.fill(BODY); g.restore();
  g.save(); g.clip(BODY);
  g.fillStyle = grad(g.createRadialGradient(-.1, -.02, 0, -.1, -.02, .47), [[0, "#ff9e29"], [.42, "#ed4017"], [.78, "#6b0812"], [1, "#0f0308"]]); g.fillRect(-1, -1, 2, 2);
  g.lineWidth = .004;
  for (let i = 0; i < 60; i++) { const y = -.40 + .0135 * i; g.strokeStyle = `rgba(51,5,0,${.05 + .05 * (i % 3)})`; g.beginPath(); g.moveTo(-.6, y); g.bezierCurveTo(-.25, y + .03, .1, y - .03, .45, y + .012); g.stroke(); }
  g.fillStyle = grad(g.createLinearGradient(-.2, .34, -.12, -.1), [[0, "rgba(255,255,255,.3)"], [.35, "rgba(255,255,255,.04)"], [1, "rgba(255,255,255,0)"]]); g.fillRect(-1, -1, 2, 2);
  g.strokeStyle = "#f5e8c7"; g.lineWidth = .018; g.stroke(BODY); g.restore();
  g.fillStyle = "rgba(18,18,20,.94)"; g.fill(GUARD); g.strokeStyle = "rgba(217,217,217,.7)"; g.lineWidth = .004; g.stroke(GUARD);
  for (const x of [.085, -.095]) {
    box(g, x - .034, -E - .028, .068, 2 * E + .056, .012, "#080809"); box(g, x - .026, -E - .016, .052, 2 * E + .032, .008, "#ede0bd");
    for (let i = 0; i < 6; i++) dotAt(g, x, (2.5 - i) * BAND, .006, .006, "#59595e");
  }
  box(g, BRIDGE - .045, -E - .022, .055, 2 * E + .044, .008, grad(g.createLinearGradient(BRIDGE - .045, 0, BRIDGE + .01, 0), [[0, "#8c8f99"], [.5, "#f7f7fc"], [1, "#80828c"]]));
  for (const [x, y] of [[-.20, -.265], [-.30, -.235], [-.385, -.18]]) { g.save(); shadow(g, 4, 8, .6); dotAt(g, x, y, .03, .03, "#e6d9b3"); g.restore(); dotAt(g, x, y, .019, .019, "#c7b88f"); }
});
const head = part(g => {
  const n = half(1), p = new Path2D(`M1 ${n}C1.04 ${n} 1.05 .1 1.1 .105L1.35 .075C1.41 .06 1.38-.03 1.33-.055C1.2-.1 1.07 ${-n} 1 ${-n}Z`);
  g.save(); shadow(g, 8, 20, .5); g.fillStyle = "#170508"; g.fill(p); g.restore();
  g.strokeStyle = "#f5e8c7"; g.lineWidth = .007; g.stroke(p);
  for (let i = 0; i < 6; i++) { const x = 1.075 + .048 * i, y = .118 - .0055 * i; dotAt(g, x, y + .019, .013, .017, "#cccfd6"); dotAt(g, x, y - .031, .011, .011, "#9ea1ab"); }
  g.save(); g.translate(1.20, -.035); g.scale(.001, -.001); g.fillStyle = "rgba(242,242,242,.9)"; g.font = "800 75px system-ui"; g.fillText("n4", 0, 0); g.restore();
});
const TW = TWELFTH / UNIT;
const neck = part(g => {
  const b0 = 1 - (1 - TW) * 1.4, n = half(1), fretX = f => 1 - (1 - TW) * partOfFret(f);
  const p = new Path2D(`M${b0} ${half(b0)}L1 ${n}L1 ${-n}L${b0} ${-half(b0)}Z`);
  g.fillStyle = grad(g.createLinearGradient(0, .1, 0, -.1), [[0, "#4d291a"], [.5, "#26120d"], [1, "#1a0d0a"]]); g.fill(p);
  g.save(); g.clip(p);
  for (let f = 1; f <= 20; f++) {
    const x = fretX(f), y = half(x); g.fillStyle = "#d6d6cc"; g.fillRect(x - .00325, -y, .0065, 2 * y);
    if ([3, 5, 7, 9, 12, 15, 17, 19].includes(f)) for (const y of f === 12 ? [-.032, .032] : [0]) dotAt(g, (x + fretX(f - 1)) / 2, y, .0095, .0095, "#edebdb");
  }
  g.restore(); g.fillStyle = "#f2f0e0"; g.fillRect(.994, -n, .014, 2 * n);
});

/** s = engine.state, size = picture height in pixels, glow = 6 numbers, 0...1 */
export function drawGuitar(g, s, size, glow, now, grow = 1, alpha = 1) {
  const unit = UNIT * s.scale * size, nut = s.nut * size, twelfth = TWELFTH * s.scale * size, start = START * unit;
  g.save();
  g.globalAlpha = alpha;
  g.translate(s.body[0] * size, s.body[1] * size); g.rotate(s.angle); g.scale(grow, -grow * s.side);   // y towards the low E string
  const put = (c, k, x0) => { g.save(); g.scale(1, -1); g.drawImage(c, x0 + X0 * k, -H * unit, (X1 - X0) * k, 2 * H * unit); g.restore(); };
  put(body, unit, 0); put(head, unit, nut - unit);
  g.save(); g.beginPath(); g.rect(start, -unit / 2, nut - start + unit * .012, unit); g.clip();
  const k = (nut - twelfth) / (1 - TW); put(neck, k, nut - k); g.restore();
  if (s.phase === "playing") {
    const root = Math.max(1, NECK[s.chord].root), wire = f => nut - (nut - twelfth) * partOfFret(f), w = unit * (BAND * 2.5 * NUT_W + .02);
    g.fillStyle = `rgba(255,184,64,${s.sounding === s.chord ? .42 : .19})`; g.fillRect(wire(root), -w, wire(root - 1) - wire(root), 2 * w);
  }
  for (let i = 0; i < 6; i++) {
    const y0 = (2.5 - i) * BAND * unit, y1 = y0 * NUT_W, x0 = BRIDGE * unit, a = glow[i], b = Math.min(1, a * 1.6);
    g.beginPath(); g.moveTo(x0, y0); g.quadraticCurveTo((x0 + nut) / 2, (y0 + y1) / 2 + 2 * a * unit * .018 * Math.sin(now * 95 + i), nut, y1);
    g.lineWidth = Math.max(1, unit * (.0085 - .0009 * i)); g.lineCap = "round";
    g.strokeStyle = `rgb(${219 + 36 * b},219,${214 - 128 * b})`; g.shadowColor = "#ffbf4d"; g.shadowBlur = b > .02 ? b * unit * .03 : 0; g.stroke();
  }
  g.restore();
}

// SPDX-License-Identifier: AGPL-3.0-only
// Port of Sources/StudioCore/GuitarEngine.swift and Player.swift. Keep both in step.
// Left out: the motion meter that follows a blurred hand between detections.
// Points are [x, y] in picture heights, x right, y down, picture mirrored.
const add = (a, b) => [a[0] + b[0], a[1] + b[1]], sub = (a, b) => [a[0] - b[0], a[1] - b[1]], mul = (a, k) => [a[0] * k, a[1] * k];
const dot = (a, b) => a[0] * b[0] + a[1] * b[1], len = a => Math.hypot(a[0], a[1]);
const ease = (dt, tau) => 1 - Math.exp(-dt / tau), clamp = (v, a, b) => Math.min(b, Math.max(a, v));
const beyond = (v, l) => v > l ? v - l : v < -l ? v + l : 0;
const GOOD = 0.25;
const ok = (h, i) => h.c[i] > GOOD, count = h => h.c.reduce((n, c) => n + (c > GOOD ? 1 : 0), 0);
function center(h) {
  let s = [0, 0], w = 0;
  for (let i = 0; i < 21; i++) if (ok(h, i)) { s = add(s, mul(h.p[i], h.c[i])); w += h.c[i]; }
  return w > 0 ? mul(s, 1 / w) : h.p[9];
}

export const NECK = ["E", "F", "F♯", "G", "G♯", "A", "A♯", "B", "C", "C♯", "D", "D♯", "E"].map((n, root) => {
  const minor = [1, 0, 1, 0, 1, 0, 0, 1, 0, 1, 0, 1, 1][root] === 1, high = root === 12 ? "′" : "";
  return { name: n + (minor ? "m" : "") + high, power: n + "5" + high, root, minor };
});
export const frets = (c, drive) => (drive ? [0, 2, 2, 4, 0, 0] : c.minor ? [0, 2, 2, 0, 0, 0] : [0, 2, 2, 1, 0, 0]).map(f => f + c.root);
export const SPACING = 0.020, TWELFTH = 0.17;
export const partOfFret = f => 2 * (1 - Math.pow(2, -f / 12));
const stringAt = i => (i - 2.5) * SPACING;
const chordAtFret = u => u < 0.15 ? 0 : Math.min(NECK.length - 1, Math.ceil(u));

const closeDist = 0.045, touchDist = 0.10, partDist = 0.15, openDist = 0.24, touchHold = 0.10, closeHold = 0.30;
const edge = 0.004, minSpeed = 0.02, gap = 0.25, snapDist = 0.014, snapTime = 0.11, snapSure = 0.6;
const looseAngle = 0.17, looseAcross = 0.012, looseAlong = 0.12, slack = 0.012, restFret = 2.5, liftOn = 0.12, liftOff = 0.05;
const looseScale = 0.10, looseFace = 0.06;

export class GuitarEngine {
  constructor(faceHeight = 0.193, nearer = 1.3) {
    Object.assign(this, {
      faceHeight, nearer, scale: 1, body: [0, 0], angle: 0, nut: 0.6, side: 1, spark: [0, 0], chord: 0, fingerDown: true,
      phaseT: 0, farT: 0, lastSeenT: 0, neckP: [0, 0], strumP: [0, 0], neckT: 0, strumT: 0, pluckedT: 0, pickT: 0, thumb: [], lift: null, liftRest: 0,
      openNut: 0.6, chordAt: [0, 0], neckRest: 0, strumRest: [0, 0], tipP: [0, 0], tipOffset: null,
      offsets: Array.from({ length: 21 }, () => [0, 0]), passed: Array(6).fill(null), faces: [], face: null, faceRest: null, resizing: false, following: false,
    });
    this.reset();
  }
  reset() { Object.assign(this, { phase: "idle", growth: 0, closeT: null, lastT: null, pick: null, learned: false, lastTips: null }); }
  get along() { return [Math.cos(this.angle), Math.sin(this.angle)]; }
  get across() { return [-Math.sin(this.angle) * this.side, Math.cos(this.angle) * this.side]; }
  get sounding() { return this.fingerDown ? this.chord : this.chord === 0 ? 3 : Math.max(0, this.chord - 2); }
  /** What to draw, in picture heights. */
  get state() {
    const k = this.scale;
    return { phase: this.phase, body: mul(this.body, k), angle: this.angle, nut: this.nut * k, side: this.side, growth: this.growth, spark: mul(this.spark, k), chord: this.chord, sounding: this.sounding, scale: k };
  }

  /** hands: [{p: 21 points, c: 21 confidences}], face: {at, height} or null, t in seconds. */
  process(all, face, t) {
    const dt = clamp(t - (this.lastT ?? t - 0.033), 0.001, 0.2);
    this.lastT = t;
    this.adapt(face, t, dt);
    const k = 1 / this.scale;
    const hands = all.filter(h => count(h) >= 4).map(h => ({ p: h.p.map(p => mul(p, k)), c: h.c }));
    if (hands.length) this.lastSeenT = t;
    const tips = hands.length === 2 ? tipDistance(hands[0], hands[1]) : null;
    if (this.phase === "idle") {
      if (this.holdToOpen && hands.length === 2 && this.held(hands, t)) return this.begin(t);
      if (tips && tips.d < touchDist) { this.spark = tips.at; this.phase = "touching"; this.phaseT = this.farT = t; }
      return [];
    }
    if (this.phase === "closed") { if (hands.length < 2 || (tips?.d ?? 1) > 0.3) this.phase = "idle"; return []; }
    return this.phase === "playing" ? this.play(hands, tips, t, dt) : this.open(hands, tips, t);
  }

  adapt(seen, t, dt) {
    if (seen && seen.height > 0.04) {
      this.faces = [...this.faces.slice(-8), seen];
      const middle = (n, v) => { const s = this.faces.slice(-n).map(v).sort((a, b) => a - b); return s[s.length >> 1]; };
      this.face = { at: [middle(5, f => f.at[0]), middle(5, f => f.at[1])], height: middle(9, f => f.height) };
    }
    const f = this.face;
    if (!f) return;
    const fits = clamp(Math.pow(f.height / this.faceHeight, this.nearer), 0.6, 1.8);
    if (this.phase === "idle" || this.phase === "closed") { this.resize(fits); this.faceRest = null; return; }
    if (this.phase !== "playing") return;
    if (t - this.phaseT < 0.7) { this.resize(fits); this.faceRest = f.at; this.resizing = this.following = false; return; }
    const off = Math.log(fits / this.scale);
    if (Math.abs(off) > looseScale) this.resizing = true; else if (Math.abs(off) < 0.02) this.resizing = false;
    if (this.resizing) this.resize(this.scale * Math.exp(off * ease(dt, 0.5)));
    const rest = this.faceRest ?? f.at, d = sub(f.at, rest), l = len(d);
    if (l > looseFace) this.following = true; else if (l < 0.01) this.following = false;
    this.faceRest = add(rest, mul(d, ease(dt, 6)));
    if (!this.following) return;
    const way = mul(d, 1 / Math.max(l, 0.001)), hand = dot(mul(sub(this.strumRest, this.body), this.scale), way);
    if (t - this.strumT >= gap || hand <= 0.4 * l) return;
    const step = mul(way, Math.min(hand, l) * ease(dt, 0.25));
    this.body = add(this.body, mul(step, 1 / this.scale)); this.faceRest = add(rest, step);
  }
  resize(to) {
    const k = this.scale / to;
    if (k === 1) return;
    this.scale = to;
    for (const v of ["body", "neckP", "strumP", "spark", "tipP", "chordAt", "strumRest", "pick", "tipOffset"]) if (this[v]) this[v] = mul(this[v], k);
    if (this.lastTips) this.lastTips = this.lastTips.map(p => mul(p, k));
    this.offsets = this.offsets.map(o => mul(o, k));
    this.thumb = [];
  }

  open(hands, tips, t) {
    const out = [];
    if (tips) {
      this.lastTips = [center(hands[0]), center(hands[1])];
      this.farT = t;
      if (tips.d < touchDist) {
        if (this.phase === "opening") { this.phase = "touching"; this.phaseT = t; this.growth = 0; }
        this.spark = tips.at;
        if (t - this.phaseT >= touchHold && this.growth === 0) { this.growth = 0.001; out.push({ type: "spark" }); }
        return out;
      }
      if (tips.d > partDist) { if (!(this.growth > 0)) { this.phase = "idle"; return []; } this.phase = "opening"; }
      if (this.phase === "opening") {
        this.growth = Math.min(1, Math.max(0.05, (tips.d - touchDist) / (openDist - touchDist)));
        this.place(...this.lastTips);
        if (tips.d >= openDist) return out.concat(this.begin(t));
      }
      return out;
    }
    if (this.phase === "opening" && this.growth > 0.45 && t - this.farT > 0.08) return out.concat(this.begin(t));
    if (t - this.farT > 0.5) { this.phase = "idle"; this.growth = 0; }
    return out;
  }
  /** Browser only: its hand tracker can miss touching hands, so two hands held like a guitar for 1.5 s also open it. */
  held(hands, t) {
    const c = hands.map(center), apart = len(sub(c[0], c[1])), was = this.heldAt;
    if (apart < 0.35 || Math.abs(c[0][1] - c[1][1]) > 0.9 * apart || (was && Math.min(len(sub(c[0], was.c[0])) + len(sub(c[1], was.c[1])), len(sub(c[0], was.c[1])) + len(sub(c[1], was.c[0]))) > 0.12)) { this.heldAt = null; return false; }
    if (!was) { this.heldAt = { c, t }; return false; }
    if (t - was.t < 1.5) return false;
    this.lastTips = c; this.heldAt = null; return true;
  }
  place(a, b) {
    [this.neckP, this.strumP] = a[1] < b[1] ? [a, b] : [b, a];
    this.body = this.strumP;
    const v = sub(this.neckP, this.strumP);
    this.angle = Math.atan2(v[1], v[0]);
    this.side = Math.cos(this.angle) >= 0 ? 1 : -1;
    this.nut = Math.max(0.42, len(v));
  }
  begin(t) {
    if (this.lastTips) this.place(...this.lastTips);
    Object.assign(this, { phase: "playing", phaseT: t, growth: 1, neckT: t, strumT: t, closeT: null, chord: chordAtFret(restFret), fingerDown: true, pick: null, learned: false, tipOffset: null, tipP: this.neckP, lift: null, thumb: [], passed: Array(6).fill(null) });
    return [{ type: "appear" }];
  }

  play(hands, tips, t, dt) {
    let out = [];
    if (tips && tips.d < touchDist && t - this.phaseT > 1) {
      this.closeT ??= t;
      if (t - this.closeT >= closeHold && tips.d < closeDist) { this.reset(); this.phase = "closed"; return [{ type: "vanish" }]; }
    } else this.closeT = null;
    if (t - this.lastSeenT > 12) { this.reset(); return [{ type: "vanish" }]; }
    let neck = null, strum = null;
    if (hands.length === 2) {
      const a = center(hands[0]), b = center(hands[1]);
      const straight = len(sub(a, this.neckP)) + len(sub(b, this.strumP)), crossed = len(sub(b, this.neckP)) + len(sub(a, this.strumP));
      [neck, strum] = straight <= crossed ? hands : [hands[1], hands[0]];
    } else if (hands.length) {
      const c = center(hands[0]);
      if (len(sub(c, this.neckP)) <= len(sub(c, this.strumP))) neck = hands[0]; else strum = hands[0];
    }
    const settling = t - this.phaseT < 0.7;
    if (neck && count(neck) >= 10) {
      this.neckT = t;
      const c = center(neck), v = sub(c, this.body);
      if (len(v) > 0.15) {
        let d = Math.atan2(v[1], v[0]) - this.angle;
        while (d > Math.PI) d -= 2 * Math.PI;
        while (d < -Math.PI) d += 2 * Math.PI;
        if (settling) { this.angle += d * ease(dt, 0.05); this.neckRest = 0; } else {
          this.neckRest += (d - this.neckRest) * ease(dt, 0.5);
          const pull = beyond(this.neckRest, looseAngle) * ease(dt, 0.4);
          this.angle += pull; this.neckRest -= pull;
        }
        this.neckP = c;
        const before = this.tipP, tip = this.fingertips(neck);
        this.tipP = settling ? tip : add(before, mul(sub(tip, before), ease(dt, 0.025)));
        const reach = dot(sub(this.tipP, this.body), this.along);
        if (settling) {
          const part = partOfFret(restFret);
          this.nut = clamp((reach - part * TWELFTH) / (1 - part), 0.42, 1.1); this.openNut = this.nut; this.chordAt = this.tipP;
        } else {
          if (len(sub(this.tipP, before)) / dt > 0.2) this.nut += (this.openNut - this.nut) * ease(dt, 2);
          out = out.concat(this.fret(reach));
        }
      }
      out = out.concat(this.finger(neck, dt, settling));
    }
    if (strum) {
      const p = this.pickPoint(strum);
      this.strumP = center(strum);
      this.strumT = t;
      if (settling) { this.body = add(this.body, mul(sub(p, this.body), ease(dt, 0.10))); this.strumRest = this.body; } else {
        const hit = this.strings(p, t, dt);
        if (hit.length) this.pluckedT = t;
        out = out.concat(hit, this.snap(strum, t));
      }
      this.pick = p; this.pickT = t;
    } else if (t - this.strumT > gap) this.pick = null;
    return out;
  }
  pickPoint(h) {
    if (ok(h, 4) && ok(h, 8) && count(h) >= 14) {
      const p = mul(add(h.p[4], h.p[8]), 0.5), k = this.learned ? 0.15 : 1;
      for (let i = 0; i < 21; i++) if (ok(h, i)) this.offsets[i] = add(this.offsets[i], mul(sub(sub(p, h.p[i]), this.offsets[i]), k));
      this.learned = true;
    }
    if (!this.learned) return center(h);
    let s = [0, 0], w = 0;
    for (let i = 0; i < 21; i++) if (ok(h, i)) { s = add(s, mul(add(h.p[i], this.offsets[i]), h.c[i])); w += h.c[i]; }
    return mul(s, 1 / w);
  }
  strings(p, t, dt) {
    const out = [], s = dot(sub(p, this.body), this.across), x = dot(sub(p, this.body), this.along);
    if (this.pick && t - this.pickT <= gap) {
      const s0 = dot(sub(this.pick, this.body), this.across), took = Math.max(t - this.pickT, 0.001), speed = Math.abs(s - s0) / took;
      for (let i = 0; i < 6; i++) {
        const k = stringAt(i), now = s > k + edge ? true : s < k - edge ? false : null;
        if (now === null) continue;
        if (this.passed[i] !== null && this.passed[i] !== now && speed > minSpeed && Math.abs(x) < 0.3)
          out.push({ type: "pluck", string: i, velocity: Math.min(1, 0.35 + 0.65 * Math.sqrt(speed / 2)), delay: clamp((k - s0) / (s - s0), 0, 1) * Math.min(took, 0.030) });
        this.passed[i] = now;
      }
    } else for (let i = 0; i < 6; i++) this.passed[i] = s > stringAt(i);
    this.strumRest = add(this.strumRest, mul(sub(p, this.strumRest), ease(dt, 0.8)));
    const k = ease(dt, 0.4), off = sub(this.strumRest, this.body);
    const move = add(mul(this.across, beyond(dot(off, this.across), looseAcross) * k), mul(this.along, beyond(dot(off, this.along), looseAlong) * k));
    const before = dot(sub(this.tipP, this.body), this.along);
    this.body = add(this.body, move);
    this.nut = clamp(this.nut + dot(sub(this.tipP, this.body), this.along) - before, 0.36, 1.2);
    return out;
  }
  snap(h, t) {
    const d = sub(h.p[4], this.body), s = dot(d, this.across);
    if (h.c[4] < snapSure || !ok(h, 5) || !ok(h, 9) || Math.abs(dot(d, this.along)) >= 0.3) return [];
    const palm = dot(sub(mul(add(h.p[5], h.p[9]), 0.5), this.body), this.across);
    this.thumb = this.thumb.filter(q => t - q.t <= snapTime).concat({ t, s, palm });
    const from = this.thumb.reduce((a, b) => b.s < a.s ? b : a), went = s - from.s;
    if (went <= snapDist || palm - from.palm >= 0.6 * went || t - this.pluckedT <= 0.09 || Math.abs(s) >= 0.065) return [];
    this.pluckedT = t; this.thumb = [{ t, s, palm }];
    const string = clamp(Math.round(s / SPACING + 2.5), 0, 5);
    return [{ type: "pluck", string, velocity: Math.min(1, 0.35 + went / Math.max(0.016, t - from.t) / 1.5), delay: 0 }];
  }
  fingertips(h) {
    const a = this.along, tips = [8, 12, 16, 20].filter(i => ok(h, i)).map(i => h.p[i]).sort((p, q) => dot(p, a) - dot(q, a)), c = center(h);
    if (tips.length < 3) return add(c, this.tipOffset ?? [0, 0]);
    const p = mul(add(tips[(tips.length - 1) >> 1], tips[tips.length >> 1]), 0.5), o = sub(p, c);
    this.tipOffset = this.tipOffset ? add(this.tipOffset, mul(sub(o, this.tipOffset), 0.15)) : o;
    return p;
  }
  fretNumber(reach) { return -12 * Math.log2(1 - clamp((this.nut - reach) / (this.nut - TWELFTH), 0, 1.8) / 2); }
  fret(reach) {
    const n = chordAtFret(this.fretNumber(reach));
    if (n === this.chord || len(sub(this.tipP, this.chordAt)) <= slack * 1.5 || chordAtFret(this.fretNumber(reach + (n > this.chord ? slack : -slack))) === this.chord) return [];
    this.chord = n; this.chordAt = this.tipP;
    return [{ type: "chord", chord: n }];
  }
  finger(h, dt, settling) {
    if (![0, 5, 9, 12, 13, 16, 17].every(i => ok(h, i)) || h.c[8] <= 0.4 || Math.abs(dot(sub(this.tipP, this.body), this.across)) >= 0.15) return [];
    const far = (a, b) => len(sub(h.p[a], h.p[b])), palm = Math.max(0.01, far(0, 9), far(5, 17) * 1.3);
    const now = (far(5, 8) - (far(9, 12) + far(13, 16)) / 2) / palm;
    if (this.lift === null) { this.lift = this.liftRest = now; return []; }
    this.lift += (now - this.lift) * ease(dt, 0.015);
    this.liftRest += (this.lift - this.liftRest) * ease(dt, settling ? 0.15 : this.fingerDown ? 0.5 : 1.5);
    if (settling) return [];
    const down = this.lift - this.liftRest < (this.fingerDown ? liftOn : liftOff);
    if (down === this.fingerDown) return [];
    this.fingerDown = down;
    return [{ type: "finger", down }];
  }
}
function tipDistance(a, b) {
  let best = null;
  for (const i of [4, 8, 12]) if (ok(a, i)) for (const j of [4, 8, 12]) if (ok(b, j)) {
    const d = len(sub(a.p[i], b.p[j]));
    if (d < (best?.d ?? 9)) best = { d, at: mul(add(a.p[i], b.p[j]), 0.5) };
  }
  return best;
}

/** Guitar events to synth commands. `send` gets {kind, string, a, b}. */
export class Player {
  constructor(send) { this.send = send; this.drive = true; this.sounding = -1; }
  press(chord) { this.sounding = chord; frets(NECK[chord], this.drive).forEach((f, i) => this.send({ kind: "fret", string: i, a: f })); }
  setDrive(on) { this.drive = on; this.send({ kind: "drive", a: on ? 1 : 0 }); if (this.sounding >= 0) this.press(this.sounding); }
  handle(events, engine) {
    const pluck = (string, a, b = 0) => this.send({ kind: "pluck", string, a, b });
    for (const e of events) {
      if (e.type === "appear") { this.press(engine.sounding); for (let i = 0; i < 6; i++) pluck(i, 0.45, 0.05 * i); }
      else if (e.type === "vanish") this.send({ kind: "mute" });
      else if (e.type === "chord") { this.press(engine.sounding); for (let i = 0; i < (this.drive ? 3 : 6); i++) this.send({ kind: "hammer", string: i, a: 0.5, b: 0.006 * i }); }
      else if (e.type === "finger") { this.press(engine.sounding); for (let i = 0; i < 3; i++) pluck(i + (this.drive ? 0 : 3), e.down ? 0.45 : 0.32); }
      else if (e.type === "pluck") pluck(e.string, e.velocity, e.delay);
    }
  }
}

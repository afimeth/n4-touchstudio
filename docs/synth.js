// SPDX-License-Identifier: AGPL-3.0-only
// Port of Sources/StudioCore/Synth.swift as an AudioWorklet: six plucked strings, amp, speaker, echo, room.
const TUNING = [40, 45, 50, 55, 59, 64], LINE = 4096, M = LINE - 1;
const lowpass = (f, q, sr) => { const w = 2 * Math.PI * f / sr, al = Math.sin(w) / (2 * q), c = Math.cos(w), a = 1 + al; return biquad((1 - c) / 2 / a, (1 - c) / a, (1 - c) / 2 / a, -2 * c / a, (1 - al) / a); };
const peak = (f, q, db, sr) => { const g = 10 ** (db / 40), w = 2 * Math.PI * f / sr, al = Math.sin(w) / (2 * q), c = Math.cos(w), a = 1 + al / g; return biquad((1 + al * g) / a, -2 * c / a, (1 - al * g) / a, -2 * c / a, (1 - al / g) / a); };
function biquad(b0, b1, b2, a1, a2) { let z1 = 0, z2 = 0; return x => { const y = b0 * x + z1; z1 = b1 * x - a1 * y + z2; z2 = b2 * x - a2 * y; return y; }; }

export class Synth {
  constructor(sr) {
    this.sr = sr; this.drive = 1; this.driveTo = 1; this.seed = 0x1234567;
    this.hpX = this.hpY = this.lastIn = this.dcX = this.dcY = this.echoLP = 0; this.echoI = 0;
    this.s = TUNING.map(() => ({ buf: new Float32Array(LINE), w: 0, delay: 400, target: 400, damp: 0.996, prev: 0, noise: 0, wait: -1, burst: 0, level: 0, env: 0, soft: false }));
    this.echo = new Float32Array(Math.floor(sr * 0.36));
    this.comb = [0.0297, 0.0371, 0.0411, 0.0437].map(t => ({ b: new Float32Array(Math.floor(sr * t)), i: 0 }));
    this.cab = [lowpass(4600, 0.75, sr), lowpass(5200, 0.6, sr), peak(2300, 0.9, 4, sr)];
    this.s.forEach((v, i) => this.pitch(v, TUNING[i], true));
  }
  fade(f) { return 0.001 ** (1 / (f * (5.5 - 2.2 * Math.min(1, f / 660)))); }
  pitch(v, midi, now) { const f = 440 * 2 ** ((midi - 69) / 12); v.target = this.sr / f - 0.22; if (now) v.delay = v.target; v.damp = this.fade(f); }
  command({ kind, string, a = 0, b = 0 }) {
    const v = this.s[string];
    if (kind === "pluck" || (kind === "hammer" && v.wait < 0)) { v.wait = Math.floor(b * this.sr); v.level = a; v.soft = kind === "hammer"; }
    else if (kind === "fret") this.pitch(v, TUNING[string] + a, false);
    else if (kind === "drive") this.driveTo = a;
    else if (kind === "mute") for (const v of this.s) { v.damp = 0.90; v.wait = -1; v.burst = 0; }
  }
  strings() {
    let sum = 0;
    for (const v of this.s) {
      const buf = v.buf;
      if (v.wait >= 0) {
        if (v.wait === 0) {
          v.burst = Math.floor(v.target); v.damp = this.fade(this.sr / (v.target + 0.22));
          if (v.soft) v.level *= Math.max(0.15, 1 - v.env / 0.12); else for (let i = 0; i < LINE; i++) buf[i] *= 0.35;
        }
        v.wait--;
      }
      v.delay += (v.target - v.delay) * 0.0012;
      let r = v.w - v.delay; if (r < 0) r += LINE;
      const i = Math.floor(r), fr = r - i, y0 = buf[(i + M) & M], y1 = buf[i & M], y2 = buf[(i + 1) & M], y3 = buf[(i + 2) & M];
      const x = (((0.5 * (y3 - y0) + 1.5 * (y1 - y2)) * fr + y0 - 2.5 * y1 + 2 * y2 - 0.5 * y3) * fr + 0.5 * (y2 - y0)) * fr + y1;
      let y = v.damp * (0.78 * x + 0.22 * v.prev);
      v.prev = x;
      if (v.burst > 0) {
        this.seed = (Math.imul(this.seed, 1664525) + 1013904223) | 0;
        v.noise += (this.seed / 2147483648 - v.noise) * (0.25 + 0.6 * v.level);
        y += v.noise * v.level * 0.6; v.burst--;
      }
      v.env = Math.max(Math.abs(y), v.env * 0.9995);
      buf[v.w] = y; v.w = (v.w + 1) & M; sum += y;
    }
    return sum;
  }
  amp(x) {
    this.drive += (this.driveTo - this.drive) * 0.0005;
    const hp = x - this.hpX + 0.985 * this.hpY, gain = 1.6 + 26 * this.drive;
    this.hpX = x; this.hpY = hp;
    let acc = 0;
    for (let k = 1; k <= 4; k++) acc += Math.tanh((this.lastIn + (hp - this.lastIn) * k * 0.25) * gain + 0.18) - 0.178;
    this.lastIn = hp;
    const y = acc * 0.25 * (0.85 - 0.45 * this.drive), dc = y - this.dcX + 0.998 * this.dcY;
    this.dcX = y; this.dcY = dc;
    return this.cab[2](this.cab[1](this.cab[0](dc)));
  }
  render(L, R) {
    for (let i = 0; i < L.length; i++) {
      const dry = this.amp(this.strings()), e = this.echo[this.echoI];
      this.echoLP += (e - this.echoLP) * 0.4;
      this.echo[this.echoI] = dry + this.echoLP * 0.33; this.echoI = (this.echoI + 1) % this.echo.length;
      let l = 0, r = 0;
      for (let k = 0; k < 4; k++) { const c = this.comb[k], o = c.b[c.i]; c.b[c.i] = dry * 0.25 + o * 0.74; c.i = (c.i + 1) % c.b.length; if (k & 1) r += o; else l += o; }
      L[i] = Math.tanh(0.75 * (dry + 0.16 * e + 0.28 * l)); R[i] = Math.tanh(0.75 * (dry + 0.24 * e + 0.28 * r));
    }
  }
}
if (typeof AudioWorkletProcessor !== "undefined") registerProcessor("n4-guitar", class extends AudioWorkletProcessor {
  constructor() { super(); this.synth = new Synth(sampleRate); this.port.onmessage = e => this.synth.command(e.data); }
  process(_, [out]) { this.synth.render(out[0], out[1] ?? new Float32Array(out[0].length)); return true; }
});

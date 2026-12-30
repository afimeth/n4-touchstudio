// SPDX-License-Identifier: AGPL-3.0-only
import { GuitarEngine, Player, NECK, TWELFTH, partOfFret } from "./engine.js";
import { drawGuitar } from "./art.js";
const MP = "https://cdn.jsdelivr.net/npm/@mediapipe/tasks-vision@0.10.21", MODELS = "https://storage.googleapis.com/mediapipe-models";
const $ = id => document.getElementById(id), canvas = $("stage"), g = canvas.getContext("2d"), video = document.createElement("video");
video.playsInline = video.muted = true;
const TR = {
  title: "Hava gitarı, ama ses çıkıyor", lead: "Parmak uçlarını birleştir, ellerini çapraz aç: arada bir elektro gitar belirir. Bir elinle perdeye bas, diğeriyle tellere vur.",
  camera: "Kamerayı aç ve çal", self: "Kamerasız izle", local: "Görüntü tarayıcından çıkmaz: her şey bu sayfada hesaplanır.",
  loading: "El takibi yükleniyor…", hint: "Parmak uçlarını birleştir, ellerini çapraz aç. Ya da gitar tutar gibi dur", drive: "Distortion", clean: "Temiz ton", stop: "Durdur", source: "Kaynak kod",
  nocam: "Kamera açılamadı", nomodel: "El takibi yüklenemedi", demo: "Bu eller hesaplanmış, gitarı çalan motor gerçek",
  tell: "Mac uygulaması çıkınca haber ver", email: "E-posta adresin", send: "Haber ver", promise: "Uygulama çıkınca tek bir e-posta, başka bir şey yok. Sonra adresin silinir.",
  told: "Tamam, çıkınca haber vereceğim.", badmail: "Bu e-posta adresi doğru görünmüyor.", slow: "Çok fazla deneme oldu, bir dakika sonra yeniden dene.", unsent: "Kaydedilemedi, biraz sonra yeniden dene.",
};
const EN = {
  title: "Air guitar that makes sound", lead: "Touch your fingertips together and pull your hands apart: an electric guitar appears between them. Press a fret with one hand, hit the strings with the other.",
  camera: "Turn on the camera and play", self: "Watch it without a camera", local: "The picture never leaves your browser: everything is computed on this page.",
  loading: "Loading the hand tracker…", hint: "Touch your fingertips together and pull your hands apart, or hold still like holding a guitar", drive: "Distortion", clean: "Clean", stop: "Stop", source: "Source code",
  nocam: "Could not open the camera", nomodel: "Could not load the hand tracker", demo: "These hands are computed, the engine playing the guitar is the real one",
  tell: "Tell me when the Mac app is out", email: "Your e-mail address", send: "Tell me", promise: "One e-mail when the app is out, nothing else. Then your address is deleted.",
  told: "Done, I will tell you when it is out.", badmail: "This e-mail address does not look right.", slow: "Too many tries, please wait a minute.", unsent: "Could not save it, please try again in a moment.",
};
let words = (navigator.language || "en").startsWith("tr") ? TR : EN;
function speak() { document.documentElement.lang = words === TR ? "tr" : "en"; document.querySelectorAll("[data-t]").forEach(e => e.textContent = words[e.dataset.t]); document.querySelectorAll("[data-l]").forEach(e => e.placeholder = e.ariaLabel = words[e.dataset.l]); if (told) $("told").textContent = words[told]; $("lang").textContent = words === TR ? "English" : "Türkçe"; $("drive").textContent = words[player.drive ? "drive" : "clean"]; }

let told = "", audio, node;
const player = new Player(c => node?.port.postMessage(c));
let engine, glow = Array(6).fill(0), pops = [], appearT = -9, vanishT = -9, last = null, run = 0, hint = "";
async function sound() {
  if (!audio) { audio = new AudioContext({ latencyHint: "interactive" }); await audio.audioWorklet.addModule("synth.js"); node = new AudioWorkletNode(audio, "n4-guitar", { outputChannelCount: [2] }); node.connect(audio.destination); }
  await audio.resume(); player.setDrive(player.drive);
}
function step(hands, face, t) {
  const events = engine.process(hands, face, t);
  player.handle(events, engine);
  for (const e of events) {
    if (e.type === "appear") { appearT = t; if (hint === words.hint) hint = ""; } else if (e.type === "vanish") { vanishT = t; hint = words.hint; pops = []; }
    else if (e.type === "pluck") pops.push([t + e.delay, e.string, e.velocity]);
    else if (e.type === "chord" || e.type === "finger") for (let i = 0; i < 3; i++) { const k = player.drive ? i : i + 3; glow[k] = Math.max(glow[k], .45); }
  }
}
const FINGERS = [[1, 2, 3, 4], [5, 6, 7, 8], [9, 10, 11, 12], [13, 14, 15, 16], [17, 18, 19, 20]], PALM = [0, 1, 5, 9, 13, 17];
const cut = document.createElement("canvas"), cg = cut.getContext("2d");
function handShape(c, hands, H, fill) {
  c.fillStyle = c.strokeStyle = fill; c.lineCap = c.lineJoin = "round";
  for (const h of hands) {
    c.lineWidth = Math.max(.016, Math.hypot(h.p[5][0] - h.p[17][0], h.p[5][1] - h.p[17][1]) * .29) * H;
    const path = ids => { c.beginPath(); ids.forEach((i, n) => c[n ? "lineTo" : "moveTo"](h.p[i][0] * H, h.p[i][1] * H)); };
    for (const f of FINGERS) { path(f); c.stroke(); }
    path(PALM); c.closePath(); c.fill(); c.stroke();
  }
}
function paint(hands, t, live) {
  const W = canvas.width, H = canvas.height, s = engine.state;
  const picture = c => { c.save(); c.scale(-1, 1); c.drawImage(video, -W, 0, W, H); c.restore(); };
  if (live) picture(g); else { const b = g.createRadialGradient(W / 2, H * .35, 0, W / 2, H / 2, W * .7); b.addColorStop(0, "#2b2430"); b.addColorStop(1, "#0c0a0f"); g.fillStyle = b; g.fillRect(0, 0, W, H); }
  pops = pops.filter(([at, i, v]) => at > t + .02 || (glow[i] = v, false));
  const on = s.phase === "playing" || (s.phase === "opening" && s.growth > 0), gone = Math.min(1, Math.max(0, (t - vanishT) / .25));
  if (on) last = s;
  if (on || (gone < 1 && last)) {
    drawGuitar(g, on ? s : last, H, glow, t, on ? s.growth : 1 - gone, on ? Math.min(1, .3 + s.growth) : 1 - gone);
    if (live) { cut.width = W; cut.height = H; handShape(cg, hands, H, "#fff"); cg.globalCompositeOperation = "source-in"; picture(cg); g.drawImage(cut, 0, 0); }
  }
  if (!live) { for (const h of hands) { cut.width = W; cut.height = H; handShape(cg, [h], H, "#d9a98a"); g.save(); g.shadowColor = "#000"; g.shadowBlur = H * .02; g.drawImage(cut, 0, 0); g.restore(); } }
  glow = glow.map(v => v * .9);
  const flash = Math.max(0, 1 - (t - appearT) / .45), touch = (s.phase === "touching" || s.phase === "opening") && s.growth > 0;
  if (touch || flash > 0) {
    const at = touch ? s.spark : s.body, r = H * (touch ? .10 + .02 * Math.sin(t * 25) : .15 + .5 * (1 - flash)), b = g.createRadialGradient(at[0] * H, at[1] * H, 0, at[0] * H, at[1] * H, r);
    b.addColorStop(0, "#ffffe6"); b.addColorStop(.5, "rgba(255,153,51,.7)"); b.addColorStop(1, "rgba(255,77,26,0)");
    g.globalAlpha = touch ? .95 : flash * .8; g.fillStyle = b; g.fillRect(at[0] * H - r, at[1] * H - r, 2 * r, 2 * r); g.globalAlpha = 1;
  }
  const n = NECK[s.sounding]; $("chord").textContent = s.phase === "playing" ? (player.drive ? n.power : n.name) : ""; $("hint").textContent = hint;
}

/** Computed hands for a look without a camera. They go through the same engine. */
function robot(t) {
  const lerp = (a, b, k) => a + (b - a) * Math.min(1, Math.max(0, k)), e = engine;
  const shape = (tip, dir, spread, s) => {   // tip = between thumb and index, dir = from the fingertips to the wrist
    const n = [-dir[1], dir[0]], at = (a, b) => [tip[0] + (dir[0] * a + n[0] * b) * s, tip[1] + (dir[1] * a + n[1] * b) * s], p = [];
    p[0] = at(.19, 0); [[1, .15, -.05], [2, .10, -.06], [3, .05, -.045], [4, 0, -.012]].forEach(([i, a, b]) => p[i] = at(a, b));
    [0, 1, 2, 3].forEach(f => { const b = .012 + f * .028 * spread, k = [0, -.012, -.006, .012][f]; [[0, .085], [1, .05], [2, .022], [3, 0]].forEach(([j, a]) => p[5 + f * 4 + j] = at(a + k * (3 - j) / -3 + (j ? k : 0), b * (j ? 1 : .9))); });
    return { p, c: Array(21).fill(.9) };
  };
  const mid = [canvas.width / canvas.height / 2, .56], up = [.86, -.36], dn = [-.86, .36];
  if (e.phase !== "playing" || t < 2.1) {
    const k = lerp(0, 1, (t - .8) / .6), far = lerp(.16, 0, t / .6) + .30 * k * k * (3 - 2 * k) + .012;
    return [shape([mid[0] + up[0] * far, mid[1] + up[1] * far], [.55, .83], 1, 1), shape([mid[0] + dn[0] * far, mid[1] + dn[1] * far], [-.6, .8], 1, 1)];
  }
  const RIFF = [3, 3, 6, 6, 8, 8, 5, 5, 3, 3, 1, 1, 3, 5, 3, 3], beat = (t - 2.1) / .42, i = Math.floor(beat), f = beat - i, a = RIFF[i % 16], b = RIFF[(i + 1) % 16];
  const al = e.along, ac = e.across, S = e.scale, fret = lerp(a, b, (f - .72) / .2) - .5, reach = e.nut - (e.nut - TWELFTH) * partOfFret(fret);
  const swing = Math.cos(Math.PI * (i + (f < .3 ? 0 : (f - .3) / .7))) * .07;
  const P = (x, y) => [(e.body[0] + al[0] * x + ac[0] * y) * S, (e.body[1] + al[1] * x + ac[1] * y) * S];
  return [shape(P(reach - .03, .012), [.35, .94], 1, 1), shape(P(0, swing), [-.62, .78], 1, 1)];
}

function size(w, h) { canvas.height = Math.min(960, h); canvas.width = Math.round(canvas.height * w / h); }
function begin() { run++; engine = new GuitarEngine(0.187, 1.3); engine.holdToOpen = true; glow.fill(0); pops = []; appearT = vanishT = -9; last = null; document.body.classList.add("on"); return run; }
function stop() { run++; node?.port.postMessage({ kind: "mute" }); video.srcObject?.getTracks().forEach(t => t.stop()); video.srcObject = null; document.body.classList.remove("on"); $("chord").textContent = $("hint").textContent = ""; }
async function watch() {
  stop(); await sound(); const me = begin(); size(1280, 960); hint = words.demo;
  const t0 = performance.now(); let n = 0;
  (function tick() {   // 60 steps a second whatever the screen does
    if (me !== run) return;
    const now = (performance.now() - t0) / 1000; let hands;
    if (now - n / 60 > .5) n = Math.floor(now * 60);
    for (; n / 60 <= now; n++) { hands = robot(n / 60); step(hands, null, n / 60); }
    if (hands) paint(hands, n / 60, false);
    requestAnimationFrame(tick);
  })();
  hint = words.demo;
}
let trackers;
async function load() {
  const v = await import(`${MP}/vision_bundle.mjs`), files = await v.FilesetResolver.forVisionTasks(`${MP}/wasm`);
  const make = delegate => Promise.all([
    v.HandLandmarker.createFromOptions(files, { baseOptions: { modelAssetPath: `${MODELS}/hand_landmarker/hand_landmarker/float16/1/hand_landmarker.task`, delegate }, runningMode: "VIDEO", numHands: 2, minHandDetectionConfidence: .2, minHandPresenceConfidence: .3, minTrackingConfidence: .3 }),
    v.FaceDetector.createFromOptions(files, { baseOptions: { modelAssetPath: `${MODELS}/face_detector/blaze_face_short_range/float16/1/blaze_face_short_range.tflite`, delegate }, runningMode: "VIDEO" }),
  ]);
  return make("GPU").catch(() => make("CPU"));
}
async function play() {
  stop(); await sound(); const me = begin();
  g.fillStyle = "#0c0a0f"; g.fillRect(0, 0, canvas.width, canvas.height); $("hint").textContent = words.loading;
  try { video.srcObject = await navigator.mediaDevices.getUserMedia({ video: { width: { ideal: 1280 }, height: { ideal: 960 }, frameRate: { ideal: 60 }, facingMode: "user" } }); await video.play(); }
  catch (e) { stop(); $("error").textContent = `${words.nocam}: ${e.message}`; return; }
  try { trackers ??= await load(); } catch (e) { stop(); $("error").textContent = `${words.nomodel}: ${e.message}`; return; }
  if (me !== run) return;
  $("error").textContent = ""; size(video.videoWidth, video.videoHeight); hint = words.hint;
  let seen = -1, faceT = -1;
  (function tick() {
    if (me !== run) return;
    if (video.currentTime !== seen) {
      seen = video.currentTime;
      const ms = performance.now(), t = ms / 1000, asp = canvas.width / canvas.height;
      const hands = trackers[0].detectForVideo(video, ms).landmarks.map(l => ({ p: l.map(q => [(1 - q.x) * asp, q.y]), c: l.map(q => q.x < .005 || q.x > .995 || q.y < .005 || q.y > .995 ? 0 : .9) }));
      let face = null;
      if (t - faceT > .24) { faceT = t; const b = trackers[1].detectForVideo(video, ms).detections[0]?.boundingBox; if (b) face = { at: [(1 - (b.originX + b.width / 2) / video.videoWidth) * asp, (b.originY + b.height / 2) / video.videoHeight], height: b.height / video.videoHeight }; }
      step(hands, face, t); paint(hands, t, true);
    }
    requestAnimationFrame(tick);
  })();
}
$("camera").onclick = play; $("self").onclick = watch; $("stop").onclick = stop;
$("drive").onclick = () => { player.setDrive(!player.drive); speak(); };
$("lang").onclick = () => { words = words === TR ? EN : TR; speak(); };
// The list for the Mac app: only where the page names the service that keeps it.
const NOTIFY = document.querySelector("meta[name=notify]").content;
$("tell").hidden = !NOTIFY;
$("tell").onclick = () => { const open = $("mail").hidden; $("mail").hidden = !open; $("tell").ariaExpanded = open; if (open) $("email").focus(); };
$("mail").onsubmit = async e => {
  e.preventDefault();
  const button = $("mail").querySelector("button"); button.disabled = true;
  try {
    const a = await fetch(NOTIFY, { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ email: $("email").value, website: $("website").value, lang: words === TR ? "tr" : "en" }) });
    told = a.ok ? "told" : a.status === 400 ? "badmail" : a.status === 429 ? "slow" : "unsent";
  } catch { told = "unsent"; }
  button.disabled = false; $("told").hidden = false; $("told").textContent = words[told];
  if (told === "told") { $("mail").hidden = $("tell").hidden = true; $("email").value = ""; }
};
addEventListener("keydown", e => { if (e.target.tagName === "INPUT") return; if (e.key === "d") $("drive").click(); if (e.key === "Escape") stop(); });
engine = new GuitarEngine(); size(1280, 960); speak();

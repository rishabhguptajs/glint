// Synthesizes the launch film's soundtrack from scratch (no samples, so nothing to license).
// Reads window.CUES from the page, so every sound effect sits exactly on its picture cue.
// Usage:  node audio.mjs [launch-30s.html] [out.wav]   (default output: the system temp folder)
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import vm from 'node:vm';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const src = path.resolve(here, process.argv[2] ?? 'launch-30s.html'), out = path.resolve(process.argv[3] ?? path.join(os.tmpdir(), 'glint-30s.wav'));
const html = fs.readFileSync(src, 'utf8');
const grab = re => html.match(re)[0];
const box = { window: {} };
vm.runInNewContext(`${grab(/window\.CUES = [\s\S]*?\n\];/)}\n${grab(/window\.DURATION = .*;/)}`, box);
const { CUES, DURATION } = box.window;

const SR = 48000, N = Math.round(DURATION * SR), TAU = 2 * Math.PI;
const bus = () => [new Float32Array(N), new Float32Array(N)];
const drums = bus(), music = bus(), fx = bus(), send = bus();
let seed = 7;
const rnd = () => ((seed = (seed * 1664525 + 1013904223) >>> 0) / 2147483648) - 1;
const hz = m => 440 * 2 ** ((m - 69) / 12);

/** Add a mono voice: fn(time, normalizedTime) → sample. */
function voice(b, t0, len, gain, fn, { pan = 0, rev = 0 } = {}) {
  const i0 = Math.round(t0 * SR), n = Math.round(len * SR), l = gain * Math.min(1, 1 - pan), r = gain * Math.min(1, 1 + pan);
  for (let i = 0; i < n; i++) {
    const j = i0 + i, v = fn(i / SR, i / n) * Math.min(1, (n - i) / 200);
    if (j < 0 || j >= N) continue;
    b[0][j] += v * l; b[1][j] += v * r;
    if (rev) { send[0][j] += v * l * rev; send[1][j] += v * r * rev; }
  }
}
/** State-variable filter; mode: 0 low, 1 band, 2 high. */
function svf(mode, q = .8) {
  let lo = 0, bd = 0;
  return (x, f) => { const g = 2 * Math.sin(Math.PI * Math.min(f, SR / 6.5) / SR); lo += g * bd; const hi = x - lo - q * bd; bd += g * hi; return mode === 0 ? lo : mode === 1 ? bd : hi; };
}
const saw = (f, ph = 0) => { let p = ph; const d = f / SR; return () => { p += d; if (p >= 1) p -= 1; let v = 2 * p - 1; if (p < d) { const x = p / d; v -= x + x - x * x - 1; } else if (p > 1 - d) { const x = (p - 1) / d; v -= x * x + x + x + 1; } return v; }; };

// ---------- Instruments ----------
const kicks = [];
const kick = (t, g = 1) => { kicks.push(t); let p = 0; voice(drums, t, .34, .95 * g, x => { p += (46 + 130 * Math.exp(-x * 38)) / SR; return Math.tanh(1.5 * Math.sin(TAU * p)) * Math.exp(-x * 9) + (x < .004 ? rnd() * .25 : 0); }); };
const clap = (t, g = 1) => { const f = svf(1, .7); voice(drums, t, .28, .5 * g, x => { const e = x < .03 ? Math.exp(-((x % .01)) * 260) : Math.exp(-(x - .03) * 20); return f(rnd(), 1700) * e; }, { rev: .35 }); };
const hat = (t, g = 1, d = 60, pan = .2) => { const f = svf(2, 1); voice(drums, t, .18, .16 * g, x => f(rnd(), 7200) * Math.exp(-x * d), { pan }); };
const bass = (t, m, len, g = 1, cut = 700) => { const a = saw(hz(m)), b = saw(hz(m) * 1.006, .4), f = svf(0, .5); let p = 0; voice(music, t, len, .34 * g, x => { p += hz(m) / SR; return f(a() + b(), 110 + cut * Math.exp(-x * 11)) * .6 * Math.min(1, x * 300) + .7 * Math.sin(TAU * p); }); };
function chord(t, notes, len, g, cut, dec, rev = .4) {
  for (const m of notes) for (const [d, pan] of [[-.09, -.6], [.0, 0], [.1, .6]]) {
    const o = saw(hz(m + d), Math.abs(rnd())), f = svf(0, .9);
    voice(music, t, len, .052 * g, x => f(o(), 250 + cut * Math.exp(-x * dec * .7)) * Math.min(1, x * 400) * Math.exp(-x * dec), { pan, rev });
  }
}
const pluck = (t, m, g = 1, pan = 0) => { let p = 0; voice(music, t, .4, .12 * g, x => { p += hz(m) / SR; return (Math.sin(TAU * p + 1.6 * Math.exp(-x * 18) * Math.sin(TAU * p * 2)) ) * Math.exp(-x * 11) * Math.min(1, x * 900); }, { pan, rev: .5 }); };

// ---------- Arrangement: 120 BPM, Am F C G, resolving to C on the logo ----------
const PROG = [[45, [57, 60, 64, 67]], [41, [57, 60, 65, 67]], [48, [55, 60, 64, 67]], [43, [55, 59, 62, 69]]];
for (let b = 0; b < 8; b++) { // hook: heartbeat and ticking, no harmony to settle into
  if (b < 7) { kick(b * .5, b < 4 ? .75 : .45); bass(b * .5, 33, .3, .55, 200); }
  for (let s = 0; s < 4; s++) if (b < 7) hat(b * .5 + s * .125, s ? .35 : .7, 110, s % 2 ? .4 : -.4);
}
for (let bar = 0; bar < 12; bar++) {
  const t0 = 4 + bar * 2, [root, ch] = PROG[bar % 4];
  for (let b = 0; b < 4; b++) {
    const t = t0 + b * .5;
    const thin = t >= 13 && t < 14.5, counting = t >= 7.5 && t < 9, stops = t >= 26, gone = t >= 27.5;
    if (gone) continue;
    if (!thin) kick(t);
    if (b % 2 && !counting && !stops && !thin) clap(t);
    if (!counting && !stops) { hat(t + .25, thin ? .5 : 1, 28); for (const s of [.125, .375]) hat(t + s, .4, 90, -.3); }
    if (!thin && !counting) for (const [s, o] of stops ? [[0, 0]] : [[0, 0], [.25, 12], [.375, 0]]) bass(t + s, root + o - (root > 45 ? 12 : 0), .2, 1, t >= 19 ? 1100 : 750);
    if (stops) chord(t, ch, .42, 1.5, 5200, 5);
    else if (!counting) for (const s of b % 2 ? [.25] : [0, .375]) chord(t + s, ch, .3, thin ? .45 : 1, thin ? 500 : t >= 19 ? 4600 : 3000, 10);
    if ((t >= 9 && !thin && !stops)) for (let s = 0; s < 4; s++) pluck(t + s * .125, ch[(b * 4 + s * 3 + bar) % 4] + (s % 2 ? 24 : 12), t >= 19 ? 1 : .65, s % 2 ? .5 : -.5);
  }
}
chord(28, [48, 55, 60, 64, 67, 74], 4, 1.9, 5200, .85, .6); bass(28, 36, 3.6, 1.1, 500);
[72, 76, 79, 83, 84, 88].forEach((m, i) => pluck(28.5 + i * .125, m, .9, i % 2 ? .5 : -.5));

// ---------- Sound effects ----------
const noise = (t, len, g, f0, f1, shape, o = {}) => { const a = svf(1, .5); voice(fx, t, len, g, (x, k) => a(rnd(), f0 * (f1 / f0) ** k) * shape(k), { rev: .25, ...o }); };
const tone = (t, len, g, f0, f1, dec, o = {}) => { let p = 0; voice(fx, t, len, g, (x, k) => { p += (f0 * (f1 / f0) ** Math.min(1, k * 1.6)) / SR; return Math.sin(TAU * p) * Math.exp(-x * dec) * Math.min(1, x * 1500); }, { rev: .2, ...o }); };
const bump = k => Math.sin(Math.PI * k) ** 2;
const FX = {
  hit: t => { tone(t, .3, .45, 190, 60, 14); noise(t, .12, .35, 3000, 700, k => (1 - k) ** 3); },
  glitch: t => { for (let i = 0; i < 9; i++) tone(t + i * .035, .03, .13, 300 + 900 * Math.abs(rnd()), 260, 20, { pan: rnd() * .6 }); noise(t, .35, .3, 900, 300, k => (1 - k) ** 2); },
  suck: t => { noise(t, .5, .75, 250, 5200, k => k ** 3); tone(t, .5, .16, 110, 660, 0); },
  impact: t => { tone(t, 1.3, .85, 120, 34, 3.2); noise(t, 1.4, .6, 5200, 300, k => (1 - k) ** 4, { rev: .7 }); },
  boom: t => { tone(t, .7, .6, 140, 42, 6); noise(t, .5, .5, 600, 4200, k => (1 - k) ** 2 * Math.min(1, k * 12), { rev: .5 }); },
  sparkle: t => [91, 96, 100, 103, 108].forEach((m, i) => tone(t + i * .045, .6, .085, hz(m), hz(m), 8, { pan: i % 2 ? .6 : -.6, rev: .9 })),
  whoosh: t => noise(t - .12, .45, .75, 400, 3000, bump),
  swish: t => noise(t - .04, .26, .5, 1200, 4600, bump),
  zoom: t => { noise(t - .06, .5, .7, 300, 2600, bump); tone(t, .4, .3, 160, 420, 8); },
  click: t => { noise(t, .02, 1.1, 3800, 2400, k => (1 - k) ** 2); tone(t, .05, .35, 1500, 500, 70); noise(t + .07, .015, .55, 4800, 3500, k => (1 - k) ** 2); },
  key: t => { noise(t, .03, 1, 2400, 1100, k => (1 - k) ** 2); tone(t, .09, .45, 420, 150, 40); noise(t + .09, .02, .5, 3600, 2500, k => (1 - k) ** 2); },
  count: t => { tone(t, .3, .42, 880, 880, 14, { rev: .4 }); tone(t, .3, .2, 1760, 1760, 20); },
  pop: t => tone(t, .14, .5, 320, 980, 24),
  scratch: t => { for (let i = 0; i < 20; i++) noise(t + .1 + i * .064, .05, .22 + .12 * rnd(), 1500 + 900 * rnd(), 2400, bump, { pan: i / 12 - .8 }); },
};
for (const c of CUES) { if (!FX[c.k]) throw new Error(`no sound for cue "${c.k}"`); FX[c.k](c.t); }
noise(27, 1, .4, 300, 7000, k => k ** 2 * (k < .97 ? 1 : 0));

// ---------- Mix ----------
const duck = new Float32Array(N).fill(1);
for (const t of kicks) for (let i = 0, j = Math.round(t * SR); i < .24 * SR && j + i < N; i++) duck[j + i] = Math.min(duck[j + i], .28 + .72 * Math.min(1, i / (.2 * SR)) ** 1.5);
const wet = bus(); // small Schroeder reverb
for (let c = 0; c < 2; c++) {
  const x = send[c];
  for (const d of [1557, 1617, 1491, 1422, 1277, 1356].map(v => v + c * 23)) { const b = new Float32Array(d); let lp = 0; for (let i = 0, p = 0; i < N; i++, p = (p + 1) % d) { const y = b[p]; lp = y * .7 + lp * .3; b[p] = x[i] + lp * .83; wet[c][i] += y * .12; } }
  for (const d of [225, 556, 441].map(v => v + c * 23)) { const b = new Float32Array(d); for (let i = 0, p = 0; i < N; i++, p = (p + 1) % d) { const y = b[p], v = wet[c][i]; b[p] = v + y * .5; wet[c][i] = y - v; } }
}
const pcm = Buffer.alloc(44 + N * 4);
pcm.write('RIFF', 0); pcm.writeUInt32LE(36 + N * 4, 4); pcm.write('WAVEfmt ', 8); pcm.writeUInt32LE(16, 16); pcm.writeUInt16LE(1, 20); pcm.writeUInt16LE(2, 22);
pcm.writeUInt32LE(SR, 24); pcm.writeUInt32LE(SR * 4, 28); pcm.writeUInt16LE(4, 32); pcm.writeUInt16LE(16, 34); pcm.write('data', 36); pcm.writeUInt32LE(N * 4, 40);
let peak = 0;
for (let i = 0; i < N; i++) {
  const fade = Math.min(1, (N - i) / (.9 * SR));
  for (let c = 0; c < 2; c++) {
    const v = Math.tanh((drums[c][i] * .62 + music[c][i] * duck[i] * .85 + wet[c][i] * .6 * (.4 + .6 * duck[i]) + fx[c][i] * .6) * 1.05) * .78 * fade;
    peak = Math.max(peak, Math.abs(v)); pcm.writeInt16LE(Math.round(v * 32767), 44 + i * 4 + c * 2);
  }
}
if (!Number.isFinite(peak) || peak === 0) throw new Error('bad mix');
fs.writeFileSync(out, pcm);
console.log(`wrote ${out} (${DURATION}s, peak ${peak.toFixed(2)}, ${CUES.length} cues)`);

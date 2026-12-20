// Renders a launch film frame by frame with headless Chrome (CDP) and pipes the frames into ffmpeg.
// Usage:  node render.mjs                 → glint-launch.mp4 from video.html (1920×1080, 60 fps)
//         node render.mjs preview 1,4.1   → preview-<t>.png stills
// Options (either mode):
//   --src launch-30s.html   page to render; it must define window.render(t) and window.DURATION
//   --out file.mp4          output file (in preview mode: output folder)
//   --samples 4             sub-frames averaged per frame, for motion blur (default 1 = off)
//   --workers 5             Chrome instances rendering in parallel (default 1)
//   --audio track.wav       audio to mux in
//   --from 10 --to 16       render only this stretch, in seconds
import { spawn } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import os from 'node:os';

import { fileURLToPath, pathToFileURL } from 'node:url';
const here = path.dirname(fileURLToPath(import.meta.url));
const CHROME = '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
const FPS = 60;

const opt = { src: 'video.html', out: null, samples: 1, workers: 1, audio: null, from: 0, to: null }, args = [];
for (let i = 2; i < process.argv.length; i++) {
  const a = process.argv[i];
  if (a.startsWith('--') && a.slice(2) in opt) opt[a.slice(2)] = process.argv[++i];
  else args.push(a);
}
const SAMPLES = Math.max(1, Number(opt.samples)), WORKERS = Math.max(1, Number(opt.workers));
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'glint-render-'));
const sleep = ms => new Promise(r => setTimeout(r, ms));
const chromes = [];
process.on('exit', () => chromes.forEach(c => c.kill()));

async function openPage(n) {
  const profile = path.join(tmp, `profile-${n}`);
  const chrome = spawn(CHROME, [
    '--headless=new', '--remote-debugging-port=0', `--user-data-dir=${profile}`,
    '--hide-scrollbars', '--force-device-scale-factor=1', '--window-size=1920,1080',
    '--allow-file-access-from-files', '--disable-gpu-vsync', 'about:blank',
  ], { stdio: 'ignore' });
  chromes.push(chrome);
  let target;
  for (let i = 0; i < 200 && !target; i++) {
    try {
      const port = fs.readFileSync(path.join(profile, 'DevToolsActivePort'), 'utf8').split('\n')[0];
      target = (await (await fetch(`http://127.0.0.1:${port}/json/list`)).json()).find(t => t.type === 'page');
    } catch {}
    if (!target) await sleep(100);
  }
  if (!target) throw new Error('Chrome did not start');

  const ws = new WebSocket(target.webSocketDebuggerUrl);
  await new Promise(r => ws.addEventListener('open', r));
  let nextId = 0;
  const pending = new Map();
  ws.addEventListener('message', e => {
    const m = JSON.parse(e.data);
    if (m.id && pending.has(m.id)) { pending.get(m.id)(m); pending.delete(m.id); }
  });
  const send = (method, params = {}) => new Promise(r => { const id = ++nextId; pending.set(id, r); ws.send(JSON.stringify({ id, method, params })); });
  const evaluate = async (expression, awaitPromise = false) => {
    const { result } = await send('Runtime.evaluate', { expression, awaitPromise, returnByValue: true });
    if (result.exceptionDetails) throw new Error(result.exceptionDetails.exception?.description ?? 'page error');
    return result.result.value;
  };
  await send('Emulation.setDeviceMetricsOverride', { width: 1920, height: 1080, deviceScaleFactor: 1, mobile: false });
  await send('Page.enable');
  await send('Page.navigate', { url: pathToFileURL(path.resolve(here, opt.src)).href });
  await sleep(1500);
  await evaluate('document.fonts.ready.then(() => document.fonts.size)', true);
  const shot = async t => {
    await evaluate(`render(${t}), 0`);
    const r = await send('Page.captureScreenshot', { format: 'png', optimizeForSpeed: true });
    return Buffer.from(r.result.data, 'base64');
  };
  return { evaluate, shot, close: () => { ws.close(); chrome.kill(); } };
}

const ffmpeg = (a, stdin = 'ignore') => {
  const p = spawn('ffmpeg', ['-y', '-loglevel', 'error', ...a], { stdio: [stdin, 'inherit', 'inherit'] });
  p.done = new Promise((ok, no) => p.on('close', c => c ? no(new Error(`ffmpeg exited with ${c}`)) : ok()));
  return p;
};

if (args[0] === 'preview') {
  const dir = opt.out ? path.resolve(opt.out) : here;
  const page = await openPage(0);
  for (const t of args[1].split(',').map(Number)) fs.writeFileSync(path.join(dir, `preview-${t}.png`), await page.shot(t));
  page.close();
} else {
  const outFile = opt.out ? path.resolve(opt.out) : path.join(here, 'glint-launch.mp4');
  const first = await openPage(0);
  const start = Math.round(opt.from * FPS), total = Math.round((opt.to ?? await first.evaluate('window.DURATION')) * FPS) - start;
  let finished = 0;
  const parts = await Promise.all(Array.from({ length: WORKERS }, async (_, n) => {
    const page = n ? await openPage(n) : first;
    const from = start + Math.floor(total * n / WORKERS), to = start + Math.floor(total * (n + 1) / WORKERS);
    const file = path.join(tmp, `part-${n}.mp4`);
    // Average each group of sub-frames into one frame (half-frame shutter).
    const blur = SAMPLES > 1 ? ['-vf', `tmix=frames=${SAMPLES},select='eq(mod(n\\,${SAMPLES})\\,${SAMPLES - 1})',setpts=N/${FPS}/TB`, '-r', String(FPS)] : [];
    const ff = ffmpeg(['-f', 'image2pipe', '-framerate', String(FPS * SAMPLES), '-c:v', 'png', '-i', '-', ...blur,
      '-c:v', 'libx264', '-preset', 'slow', '-crf', '14', '-pix_fmt', 'yuv420p', '-movflags', '+faststart', file], 'pipe');
    for (let f = from; f < to; f++) {
      for (let s = 0; s < SAMPLES; s++) {
        const buf = await page.shot((f + s / SAMPLES / 2) / FPS);
        if (!ff.stdin.write(buf)) await new Promise(r => ff.stdin.once('drain', r));
      }
      if (finished++ % 120 === 0) console.log(`frame ${finished - 1}/${total}`);
    }
    ff.stdin.end();
    await ff.done;
    page.close();
    return file;
  }));
  const list = path.join(tmp, 'parts.txt');
  fs.writeFileSync(list, parts.map(p => `file '${p}'`).join('\n'));
  await ffmpeg(['-f', 'concat', '-safe', '0', '-i', list, ...(opt.audio ? ['-i', path.resolve(opt.audio), '-c:a', 'aac', '-b:a', '256k'] : []),
    '-c:v', 'copy', '-movflags', '+faststart', outFile]).done;
  console.log('wrote', outFile);
}
await sleep(500);
try { fs.rmSync(tmp, { recursive: true, force: true }); } catch {}
process.exit(0);

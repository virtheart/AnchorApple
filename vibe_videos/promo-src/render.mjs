// Frame-accurate renderer: drives headless Chrome over CDP (--remote-debugging-pipe),
// calls window.renderAt(t) for every frame and saves JPEG frames.
// Usage: node render.mjs [outDir] [fps] [duration] [startFrame] [endFrame]
import { spawn } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const outDir = process.argv[2] || '/tmp/anchorvid/frames';
const FPS = Number(process.argv[3] || 30);
const DURATION = Number(process.argv[4] || 30);
const total = Math.round(FPS * DURATION);
const startF = Number(process.argv[5] || 0);
const endF = Number(process.argv[6] || total);
fs.mkdirSync(outDir, { recursive: true });

const chromePath = '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
const userDir = fs.mkdtempSync('/tmp/anchor-chrome-');
const chrome = spawn(chromePath, [
  '--headless=new', '--no-sandbox', '--remote-debugging-pipe', '--no-first-run', '--no-default-browser-check',
  '--hide-scrollbars', '--allow-file-access-from-files', '--force-color-profile=srgb',
  '--font-render-hinting=none', `--user-data-dir=${userDir}`, 'about:blank',
], { stdio: ['ignore', 'ignore', 'pipe', 'pipe', 'pipe'] });

const toChrome = chrome.stdio[3];
const fromChrome = chrome.stdio[4];
let buf = Buffer.alloc(0);
let nextId = 1;
const pending = new Map();
const listeners = [];
fromChrome.on('data', (chunk) => {
  buf = Buffer.concat([buf, chunk]);
  let i;
  while ((i = buf.indexOf(0)) !== -1) {
    const msg = JSON.parse(buf.subarray(0, i).toString('utf8'));
    buf = buf.subarray(i + 1);
    if (msg.id && pending.has(msg.id)) {
      const { resolve, reject } = pending.get(msg.id);
      pending.delete(msg.id);
      msg.error ? reject(new Error(JSON.stringify(msg.error))) : resolve(msg.result);
    } else {
      listeners.forEach((l) => l(msg));
    }
  }
});
function send(method, params = {}, sessionId) {
  const id = nextId++;
  const payload = { id, method, params };
  if (sessionId) payload.sessionId = sessionId;
  toChrome.write(JSON.stringify(payload) + '\0');
  return new Promise((resolve, reject) => pending.set(id, { resolve, reject }));
}

const { targetId } = await send('Target.createTarget', { url: 'about:blank' });
const { sessionId } = await send('Target.attachToTarget', { targetId, flatten: true });
const S = (m, p) => send(m, p, sessionId);
await S('Page.enable');
await S('Runtime.enable');
await S('Emulation.setDeviceMetricsOverride', { width: 1920, height: 1080, deviceScaleFactor: 1, mobile: false });
listeners.push((m) => {
  if (m.method === 'Runtime.consoleAPICalled') console.log('[page]', m.params.args.map((a) => a.value).join(' '));
  if (m.method === 'Runtime.exceptionThrown') console.error('[page error]', JSON.stringify(m.params.exceptionDetails).slice(0, 600));
});
const loaded = new Promise((r) => listeners.push((m) => m.method === 'Page.loadEventFired' && r()));
await S('Page.navigate', { url: pathToFileURL(path.join(here, process.env.SCENE_HTML || 'index.html')).href });
await loaded;
await S('Runtime.evaluate', { expression: 'document.fonts.ready.then(()=>window.ready)', awaitPromise: true });

const ev = await S('Runtime.evaluate', { expression: 'JSON.stringify(window.audioEventsList)', returnByValue: true });
fs.writeFileSync(path.join(here, process.env.EVENTS_OUT || 'audio_events.json'), ev.result.value);

const t0 = Date.now();
if (process.env.STILLS) {
  for (const t of process.env.STILLS.split(',').map(Number)) {
    await S('Runtime.evaluate', { expression: `window.renderAt(${t})`, awaitPromise: true });
    await S('Runtime.evaluate', { expression: 'new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(r)))', awaitPromise: true });
    const { data } = await S('Page.captureScreenshot', { format: 'jpeg', quality: 85 });
    fs.writeFileSync(path.join(outDir, `still_${t.toFixed(2)}.jpg`), Buffer.from(data, 'base64'));
  }
  chrome.kill();
  console.log('stills done');
  process.exit(0);
}
for (let f = startF; f < endF; f++) {
  const t = f / FPS;
  await S('Runtime.evaluate', { expression: `window.renderAt(${t})`, awaitPromise: true });
  // wait two animation frames so the compositor reflects the new DOM state
  await S('Runtime.evaluate', {
    expression: 'new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(r)))', awaitPromise: true,
  });
  const { data } = await S('Page.captureScreenshot', { format: 'jpeg', quality: 94, captureBeyondViewport: false });
  fs.writeFileSync(path.join(outDir, `f${String(f).padStart(4, '0')}.jpg`), Buffer.from(data, 'base64'));
  if (f % 30 === 0) process.stdout.write(`frame ${f}/${endF} (${((Date.now() - t0) / 1000).toFixed(1)}s)\n`);
}
await send('Browser.close').catch(() => {});
chrome.kill();
console.log('done', endF - startF, 'frames in', ((Date.now() - t0) / 1000).toFixed(1), 's');
process.exit(0);

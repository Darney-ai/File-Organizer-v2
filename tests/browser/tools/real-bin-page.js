// S12 build 3, the pause buttons through the real page, with the REAL Recycle Bin of C: read (never written) around it.
// Only two places are ever written: C:\fo-bin-test and %TEMP%\e2e-test\bin-real-page-<time>. Nothing is sent to the bin: the
// items are sized to fit the bin by size but not the room left now, so the organizer refuses them before Windows is called.
// GUARD: the room depends on what the bin holds now. The bin is read when the items are sized, again right before the Remove
// button, and again before Confirm; any change in its items or bytes stops the run before a removal can start.
//   node tools\real-bin-page.js inspect --program <folder> : set up, scan, dump the page, clean up (no removal)
//   node tools\real-bin-page.js run --program <folder> : the whole test
//   node tools\real-bin-page.js dry --program <folder> : list what it would touch
const fs = require('fs');
const path = require('path');
const { spawn, spawnSync } = require('child_process');
const { chromium } = require('@playwright/test');

const MODE = process.argv[2] || 'dry';
const TOOLS = __dirname;
const SUPPORT = path.join(__dirname, '..', 'support');
const PROGRAM = (() => { const i = process.argv.indexOf('--program'); return i > 0 ? path.resolve(process.argv[i + 1]) : ''; })();
const BASE = path.join(process.env.TEMP, 'e2e-test');
const ARC = PROGRAM;
const pad = n => String(n).padStart(2, '0'); const d0 = new Date(); const STAMP = d0.getFullYear() + pad(d0.getMonth() + 1) + pad(d0.getDate()) + '-' + pad(d0.getHours()) + pad(d0.getMinutes()) + pad(d0.getSeconds());
const WORK = path.join(BASE, 'bin-real-page-' + STAMP);
const APP = path.join(WORK, 'app');
const BIGDIR = 'C:\\fo-bin-test';
const ALLOWED = [BIGDIR.toLowerCase(), WORK.toLowerCase()];
const log = (...a) => console.log(new Date().toTimeString().slice(0, 8), ...a);
const ps = (file, args) => spawnSync('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', file, ...args], { encoding: 'utf8' });
const underAllowed = p => ALLOWED.some(a => path.resolve(p).toLowerCase() === a || path.resolve(p).toLowerCase().startsWith(a + '\\'));
const guardPath = p => { if (!underAllowed(p)) throw new Error('GATE: ' + p + ' is outside the two allowed folders'); return p; };
const readBin = () => { const m = /^(\d+) (\d+)\s*$/.exec(String(ps(path.join(SUPPORT, 'bin-query.ps1'), ['-Root', 'C:\\']).stdout).trim()); if (!m) throw new Error('bin unreadable'); return { items: Number(m[1]), bytes: Number(m[2]) }; };
const same = (a, b) => a.items === b.items && a.bytes === b.bytes;
const binText = b => b.items + ' items, ' + b.bytes + ' bytes';

if (MODE !== 'dry' && (!PROGRAM || !fs.existsSync(path.join(PROGRAM, 'Organize-Files.ps1')))) { console.error('GATE: --program must be a folder with Organize-Files.ps1 (a git archive of the commit under test)'); process.exit(2); }
if (MODE === 'dry') {
  console.log('READ    C:\\ bin (SHQueryRecycleBinW), registry C: bin size, WMI volumes, program copy ' + ARC);
  console.log('CREATE  ' + BIGDIR + '\\A\\same.bin, B\\same.bin, C\\other.bin, D\\other.bin (sparse, no disk space; two identical pairs)');
  console.log('CREATE  ' + WORK + ' (copy of the program, its settings with _to_delete off, Data, Reports)');
  console.log('START   my private organizer copy (random port, -NoBrowser) and a visible Edge window; stops both at the end');
  console.log('NEVER   no write to the real bin; the items are refused by the organizer before Windows is called');
  console.log('REMOVE  ' + BIGDIR + ' and ' + WORK + ' at the end (plain folders, no links)');
  process.exit(0);
}

let organizer = null, browser = null, stopped = false;
async function cleanup() {
  if (stopped) return; stopped = true;
  try { if (browser) await browser.close(); } catch (_) {}
  try { if (organizer && organizer.pid) spawnSync('taskkill', ['/PID', String(organizer.pid), '/T', '/F']); } catch (_) {}
  for (const d of [BIGDIR, WORK]) {
    try { guardPath(d); if (fs.existsSync(d)) { spawnSync('powershell.exe', ['-NoProfile', '-Command', "[IO.Directory]::Delete('\\\\?\\' + $env:FO_RM_DIR, $true)"], { env: { ...process.env, FO_RM_DIR: d } }); log('removed', d); } } catch (e) { log('NOT removed', d, String(e)); }
  }
}

(async () => {
  try {
    // --- gates -------------------------------------------------------------------------------------------------------
    if (fs.existsSync(BIGDIR)) throw new Error('GATE: ' + BIGDIR + ' already exists: not touched, the run stops');
    const bin0 = readBin();
    log('C: bin at start:', binText(bin0));
    const lim = String(ps(path.join(TOOLS, 'real-bin-limits.ps1'), []).stdout).trim().split(' ').map(Number);   // limit margin
    const [limit, margin] = lim;
    const room0 = limit - margin - bin0.bytes;
    if (!(bin0.bytes > 600000)) throw new Error('GATE: the bin holds too little (' + bin0.bytes + ' bytes) for an item that fits by size but not by room: no run');
    // The longest item that still fits the bin by size (limit - margin), minus a little: it exceeds the room by (bin bytes - 1000...).
    const L1 = limit - margin - 1000, L2 = L1 - 1;
    log('limit', limit, 'margin', margin, 'room', room0, 'item sizes', L1, L2, 'excess over room', L1 - room0);
    if (L1 - room0 < 300000) throw new Error('GATE: the item would exceed the room by only ' + (L1 - room0) + ' bytes');

    // --- the fixtures ------------------------------------------------------------------------------------------------
    const freeBefore = fs.statfsSync('C:\\').bavail * fs.statfsSync('C:\\').bsize;
    for (const [rel, len] of [['A\\same.bin', L1], ['B\\same.bin', L1], ['C\\other.bin', L2], ['D\\other.bin', L2]]) {
      const p = guardPath(path.join(BIGDIR, rel));
      fs.mkdirSync(path.dirname(p), { recursive: true }); fs.writeFileSync(p, '');
      spawnSync('fsutil', ['sparse', 'setflag', p]);
      const fd = fs.openSync(p, 'r+'); fs.ftruncate && fs.ftruncateSync(fd, len); fs.closeSync(fd);
    }
    const freeAfter = fs.statfsSync('C:\\').bavail * fs.statfsSync('C:\\').bsize;
    log('fixtures made; C: free space changed by', freeBefore - freeAfter, 'bytes (sparse: should be tiny)');
    if (freeBefore - freeAfter > 200e6) throw new Error('GATE: the sparse files took real disk space');
    fs.mkdirSync(APP, { recursive: true });
    for (const item of ['Organize-Files.ps1', 'src', 'csharp', 'web']) fs.cpSync(path.join(ARC, item), path.join(APP, item), { recursive: true });
    fs.writeFileSync(path.join(APP, 'Organize-Files.settings.json'), JSON.stringify({ UseToDeleteFolder: false }, null, 2));

    // --- my private organizer and a visible Edge ---------------------------------------------------------------------
    organizer = spawn('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', path.join(APP, 'Organize-Files.ps1'), '-NoBrowser'], { cwd: APP, windowsHide: true });
    let out = '';
    const addr = await new Promise((res, rej) => {
      const on = d => { out += d; const m = /Organizer page: http:\/\/127\.0\.0\.1:(\d+)(\/[0-9a-f]+)\//.exec(out); if (m) res({ port: m[1], token: m[2] }); };
      organizer.stdout.on('data', on); organizer.stderr.on('data', d => { out += d; });
      organizer.on('exit', c => rej(new Error('organizer exited ' + c + '\n' + out)));
      setTimeout(() => rej(new Error('no address in 60 s')), 60000);
    });
    const base = 'http://127.0.0.1:' + addr.port + addr.token;
    const api = async (p, method = 'GET', body) => { const r = await fetch(base + p, { method, headers: { 'content-type': 'application/json' }, body: body ? JSON.stringify(body) : undefined }); return r.json(); };
    log('private organizer on port', addr.port);
    browser = await chromium.launch({ channel: 'msedge', headless: false });
    const page = await (await browser.newContext({ viewport: { width: 1366, height: 900 } })).newPage();
    const problems = [];
    page.on('pageerror', e => problems.push('pageerror: ' + e.message));
    page.on('console', m => { if (m.type() === 'error') problems.push('console: ' + m.text()); });
    await page.goto(base + '/');

    const scan = async () => {
      const before = (await api('/api/state')).ScanId;
      await api('/api/scan', 'POST', { paths: [BIGDIR + '\\'], resume: false, duplicatesOnly: false });
      const t0 = Date.now();
      for (;;) { const s = await api('/api/state'); if (s.Scanned && s.ScanId !== before) break; if (Date.now() - t0 > 600000) throw new Error('scan did not end in 10 minutes'); await new Promise(r => setTimeout(r, 1000)); }
      log('scan done in', Math.round((Date.now() - t0) / 1000), 's');
      await page.goto(base + '/');
      await page.locator('#nav .nav-item', { hasText: 'Duplicates' }).first().click();
      await page.locator('#content h2', { hasText: 'Duplicates' }).waitFor();
    };
    await scan();
    const rowsInfo = () => page.locator('#content tbody tr').evaluateAll(rows => rows.map(r => ({ text: r.innerText.replace(/\s+/g, ' ').slice(0, 160), box: !!r.querySelector('input[type=checkbox]'), checked: !!(r.querySelector('input[type=checkbox]') || {}).checked })));
    if (MODE === 'inspect') {
      fs.writeFileSync(path.join(BASE, 'bin-real-inspect-rows-' + STAMP + '.json'), JSON.stringify(await rowsInfo(), null, 2));
      fs.writeFileSync(path.join(BASE, 'bin-real-inspect-content-' + STAMP + '.html'), await page.locator('#content').innerHTML());
      await page.screenshot({ path: path.join(BASE, 'bin-real-inspect-' + STAMP + '.png') });
      log('inspected: rows', (await rowsInfo()).length);
      return;
    }
    // MODE === 'run' is added after the inspection shows the rows (see below).
    await require('./real-bin-page-run.js')({ page, api, base, readBin, bin0, same, binText, log, scan, rowsInfo, BIGDIR, problems, notesFile: path.join(BASE, 'bin-real-notes-' + STAMP + '.txt') });
  } catch (e) { console.error('FAILED:', e && e.stack || e); process.exitCode = 1; }
})().then(async () => { await cleanup(); });
process.on('SIGINT', async () => { await cleanup(); process.exit(1); });
process.on('exit', () => { try { if (!stopped) { if (organizer && organizer.pid) spawnSync('taskkill', ['/PID', String(organizer.pid), '/T', '/F']); } } catch (_) {} });
module.exports = { cleanup: () => cleanup() };

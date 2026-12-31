// Soak test of the organizer: many cycles of scan, Duplicates, one removal, the list update, Visual compare and a page reload,
// with the organizer process's private memory, handles and threads written down every cycle. NOT part of the Playwright suite
// (it sits in tools\; nothing in `npx playwright test` runs it). Run it by hand, in a test turn, under tools\watch-job.ps1.
//
//   node tools\soak.js run --program <folder holding Organize-Files.ps1> [--cycles 60] [--limit-min 90] [--headless] [--kill-at N] [--grow]
//   node tools\soak.js analyze <soak.csv>            the pass rule on a finished (or made-up) CSV
//   node tools\soak.js selftest                       the pass rule on made-up numbers: steady, leak, handle leak, short run
//   node tools\soak.js leftovers                      what a finished or killed run left behind (read only)
//   node tools\soak.js cleanup                        removes what a killed run left, by the ids in .run\info.json only
//   node tools\soak.js restart-check                  starts the organizer again on the killed run's own Data and quits it
//
// run: starts the private organizer through support\server.js (made-up fixture behind a subst letter M-Z, own port 47731 for the
// proxy, removals go to <letter>:\_to_delete, never the real Recycle Bin), opens ONE Edge page that stays open for the whole run, and
// per cycle: (1) writes a new pair of identical made-up files, (2) scans, (3) Duplicates > Documents: ticks one copy, Move selected,
// Confirm, (4) "Scan again" (the live list update), (5) Visual compare read in a second tab, (6) page reload, (7) sample.
// One extra sample comes 10 s after the last cycle. Per cycle the disk is checked: exactly one of the pair left its place and is
// under _to_delete. The files are in %TEMP%\e2e-test\soak-<time>\ (soak.csv, soak.log, soak-report.json).
// Never the live organizer, never a real folder, never the real Recycle Bin. Stops itself at --limit-min (exit 5, "LIMIT").
const fs = require('fs');
const path = require('path');
const os = require('os');
const { spawn, spawnSync } = require('child_process');
const { PORT, RUN_INFO, runParent, releaseLetter, removeRunDir, safeToDelete, listFiles } = require('../support/common.js');

const WARMUP = 10;
const COLS = ['cycle', 'seconds', 'private_bytes', 'working_set', 'handles', 'threads', 'children', 'js_heap', 'cycle_ms', 'req_errors', 'max_api_ms', 'slow_api', 'status'];

// ---- the pass rule (pure; used by `analyze` and `selftest`)
const median = a => { const s = a.slice().sort((x, y) => x - y); const n = s.length; return n ? (n % 2 ? s[(n - 1) / 2] : (s[n / 2 - 1] + s[n / 2]) / 2) : NaN; };
const slope = (xs, ys) => { const n = xs.length, mx = xs.reduce((a, b) => a + b, 0) / n, my = ys.reduce((a, b) => a + b, 0) / n; let num = 0, den = 0; for (let i = 0; i < n; i++) { num += (xs[i] - mx) * (ys[i] - my); den += (xs[i] - mx) ** 2; } return den ? num / den : 0; };
function analyze(rows, opts = {}) {
  const warm = opts.warmup == null ? WARMUP : opts.warmup;
  const maxSlope = opts.maxSlopeBytes == null ? 0.5 * 1024 * 1024 : opts.maxSlopeBytes;
  const cyc = rows.filter(r => /^\d+$/.test(String(r.cycle)));   // the idle sample has cycle "idle"
  const body = cyc.filter(r => Number(r.cycle) > warm);
  const out = { cycles: cyc.length, checked: body.length, pass: true, failures: [], numbers: {} };
  if (body.length < 12) { out.pass = false; out.failures.push('NOT JUDGED: too few cycles after the warm-up (' + body.length + ', need 12); the steps themselves are listed in the log'); return out; }
  const third = Math.floor(body.length / 3), mid = body.slice(third, 2 * third), last = body.slice(body.length - third);
  const col = (r, k) => Number(r[k]);
  const mem = body.map(r => col(r, 'private_bytes'));
  const sl = slope(body.map(r => Number(r.cycle)), mem);
  const mMid = median(mid.map(r => col(r, 'private_bytes'))), mLast = median(last.map(r => col(r, 'private_bytes')));
  out.numbers.privateSlopeBytesPerCycle = Math.round(sl);
  out.numbers.privateMedianMiddleThird = mMid; out.numbers.privateMedianLastThird = mLast;
  out.numbers.privateFirstAfterWarmup = mem[0]; out.numbers.privateLast = mem[mem.length - 1];
  if (sl > maxSlope) { out.pass = false; out.failures.push('private memory grows ' + (sl / 1048576).toFixed(2) + ' MB per cycle (limit ' + (maxSlope / 1048576).toFixed(2) + ')'); }
  if (mLast > mMid * 1.05) { out.pass = false; out.failures.push('private memory: median of the last third (' + mLast + ') is more than 5% above the middle third (' + mMid + ')'); }
  for (const [k, tol] of [['handles', 10], ['threads', 10]]) {
    const base = col(cyc.find(r => Number(r.cycle) === warm) || body[0], k);
    const maxLast = Math.max(...last.map(r => col(r, k))), mMidK = median(mid.map(r => col(r, k))), mLastK = median(last.map(r => col(r, k)));
    out.numbers[k] = { atWarmupEnd: base, maxLastThird: maxLast, medianMiddle: mMidK, medianLast: mLastK };
    if (maxLast > base + tol) { out.pass = false; out.failures.push(k + ': the last third reaches ' + maxLast + ', more than ' + tol + ' above the value at the end of the warm-up (' + base + ')'); }
    if (mLastK > mMidK) { out.pass = false; out.failures.push(k + ': the median rises from the middle third (' + mMidK + ') to the last (' + mLastK + ')'); }
  }
  const bad = cyc.filter(r => r.status && r.status !== 'ok');
  if (bad.length) { out.pass = false; out.failures.push(bad.length + ' cycle(s) with a failed step: ' + bad.slice(0, 5).map(r => r.cycle + ' (' + r.status + ')').join('; ')); }
  return out;
}
const parseCsv = text => { const [h, ...lines] = text.split(/\r?\n/).filter(Boolean); const cols = h.split(','); return lines.map(l => { const v = l.split(','); const o = {}; cols.forEach((c, i) => { o[c] = v[i]; }); return o; }); };

function selftest() {
  const mk = (n, f) => Array.from({ length: n }, (_, i) => { const c = i + 1; return { cycle: String(c), ...f(c), status: 'ok' }; });
  const steady = c => ({ private_bytes: 90e6 + (c < 8 ? (8 - c) * 2e6 : 0) + (c % 3) * 5e4, handles: 400 + (c < 5 ? c * 3 : 0), threads: 20 });
  const leak = c => ({ ...steady(c), private_bytes: 90e6 + c * 2e6 });
  const slow = c => ({ ...steady(c), private_bytes: 90e6 + c * 0.7 * 1048576 });
  const hleak = c => ({ ...steady(c), handles: 400 + c * 2 });
  const tleak = c => ({ ...steady(c), threads: 20 + Math.floor(c / 3) });
  const cases = [['steady', mk(60, steady), true], ['leak 2 MB/cycle', mk(60, leak), false], ['leak 0.7 MB/cycle', mk(60, slow), false], ['handle leak', mk(60, hleak), false], ['thread leak', mk(60, tleak), false], ['too short', mk(15, steady), false],
    ['a failed step', mk(60, steady).map((r, i) => i === 30 ? { ...r, status: 'file still in place' } : r), false]];
  let bad = 0;
  for (const [name, rows, want] of cases) { const r = analyze(rows); const ok = r.pass === want; if (!ok) bad++; console.log((ok ? 'ok   ' : 'FAIL ') + name + ': pass=' + r.pass + (r.failures.length ? ' (' + r.failures[0] + ')' : '')); }
  // the CSV round trip
  const csv = COLS.join(',') + '\n' + cases[0][1].map(r => COLS.map(c => r[c] == null ? '' : r[c]).join(',')).join('\n') + '\n';
  const back = parseCsv(csv); const ok = analyze(back).pass === true; if (!ok) bad++; console.log((ok ? 'ok   ' : 'FAIL ') + 'csv round trip');
  console.log(bad ? bad + ' selftest case(s) failed' : 'selftest: all cases as expected');
  process.exit(bad ? 1 : 0);
}

// ---- process sampling and leftovers (read only)
const ps = (cmd, env) => String(spawnSync('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', cmd], { encoding: 'utf8', env: { ...process.env, ...(env || {}) } }).stdout || '').trim();
function sampleProcess(pid) {
  const o = ps(`$p = Get-Process -Id ${pid} -ErrorAction SilentlyContinue; if ($p) { $k = @(Get-CimInstance Win32_Process -Filter "ParentProcessId=${pid}").Count; "$($p.PrivateMemorySize64) $($p.WorkingSet64) $($p.HandleCount) $($p.Threads.Count) $k" }`);
  const m = /^(\d+) (\d+) (\d+) (\d+) (\d+)$/.exec(o);
  return m ? { private: +m[1], ws: +m[2], handles: +m[3], threads: +m[4], children: +m[5] } : null;
}
function leftovers(info) {
  const r = {};
  r.subst = String(spawnSync('subst', [], { encoding: 'utf8' }).stdout || '').trim() || 'none';
  r.listeners = ps(`@(Get-NetTCPConnection -State Listen -ErrorAction SilentlyContinue | ? { $_.LocalPort -in 47731,62409 } | % { "$($_.LocalPort) pid $($_.OwningProcess)" }) -join '; '`) || 'none';
  r.runFolders = fs.readdirSync(os.tmpdir()).filter(n => n.startsWith('fo-browser-tests-')).join('; ') || 'none';
  r.processes = ps(`@(Get-CimInstance Win32_Process | ? { $_.CommandLine -match 'fo-browser-tests-|support.server.js|soak.js' -and $_.ProcessId -ne ${process.pid} -and $_.CommandLine -notmatch 'Get-CimInstance' } | % { "$($_.ProcessId) $($_.Name)" }) -join '; '`) || 'none';
  if (info) r.organizerPidAlive = !!ps(`Get-Process -Id ${Number(info.organizerPid) || 0} -ErrorAction SilentlyContinue | % Id`);
  return r;
}
const readInfo = () => JSON.parse(fs.readFileSync(RUN_INFO, 'utf8'));

// ---- the run
async function run() {
  const args = process.argv.slice(3);
  const opt = (n, d) => { const i = args.indexOf('--' + n); return i < 0 ? d : args[i + 1]; };
  const program = opt('program');
  if (!program || !fs.existsSync(path.join(program, 'Organize-Files.ps1'))) { console.error('usage: node tools\\soak.js run --program <folder holding Organize-Files.ps1> [--cycles 60] [--limit-min 90] [--headless] [--kill-at N] [--grow]'); process.exit(1); }
  const cycles = Number(opt('cycles', 60)), limitMin = Number(opt('limit-min', 90)), killAt = Number(opt('kill-at', 0)), headless = args.includes('--headless'), grow = args.includes('--grow');
  const SAFE = path.join(os.tmpdir(), 'e2e-test');
  const work = path.join(SAFE, 'soak-' + new Date().toISOString().replace(/[-:T]/g, '').slice(0, 14));
  fs.mkdirSync(work, { recursive: true });
  const consoleLog = path.join(work, 'organizer-console.txt');
  const csvPath = path.join(work, 'soak.csv'), logPath = path.join(work, 'soak.log');
  const log = s => { const line = new Date().toISOString().slice(11, 19) + ' ' + s; fs.appendFileSync(logPath, line + '\n'); console.log(line); };
  fs.writeFileSync(csvPath, COLS.join(',') + '\n');
  const free = leftovers(null);
  if (free.listeners !== 'none') { console.error('Port 47731 or 62409 is already in use: the run stops.\n' + JSON.stringify(free)); process.exit(1); }
  try { fs.rmSync(RUN_INFO, { force: true }); } catch (_) {}
  const started = Date.now(), deadline = started + limitMin * 60000;
  let server = null, browser = null, finished = false, runDir = null;
  const t0 = () => Math.round((Date.now() - started) / 1000);
  const problems = [];
  const probe = { max: 0, slow: 0, stop: false };

  const cleanup = () => {
    try { if (browser) browser.close().catch(() => {}); } catch (_) {}
    // A child's SIGINT does not run its handlers on Windows, so the server script is stopped with its tree and the run is cleaned from the ids in .run\info.json
    // (the organizer's process if it is still a PowerShell, the drive letters if they still point at this run's folders, the run folder).
    try { if (server && server.pid) spawnSync('taskkill', ['/PID', String(server.pid), '/T', '/F']); } catch (_) {}
    try { cleanupFromInfo(); } catch (_) {}
  };
  const limitTimer = setTimeout(() => { log('LIMIT: ' + limitMin + ' minutes passed; stopping'); report.status = 'LIMIT'; finish(5); }, limitMin * 60000 + 5000);
  const report = { work, program, cycles, limitMin, status: 'running' };
  function finish(code) {
    if (finished) return; finished = true; clearTimeout(limitTimer);
    report.seconds = t0();
    try { const rows = parseCsv(fs.readFileSync(csvPath, 'utf8')); report.analysis = analyze(rows); } catch (e) { report.analysis = { pass: false, failures: ['no analysis: ' + e.message] }; }
    report.problems = problems.slice(0, 40);
    try { report.localRequestErrorsInLog = report.countLog ? report.countLog() : null; delete report.countLog; } catch (_) {}
    probe.stop = true;
    cleanup();
    setTimeout(() => {
      report.leftovers = leftovers(null);
      fs.writeFileSync(path.join(work, 'soak-report.json'), JSON.stringify(report, null, 2));
      log('analysis: ' + (report.analysis.pass ? 'PASS' : 'FAIL ' + report.analysis.failures.join(' | ')));
      log('leftovers: ' + JSON.stringify(report.leftovers));
      log('report: ' + path.join(work, 'soak-report.json'));
      process.exit(code != null ? code : (report.analysis.pass && report.status === 'done' ? 0 : 1));
    }, 6000);
  }
  process.on('SIGINT', () => { report.status = 'interrupted'; finish(130); });
  // A crash of the driver itself must still stop the organizer and release the drive letters: the clean-up runs from finish().
  process.on('unhandledRejection', e => { report.status = 'driver error: ' + String((e && e.message) || e).slice(0, 300); log(report.status); finish(1); });
  process.on('uncaughtException', e => { report.status = 'driver error: ' + String((e && e.message) || e).slice(0, 300); log(report.status); finish(1); });

  // 1. the private organizer
  server = spawn(process.execPath, [path.join(__dirname, '..', 'support', 'server.js')], { cwd: path.join(__dirname, '..'), env: { ...process.env, FO_PROGRAM_ROOT: path.resolve(program), FO_CONSOLE_LOG: consoleLog }, windowsHide: true });
  let sout = ''; server.stdout.on('data', d => { sout += d; }); server.stderr.on('data', d => { sout += d; });
  server.on('exit', c => { if (!finished) { log('the private organizer stopped by itself (' + c + '): ' + sout.slice(-400)); report.status = 'server stopped'; finish(1); } });
  for (let i = 0; i < 120 && !fs.existsSync(RUN_INFO); i++) await new Promise(r => setTimeout(r, 500));
  if (!fs.existsSync(RUN_INFO)) { log('no run info after 60 s: ' + sout.slice(-400)); report.status = 'no start'; return finish(1); }
  const info = readInfo(); runDir = info.runDir;
  const base = 'http://127.0.0.1:' + PORT;
  for (let i = 0; i < 60; i++) { try { const r = await fetch(base + '/api/ping'); if (r.ok) break; } catch (_) {} await new Promise(r => setTimeout(r, 500)); }
  log('organizer pid ' + info.organizerPid + ', fixture ' + info.scanRoot + ', run folder ' + runDir + ', expected end ' + new Date(started + cycles * 30000).toISOString().slice(11, 19) + ', hard limit ' + new Date(deadline).toISOString().slice(11, 19));
  const api = {
    get: async p => (await fetch(base + p)).json(),
    post: async (p, body) => { const r = await fetch(base + p, { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify(body || {}) }); return r; },
  };
  const scan = async () => {
    const before = (await api.get('/api/state')).ScanId;
    const r = await api.post('/api/scan', { paths: [info.scanRoot], resume: false, duplicatesOnly: false });
    if (!r.ok) throw new Error('the scan did not start (HTTP ' + r.status + ')');
    for (let i = 0; i < 240; i++) { await new Promise(x => setTimeout(x, 500)); const s = await api.get('/api/state'); if (s.Scanned && s.ScanId !== before) return; }
    throw new Error('the scan did not finish in 120 s');
  };

  // 2. the page, kept open
  const { chromium, expect } = require('@playwright/test');
  browser = await chromium.launch({ channel: 'msedge', headless });
  const context = await browser.newContext({ baseURL: base, viewport: { width: 1366, height: 900 } });
  const page = await context.newPage();
  page.on('pageerror', e => problems.push('script error: ' + e.message));
  page.on('console', m => { if (m.type() === 'error' && !/favicon/.test(m.text() + (m.location().url || ''))) problems.push('console error: ' + m.text()); });
  page.on('response', r => { if (r.status() >= 400 && !/favicon\.ico/.test(r.url())) problems.push('HTTP ' + r.status() + ': ' + r.url().replace(/[0-9a-f]{16,}/, '<token>')); });
  // A probe: a small request to the organizer every 250 ms for the whole run. Its slowest answer per cycle and the number of answers over
  // 1 s go in the CSV (a frozen single thread shows here); "Local request error" lines are counted in the console copy and in the log.
  (async () => { while (!probe.stop) { const t = Date.now(); try { await fetch(base + '/api/ping'); } catch (_) {} const d = Date.now() - t; if (d > probe.max) probe.max = d; if (d > 1000) probe.slow++; await new Promise(r => setTimeout(r, 250)); } })();
  const re = /Local request error/g;
  const countErrors = () => { try { return (fs.readFileSync(consoleLog, 'utf8').match(re) || []).length; } catch (_) { return 0; } };   // the console copy; the log file is counted at the end (the same events, written twice)
  const countLog = () => { let n = 0; try { for (const f of listFiles(path.join(info.runDir, 'app')).filter(x => /\.log$/i.test(x))) n += (fs.readFileSync(f, 'utf8').match(re) || []).length; } catch (_) {} return n; };
  report.countLog = countLog;
  const csvLine = (cycle, status, ms) => {
    const s = sampleProcess(info.organizerPid);
    return page.evaluate(() => (performance.memory ? performance.memory.usedJSHeapSize : '')).catch(() => '').then(heap => {
      const row = [cycle, t0(), s ? s.private : '', s ? s.ws : '', s ? s.handles : '', s ? s.threads : '', s ? s.children : '', heap, ms || '', countErrors(), probe.max, probe.slow, status]; probe.max = 0;
      fs.appendFileSync(csvPath, row.join(',') + '\n'); return s;
    });
  };
  await page.goto('/'); await expect(page.locator('body')).toBeVisible();
  await csvLine('0', 'ok', 0);

  // 3. the cycles
  const below = p => path.relative(info.fixtureDir, p).split(path.sep).join('/');
  const parkedRoot = path.join(info.fixtureDir, '_to_delete');
  try {
    for (let c = 1; c <= cycles; c++) {
      if (Date.now() > deadline) { report.status = 'LIMIT'; log('LIMIT before cycle ' + c); break; }
      const t1 = Date.now(); let status = 'ok';
      try {
        // (1) a new pair: the same name in two folders, the same text, a new text every cycle
        const name = 'soak-c' + c + '-' + Math.random().toString(36).slice(2, 7) + '.txt', body = 'Soak cycle ' + c + '\n' + 'lorem ipsum '.repeat(30 + (c % 7));
        const dirA = path.join(info.fixtureDir, 'Soak', 'c' + c, 'x'), dirB = path.join(info.fixtureDir, 'Soak', 'c' + c, 'y');
        fs.mkdirSync(dirA, { recursive: true }); fs.mkdirSync(dirB, { recursive: true });
        fs.writeFileSync(path.join(dirA, name), body); fs.writeFileSync(path.join(dirB, name), body);
        // each folder also holds a file of its own, so the two folders are not twins (then the pair of files is listed by its file name)
        fs.writeFileSync(path.join(dirA, 'only-x-' + c + '.txt'), 'only in x, cycle ' + c + ' ' + 'alpha '.repeat(40 + (c % 7)));
        fs.writeFileSync(path.join(dirB, 'only-y-' + c + '.txt'), 'only in y, cycle ' + c + ' other ' + 'beta '.repeat(45 + (c % 7)));
        // (2) scan
        await scan();
        // (3) Duplicates > Documents: tick one copy of the new pair, remove it
        await page.goto('/');
        await expect(page.locator('#results')).toBeVisible();
        await page.locator('#nav .nav-item', { hasText: 'Duplicates' }).first().click();
        await expect(page.locator('#content h2', { hasText: 'Duplicates' })).toBeVisible();
        await page.locator('#content').getByLabel('Filter by category').selectOption('Documents');
        const all = page.getByRole('button', { name: '200', exact: true }); if (await all.count()) await all.last().click();
        await page.getByRole('button', { name: 'Untick all' }).first().click();
        const rows = page.locator('#content tbody tr').filter({ hasText: name }).filter({ has: page.locator('input[type=checkbox]') });
        if (!(await rows.count())) throw new Error('no row with a tick box for ' + name);
        await rows.first().locator('input[type=checkbox]').check();
        const ticked = await page.locator('#content tbody tr').evaluateAll(rs => rs.filter(r => { const b = r.querySelector('input[type=checkbox]'); return b && b.checked; }).length);
        if (ticked !== 1) throw new Error(ticked + ' copies ticked, expected 1');
        await page.getByRole('button', { name: /Move selected to Recycle Bin/ }).first().click();
        const box = page.locator('#modalBox');
        await expect(box.getByRole('heading', { name: /Final summary/ })).toBeVisible();
        await box.getByRole('button', { name: 'Confirm: move to Recycle Bin' }).click();
        await expect(box.getByRole('heading', { name: 'Done' })).toBeVisible({ timeout: 60000 });
        if (!/0 moved to the Recycle Bin, 1 moved to _to_delete on their own drive/.test(await box.innerText())) throw new Error('the Done text is not "1 moved to _to_delete": ' + (await box.innerText()).replace(/\s+/g, ' ').slice(0, 200));
        // the disk: exactly one of the pair is gone from its place and is under _to_delete\<time>\
        const gone = [dirA, dirB].filter(d => !fs.existsSync(path.join(d, name)));
        if (gone.length !== 1) throw new Error(gone.length + ' of the pair left their place, expected 1');
        const rel = below(path.join(gone[0], name));
        const parked = fs.existsSync(parkedRoot) ? listFiles(parkedRoot).map(f => below(f).replace(/^_to_delete\/[^/]+\//, '')) : [];
        if (!parked.includes(rel)) throw new Error('the removed copy is not under _to_delete at ' + rel);
        // (4) the live list update: Scan again, wait for its results
        const before = (await api.get('/api/state')).ScanId;
        await box.getByRole('button', { name: 'Scan again' }).click();
        for (let i = 0; i < 240; i++) { await new Promise(x => setTimeout(x, 500)); const s = await api.get('/api/state'); if (s.Scanned && s.ScanId !== before) break; if (i === 239) throw new Error('Scan again did not finish in 120 s'); }
        // (5) Visual compare, read in a second tab
        await page.goto('/'); await expect(page.locator('#results')).toBeVisible();
        await page.locator('#nav .nav-item', { hasText: 'Duplicates' }).first().click();
        await page.locator('#content').getByLabel('Filter by category').selectOption('Pictures');
        const [review] = await Promise.all([context.waitForEvent('page'), page.locator('#visualBtn').click()]);
        await review.waitForLoadState('domcontentloaded');
        await expect(review.getByText('folder groups of photos')).toBeVisible();
        await review.locator('.group-title, h3').allInnerTexts();
        await review.close();
        // (6) reload
        await page.reload(); await expect(page.locator('#results')).toBeVisible();
      } catch (e) { status = String(e.message || e).replace(/[\r\n,]+/g, ' ').slice(0, 160); log('cycle ' + c + ' FAILED: ' + status); }
      // fixed data (the default): this cycle's pair folder is removed again (inside the fixture's Soak folder only), so the files the next
      // scan reads stay the same number; --grow keeps them, as the first version of this tool did
      if (!grow) { try { const cdir = path.join(info.fixtureDir, 'Soak', 'c' + c); if (path.relative(path.join(info.fixtureDir, 'Soak'), cdir) === 'c' + c) fs.rmSync(cdir, { recursive: true, force: true }); } catch (_) {} }
      await csvLine(String(c), status, Date.now() - t1);
      // the parked copies of earlier cycles are this run's own made-up files: clear them now and then so the fixture stays the same size
      if (c % 10 === 0) { try { for (const e of fs.readdirSync(parkedRoot)) fs.rmSync(path.join(parkedRoot, e), { recursive: true, force: true }); } catch (_) {} }
      if (c % 5 === 0 || c === 1) log('cycle ' + c + '/' + cycles + ' ' + status + ' ' + (Date.now() - t1) + ' ms; seconds ' + t0());
      if (killAt && c === killAt) {
        // the killed run: no clean stop. The server script is killed first (so its own clean-up cannot run), then the organizer's tree, then this driver.
        log('--kill-at ' + killAt + ': hard kill of the server script, the organizer and this driver');
        spawnSync('taskkill', ['/PID', String(server.pid), '/F']);
        spawnSync('taskkill', ['/PID', String(info.organizerPid), '/T', '/F']);
        fs.writeFileSync(path.join(work, 'killed.txt'), 'killed at cycle ' + c + '\n' + JSON.stringify(info));
        process.kill(process.pid, 'SIGKILL'); process.exit(9);
      }
    }
    if (report.status === 'running') {
      await new Promise(r => setTimeout(r, 10000));
      await csvLine('idle', 'ok', 0);
      report.status = 'done';
    }
  } catch (e) { report.status = 'error: ' + String(e.stack || e).slice(0, 300); log(report.status); }
  finish();
}

// ---- after a killed run
function cleanupFromInfo() {
  if (!fs.existsSync(RUN_INFO)) { console.log('no .run\\info.json: nothing to clean'); return; }
  const info = readInfo();
  for (const pid of [info.organizerPid]) {
    // only the organizer this run started, and only if that pid is still a PowerShell
    const name = ps(`(Get-Process -Id ${Number(pid) || 0} -ErrorAction SilentlyContinue).ProcessName`);
    if (/^powershell$/i.test(name)) { spawnSync('taskkill', ['/PID', String(pid), '/T', '/F']); console.log('stopped organizer pid ' + pid); }
  }
  for (const [l, d] of [[info.letter2, info.destDir], [info.letter, info.fixtureDir]]) { if (l) { releaseLetter(l, d); console.log('released ' + l + ':'); } }
  if (safeToDelete(info.runDir)) { removeRunDir(info.runDir); console.log('removed ' + info.runDir + (fs.existsSync(info.runDir) ? ' (STILL THERE)' : '')); }
  try { fs.rmSync(RUN_INFO, { force: true }); } catch (_) {}
}
async function restartCheck() {
  const info = readInfo(); const app = path.join(info.runDir, 'app');
  if (!safeToDelete(info.runDir) || !fs.existsSync(path.join(app, 'Organize-Files.ps1'))) { console.error('no killed run folder to restart in'); process.exit(1); }
  const child = spawn('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', path.join(app, 'Organize-Files.ps1'), '-NoBrowser'], { cwd: app, windowsHide: true });
  let out = ''; child.stdout.on('data', d => { out += d; }); child.stderr.on('data', d => { out += d; });
  let m = null; for (let i = 0; i < 120 && !m; i++) { await new Promise(r => setTimeout(r, 500)); m = /Organizer page: (http:\/\/127\.0\.0\.1:\d+\/[0-9a-f]+\/)/.exec(out); }
  const res = { started: !!m, console: out.replace(/\s+/g, ' ').slice(0, 700) };
  if (m) { try { res.state = Object.keys(await (await fetch(m[1] + 'api/state')).json()).length + ' state fields'; await fetch(m[1] + 'api/quit', { method: 'POST' }); } catch (e) { res.error = String(e); } }
  await new Promise(r => setTimeout(r, 4000)); try { spawnSync('taskkill', ['/PID', String(child.pid), '/T', '/F']); } catch (_) {}
  console.log(JSON.stringify(res, null, 2));
}

const mode = process.argv[2];
if (mode === 'run') run().catch(e => { console.error(e); process.exit(1); });
else if (mode === 'analyze') { const f = process.argv[3]; const r = analyze(parseCsv(fs.readFileSync(f, 'utf8'))); console.log(JSON.stringify(r, null, 2)); process.exit(r.pass ? 0 : 1); }
else if (mode === 'selftest') selftest();
else if (mode === 'leftovers') console.log(JSON.stringify(leftovers(fs.existsSync(RUN_INFO) ? readInfo() : null), null, 2));
else if (mode === 'cleanup') cleanupFromInfo();
else if (mode === 'restart-check') restartCheck().catch(e => { console.error(e); process.exit(1); });
else { console.error('usage: node tools\\soak.js run|analyze|selftest|leftovers|cleanup|restart-check (see the top of the file)'); process.exit(1); }

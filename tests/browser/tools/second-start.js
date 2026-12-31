// S23: a second start of the .bat from the same program folder. Never part of the normal suite; run by hand in a test turn:
//   node tools\second-start.js --program <folder with the program, a git archive of the commit under test>
// Works only in %TEMP%\e2e-test\second-start-<time>: a copy of the program, and a launcher outside the program folder that is the
// program's own .bat with -NoBrowser added (so no browser window opens) and its ORGANIZER_SCRIPT line replaced by an environment
// variable (the .bat's line would point into the launcher's folder). It starts the organizer, starts it again at once (it may
// still be starting) and again once its page is up, and looks at what the second starts printed, their exit codes and the
// organizer processes that run. Then Quit through the page's own route, and a start after it (the folder is free again).
// No drive letter, no Recycle Bin; it starts organizers (random ports), so it runs only in a test turn.
const fs = require('fs');
const path = require('path');
const { spawn, spawnSync } = require('child_process');
const { chromium } = require('@playwright/test');

const PROGRAM = (() => { const i = process.argv.indexOf('--program'); return i > 0 ? path.resolve(process.argv[i + 1]) : ''; })();
if (!PROGRAM || !fs.existsSync(path.join(PROGRAM, 'Organize-Files.ps1'))) { console.error('GATE: --program must be a folder with Organize-Files.ps1'); process.exit(2); }
const pad = n => String(n).padStart(2, '0'); const d0 = new Date();
const STAMP = d0.getFullYear() + pad(d0.getMonth() + 1) + pad(d0.getDate()) + '-' + pad(d0.getHours()) + pad(d0.getMinutes()) + pad(d0.getSeconds());
const BASE = path.join(process.env.TEMP, 'e2e-test');
const WORK = path.join(BASE, 'second-start-' + STAMP);
const APP = path.join(WORK, 'app');
const log = (...a) => console.log(new Date().toTimeString().slice(0, 8), ...a);
const kids = [];

function descendants(rootPids) {
  const r = spawnSync('powershell.exe', ['-NoProfile', '-Command', "Get-CimInstance Win32_Process | Select-Object ProcessId,ParentProcessId,Name | ConvertTo-Json -Compress"], { encoding: 'utf8' });
  const all = JSON.parse(r.stdout); const out = []; let frontier = rootPids.slice();
  while (frontier.length) { const next = all.filter(p => frontier.includes(p.ParentProcessId)); out.push(...next); frontier = next.map(p => p.ProcessId); }
  return out;
}
function start(label, bat) {
  const p = spawn('cmd.exe', ['/d', '/c', bat], { cwd: APP, env: { ...process.env, ORGANIZER_SCRIPT: path.join(APP, 'Organize-Files.ps1') }, windowsHide: true });
  const run = { label, p, pid: p.pid, out: '', exited: null, code: null, startedAt: Date.now() };
  p.stdout.on('data', d => { run.out += d; }); p.stderr.on('data', d => { run.out += d; });
  run.done = new Promise(res => p.on('exit', c => { run.exited = Date.now(); run.code = c; res(c); }));
  run.url = () => { const m = /Organizer page: (http:\/\/127\.0\.0\.1:\d+\/[0-9a-f]+\/)/.exec(run.out); return m ? m[1] : null; };
  kids.push(run); return run;
}
const sleep = ms => new Promise(r => setTimeout(r, ms));
const within = async (promise, ms) => Promise.race([promise.then(() => true), sleep(ms).then(() => false)]);
// What a start printed, without the long "Effective settings" list (lines that start with 4 spaces).
const clean = s => s.replace(/\x1b\[[0-9;]*m/g, '').replace(/\r/g, '').split('\n').filter(l => !/^ {4}/.test(l) && !/^Effective settings/.test(l)).join('\n').trim();
// The .bat pauses ("Press any key") after a start that ends with an error code; a key lets it end.
const releasePause = async run => { if (run.exited !== null) return false; if (!/Press any key/i.test(run.out)) return false; run.pausedForKey = true; try { run.p.stdin.write('\r\n'); run.p.stdin.end(); } catch (_) {} await within(run.done, 15000); return true; };

(async () => {
  let report = {};
  try {
    fs.mkdirSync(APP, { recursive: true });
    for (const item of fs.readdirSync(PROGRAM)) fs.cpSync(path.join(PROGRAM, item), path.join(APP, item), { recursive: true });
    const batText = fs.readFileSync(path.join(APP, 'Start File Organizer.bat'), 'utf8');
    const marker = "'`$0'); $ok";
    if (!batText.includes(marker)) throw new Error('the .bat has another form than this tool knows');
    const launcher = batText.split(/\r?\n/).filter(l => !/^set "ORGANIZER_SCRIPT=/.test(l)).join('\r\n').replace(marker, "'`$0') -NoBrowser; $ok");
    const bat = path.join(WORK, 'launcher.bat'); fs.writeFileSync(bat, launcher);

    // A: the first start, and a second one at once (the first may still be starting).
    // Two starts less than a second apart: whichever takes the folder's lock first is the organizer, the other is the second start
    // that came while it was starting.
    const a = start('A', bat);
    await sleep(700);
    const b = start('B', bat);
    let first = null;
    for (let i = 0; i < 240 && !first; i++) { first = [a, b].find(k => /listening on/.test(k.out)) || null; if (!first) await sleep(500); }
    if (!first) throw new Error('neither start ran:\nA: ' + clean(a.out) + '\nB: ' + clean(b.out));
    const early = first === a ? b : a;
    log('the start that ran:', first.label, '; the other one came while it was starting:', early.label);
    let earlyEnded = await within(early.done, 20000);
    let earlyKey = false;
    if (!earlyEnded) { earlyKey = await releasePause(early); earlyEnded = early.exited !== null; }
    log('second start at once: exited', earlyEnded, '(waited for a key:', earlyKey, ') code', early.code, 'after', early.exited ? early.exited - early.startedAt : '-', 'ms');
    log('  said:', clean(early.out).replace(/\n/g, ' | ').slice(0, 700));
    for (let i = 0; i < 120 && !first.url(); i++) await sleep(500);
    if (!first.url()) throw new Error('the first start gave no address:\n' + first.out);
    const url = first.url(); const base = url.replace(/\/$/, '');
    log('first start page:', url);
    for (let i = 0; i < 60; i++) { try { const r = await fetch(base + '/api/ping'); if (r.ok) break; } catch (_) {} await sleep(500); }

    // B: a second start with the page up.
    const second = start('second, page up', bat);
    let secondEnded = await within(second.done, 20000);
    let secondKey = false;
    if (!secondEnded) { secondKey = await releasePause(second); secondEnded = second.exited !== null; }
    log('second start, page up: exited', secondEnded, '(waited for a key:', secondKey, ')', 'code', second.code, 'after', second.exited ? second.exited - second.startedAt : '-', 'ms');
    log('  said:', clean(second.out).replace(/\n/g, ' | ').slice(0, 700));
    log('  its address is the first one:', second.url() === url, second.url());
    const tree = descendants([first.pid]).filter(p => /powershell/i.test(p.Name));
    const stray = descendants([early.pid, second.pid]).filter(p => /powershell/i.test(p.Name));
    log('organizer processes under the first start:', tree.length, '; left under the second starts:', stray.length);
    report = { earlyKey, secondKey, earlyCode: early.code, earlyEnded, earlyUrlSame: early.url() === url, earlySaid: clean(early.out).slice(0, 900), secondCode: second.code, secondEnded, urlSame: second.url() === url, secondSaid: clean(second.out).slice(0, 900), organizers: tree.length, strays: stray.length };

    // The page the second start points at, as a person would see it.
    const browser = await chromium.launch({ channel: 'msedge', headless: true });
    try {
      const page = await (await browser.newContext({ viewport: { width: 1200, height: 700 } })).newPage();
      await page.goto(second.url() || url);
      await page.locator('header').waitFor();
      const shot = path.join(BASE, 'second-start-' + STAMP + '.png');
      await page.screenshot({ path: shot });
      log('page screenshot:', shot, '| title:', await page.title());
      report.screenshot = shot;
    } finally { await browser.close(); }

    // C: Quit through the page's own route, then the folder is free again.
    const q = await fetch(base + '/api/quit', { method: 'POST', headers: { 'content-type': 'application/json' }, body: '{}' }).then(r => r.status).catch(e => String(e));
    log('Quit answered', q);
    const ended = await within(first.done, 60000);
    log('first start ended:', ended, 'code', first.code, '; organizer processes left:', descendants([first.pid]).filter(p => /powershell/i.test(p.Name)).length);
    report.quitEnded = ended; report.firstCode = first.code;
    const again = start('start after Quit', bat);
    for (let i = 0; i < 120 && !again.url(); i++) await sleep(500);
    log('start after Quit runs:', !!again.url(), again.url());
    report.runsAfterQuit = !!again.url();
    if (again.url()) { await fetch(again.url().replace(/\/$/, '') + '/api/quit', { method: 'POST', headers: { 'content-type': 'application/json' }, body: '{}' }).catch(() => {}); await within(again.done, 60000); }
    report.leftAtEnd = descendants(kids.map(k => k.pid)).filter(p => /powershell/i.test(p.Name)).length;
    log('organizer processes left at the end:', report.leftAtEnd);
  } catch (e) { console.error('FAILED:', e && e.stack || e); process.exitCode = 1; }
  finally {
    for (const k of kids) { if (k.exited === null) spawnSync('taskkill', ['/PID', String(k.pid), '/T', '/F']); }
    try { if (path.resolve(WORK).startsWith(path.resolve(BASE) + path.sep + 'second-start-')) fs.rmSync(WORK, { recursive: true, force: true }); log('removed', WORK); } catch (e) { log('NOT removed', WORK, String(e)); }
    console.log(JSON.stringify(report, null, 2));
  }
})();

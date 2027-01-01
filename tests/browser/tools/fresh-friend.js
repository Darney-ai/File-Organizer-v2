// "Fresh friend" check: what a friend sees who downloads the ZIP, extracts it and starts the organizer. NOT part of the Playwright suite
// (it sits in tools\, outside the test folder; nothing in `npx playwright test` or `npm test` runs it). Run it by hand, in a test turn.
//
//   node tools\fresh-friend.js <zip-url | local.zip> [--commit <sha> --repo <git folder>] [--skip scan,remove,clm,short] [--defender] [--walk] [--keep]
//
// What it does (everything under %TEMP%\e2e-test\fresh-friend-<time>\ only; it refuses any other place):
//   1. Gets the ZIP: a URL is downloaded plainly and through a real Edge and Chrome (their Mark of the Web is compared with a hand-made
//      one); a local ZIP is copied and given the Mark of the Web (ZoneId=3). Records the SHA-256 and the commit in the zip comment.
//      With --commit and --repo it compares the ZIP's file list with `git archive <sha>` (any difference is a finding).
//   2. Extracts it with the shell's own copy (Shell.Application CopyHere, what Extract All uses) into a folder whose name holds
//      Cyrillic letters, spaces, & and [ ], and again into "50% off! (copy)"; checks the Zone.Identifier stream on every file.
//   3. Starts the program as the .bat does (the .bat's own PowerShell line plus -NoBrowser, from a launcher OUTSIDE the program folder,
//      the program folder as working folder), opens the first page in a fresh Edge profile, records console/HTTP errors, scans a made-up
//      fixture behind a subst letter (skip with --skip scan), clicks through every navigation item, Quits, and diffs the disk.
//   4. Starts the main copy again and presses "Quit and remove" (with "I don't need the testing data" ticked): the program folder must go,
//      with no process, no listener and no FileOrganizer-removal-* folder left (skip with --skip remove).
//   5. "50% off! (copy)": start, first page, Quit (skip with --skip short).
//   6. Constrained Language Mode, simulated inside the launched session: records what the friend sees (skip with --skip clm).
//   7. --defender: a Windows Defender custom scan of one extracted copy (report only).
//   8. --walk: after the scan, every page a friend would open with a screenshot and its text kept, the start console checked against the
//      expected lines, and the renamed strings searched for (tools\walk.js; findings go in the report, nothing is removed or moved).
// It never opens the user's browser or profile, never touches a real drive or the Downloads folder, and removes its copies at the end
// (--keep leaves them). It uses a random port and one subst letter (M to Z) during the scan, so run it only in a test turn.
const fs = require('fs');
const path = require('path');
const os = require('os');
const crypto = require('crypto');
const { spawn, spawnSync } = require('child_process');
const { chromium } = require('@playwright/test');
const { freeLetter, releaseLetter } = require('../support/common.js');

const args = process.argv.slice(2);
const flag = n => { const i = args.indexOf('--' + n); return i < 0 ? null : (args[i + 1] && !args[i + 1].startsWith('--') ? args[i + 1] : true); };
const source = args.find(a => !a.startsWith('--') && args[args.indexOf(a) - 1] !== '--commit' && args[args.indexOf(a) - 1] !== '--repo' && args[args.indexOf(a) - 1] !== '--skip');
if (!source) { console.error('usage: node tools\\fresh-friend.js <zip-url | local.zip> [--commit <sha> --repo <git folder>] [--skip scan,remove,clm,short] [--defender] [--walk] [--keep]'); process.exit(1); }
const skip = String(flag('skip') || '').split(',').filter(Boolean);
const SAFE = path.join(os.tmpdir(), 'e2e-test') + path.sep;
const W = path.join(SAFE, 'fresh-friend-' + new Date().toISOString().replace(/[-:T]/g, '').slice(0, 14)) + path.sep;
const under = p => path.resolve(p).toLowerCase().startsWith(SAFE.toLowerCase());
fs.mkdirSync(W, { recursive: true });
const MAKE_FIXTURE = path.resolve(__dirname, '..', 'support', 'make-fixture.ps1');
const cy = (...c) => String.fromCharCode(...c);
const MAIN_NAME = cy(0x414, 0x440, 0x443, 0x437, 0x44C, 0x44F) + ' & ' + cy(0x41C, 0x43E, 0x439) + ' Organizer [' + cy(0x442, 0x435, 0x441, 0x442) + ']';
const SHORT_NAME = '50% off! (copy)';
let ZIP_TO_EXTRACT = null;
const report = { work: W, source, steps: {}, findings: [] };
const sleep = ms => new Promise(r => setTimeout(r, ms));
const ps = (cmd, env) => String(spawnSync('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', cmd], { encoding: 'utf8', env: { ...process.env, ...(env || {}) } }).stdout || '').trim();
const psFile = (name, text, env) => { const f = W + name; fs.writeFileSync(f, '\uFEFF' + text); return String(spawnSync('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', f], { encoding: 'utf8', env: { ...process.env, ...(env || {}) } }).stdout || '').trim(); };
const sha = p => crypto.createHash('sha256').update(fs.readFileSync(p)).digest('hex').toUpperCase();
const walk = (d, out = {}, base = d) => { for (const e of fs.readdirSync(d, { withFileTypes: true })) { const p = path.join(d, e.name); const rel = path.relative(base, p); if (e.isDirectory()) { out[rel + '\\'] = 0; walk(p, out, base); } else out[rel] = fs.statSync(p).size; } return out; };
const diff = (a, b) => ({ added: Object.keys(b).filter(k => !(k in a)), removed: Object.keys(a).filter(k => !(k in b)), changed: Object.keys(b).filter(k => k in a && a[k] !== b[k] && !k.endsWith('\\')) });
const tmpNames = () => fs.readdirSync(os.tmpdir()).filter(n => /^(FileOrganizer|fo-|playwright)/i.test(n)).sort();
const tree = pid => ps(`$all = Get-CimInstance Win32_Process; $ids = @(${pid}); $i = 0; while ($i -lt $ids.Count) { $ids += @($all | ? { $_.ParentProcessId -eq $ids[$i] } | % ProcessId); $i++ }; ($all | ? { $ids -contains $_.ProcessId } | % { "$($_.ProcessId) $($_.Name)" }) -join ';'`);
const note = (severity, text) => report.findings.push({ severity, text });

// ---- 1. the ZIP
async function getZip() {
  const s = report.steps.zip = {};
  const zip = W + 'source.zip';
  if (/^https?:\/\//i.test(source)) {
    const res = await fetch(source); if (!res.ok) throw new Error('download failed: HTTP ' + res.status);
    fs.writeFileSync(zip, Buffer.from(await res.arrayBuffer()));
    s.plainSha256 = sha(zip);
    for (const ch of ['msedge', 'chrome']) {
      const browser = await chromium.launch({ channel: ch, headless: true });
      try {
        const page = await (await browser.newContext({ acceptDownloads: true })).newPage();
        await page.goto('about:blank');
        const [d] = await Promise.all([page.waitForEvent('download', { timeout: 90000 }), page.evaluate(u => { const a = document.createElement('a'); a.href = u; a.download = ''; document.body.appendChild(a); a.click(); }, source)]);
        const out = W + 'download-' + ch + '.zip'; await d.saveAs(out);
        s[ch] = { sha256: sha(out), sameAsPlain: sha(out) === s.plainSha256, stream: ps(`Get-Content -LiteralPath '${out}' -Stream Zone.Identifier -ErrorAction SilentlyContinue`).replace(/\r?\n/g, ' ') };
        if (!s[ch].stream.includes('ZoneId=3')) note('high', ch + ' download has no Mark of the Web');
        if (!s[ch].sameAsPlain) note('high', ch + ' download differs from the plain download');
      } finally { await browser.close(); }
    }
    // The real Edge download, with its own Mark of the Web, is the ZIP that is extracted.
    ZIP_TO_EXTRACT = W + 'download-msedge.zip';
    const edgeStream = ps(`Get-Content -LiteralPath '${ZIP_TO_EXTRACT}' -Stream Zone.Identifier -ErrorAction SilentlyContinue`);
    s.realStream = edgeStream.replace(/\r?\n/g, ' ');
  } else {
    if (!fs.existsSync(source)) throw new Error('no such file: ' + source);
    fs.copyFileSync(source, zip); s.plainSha256 = sha(zip);
    ZIP_TO_EXTRACT = W + 'local-marked.zip'; fs.copyFileSync(zip, ZIP_TO_EXTRACT);
    psFile('stream.ps1', `Set-Content -LiteralPath '${ZIP_TO_EXTRACT}' -Stream Zone.Identifier -Value ("[ZoneTransfer]\`r\`nZoneId=3\`r\`nHostUrl=about:internet")`);
    s.realStream = 'ZoneId=3 (made by hand: a local ZIP)';
  }
  s.bytes = fs.statSync(zip).size;
  const b = fs.readFileSync(zip); s.zipComment = /^[0-9a-f]{40}$/.test(b.slice(-40).toString('latin1')) ? b.slice(-40).toString('latin1') : '(none)';   // GitHub puts the commit id there
  const sha1 = flag('commit'), repo = flag('repo');
  if (sha1 && repo) {
    const git = ['-C', String(repo)];
    spawnSync('git', [...git, 'archive', '--format=zip', '-o', W + 'git.zip', String(sha1)]);
    const names = f => psFile('names.ps1', `Add-Type -AssemblyName System.IO.Compression.FileSystem; $z = [IO.Compression.ZipFile]::OpenRead('${f}'); try { $z.Entries | % FullName } finally { $z.Dispose() }`).split(/\r?\n/).filter(Boolean);
    const gh = names(zip), top = gh[0].split('/')[0] + '/';
    const a = gh.map(n => n.slice(top.length)).filter(Boolean).sort(), c = names(W + 'git.zip').sort();
    s.fileList = { zip: a.length, gitArchive: c.length, onlyInZip: a.filter(n => !c.includes(n)), onlyInGit: c.filter(n => !a.includes(n)) };
    if (s.fileList.onlyInZip.length || s.fileList.onlyInGit.length) note('medium', 'the ZIP and git archive ' + sha1 + ' differ: ' + JSON.stringify(s.fileList));
  }
}

// ---- 2. extraction
function extract(name) {
  const dir = W + name;
  fs.mkdirSync(dir, { recursive: true });
  const r = psFile('extract.ps1', `$sh = New-Object -ComObject Shell.Application; $dst = $sh.NameSpace($env:FF_DIR); $dst.CopyHere($sh.NameSpace($env:FF_ZIP).Items(), 4 + 16 + 1024)
$bat = 'Start File Organizer.bat'; $t = 0
function Find-Prog { if (Test-Path -LiteralPath (Join-Path $env:FF_DIR $bat)) { return Get-Item -LiteralPath $env:FF_DIR }; Get-ChildItem -LiteralPath $env:FF_DIR -Directory | ? { Test-Path -LiteralPath (Join-Path $_.FullName $bat) } | Select-Object -First 1 }
while ($t -lt 90 -and -not (Find-Prog)) { Start-Sleep 1; $t++ }; Start-Sleep 3
$top = Find-Prog
if (-not $top) { 'NOBAT|0|0'; return }
$files = @(Get-ChildItem -LiteralPath $top.FullName -Recurse -File -Force)
$marked = @($files | ? { (Get-Item -LiteralPath $_.FullName -Stream *).Stream -contains 'Zone.Identifier' })
"$(if ($top.FullName -eq (Get-Item -LiteralPath $env:FF_DIR).FullName) { '.' } else { $top.Name })|$($files.Count)|$($marked.Count)"`, { FF_DIR: dir, FF_ZIP: ZIP_TO_EXTRACT });
  if (/^NOBAT/.test(r) || !r) throw new Error('the ZIP holds no "Start File Organizer.bat" (at the top or one folder down): is it the right ZIP?');
  const [top, files, marked] = r.split('|');
  report.steps['extract ' + name] = { dir, top, files: Number(files), withMark: Number(marked) };
  if (files !== marked) note('medium', `extracted into "${name}": ${files} files, only ${marked} carry the Mark of the Web`);
  return { dir, prog: path.join(dir, top) };
}

// ---- 3-6. one copy, started like the .bat
async function runCopy(copy, label, steps, opts = {}) {
  const { prog } = copy;
  if (!under(prog)) throw new Error('refusing: not under ' + SAFE);
  const s = report.steps[label] = {};
  let child = null, out = '', url = null, batExit;
  const before = { files: walk(prog), tmp: tmpNames() };
  const bat = fs.readFileSync(path.join(prog, 'Start File Organizer.bat'), 'utf8');
  const line = "& ($env:ORGANIZER_SCRIPT -replace '[`\\[\\]]', '`$0');";
  if (!bat.includes(line)) throw new Error('the .bat line is not as expected');
  let psLine = bat.split(/\r?\n/).find(l => /^powershell\.exe /i.test(l)).replace(line, "& ($env:ORGANIZER_SCRIPT -replace '[`\\[\\]]', '`$0') -NoBrowser;");
  if (opts.clm) psLine = psLine.replace('$global:LASTEXITCODE = 0;', "$global:LASTEXITCODE = 0; $ExecutionContext.SessionState.LanguageMode = 'ConstrainedLanguage';");
  fs.mkdirSync(W + 'launch', { recursive: true });
  const launcher = W + 'launch\\run-' + label.replace(/\W+/g, '-') + '.bat';
  fs.writeFileSync(launcher, ['@echo off', 'setlocal', psLine, 'if errorlevel 1 pause', ''].join('\r\n'));
  child = spawn('cmd.exe', ['/d', '/s', '/c', '""' + launcher + '""'], { cwd: prog, windowsHide: true, windowsVerbatimArguments: true, env: { ...process.env, ORGANIZER_SCRIPT: path.join(prog, 'Organize-Files.ps1') } });
  child.stdout.on('data', d => { out += d; }); child.stderr.on('data', d => { out += d; });
  child.on('exit', c => { batExit = c; });
  for (let i = 0; i < 120 && !url && batExit === undefined; i++) { await sleep(500); const m = /Organizer page: (http:\/\/127\.0\.0\.1:\d+\/[0-9a-f]+\/)/.exec(out); if (m) url = m[1]; }
  s.started = !!url; s.console = out.slice(0, 600).replace(/\s+/g, ' ');
  const kill = () => { try { spawnSync('taskkill', ['/PID', String(child.pid), '/T', '/F']); } catch (_) {} };
  if (!url) { await sleep(2000); s.treeAtFailure = tree(child.pid); s.consoleAtFailure = out.slice(0, 3000); kill(); return s; }
  let browser; const problems = [];
  try {
    if (steps.includes('first')) {
      browser = await chromium.launch({ channel: 'msedge', headless: true });
      const page = await (await browser.newContext()).newPage();
      page.on('pageerror', e => problems.push('script error: ' + e.message));
      page.on('console', m => { if (m.type() === 'error') problems.push('console error: ' + m.text()); });
      page.on('response', r => { if (r.status() >= 400) problems.push('HTTP ' + r.status() + ': ' + r.url().replace(/[0-9a-f]{16,}/, '<token>')); });
      await page.goto(url); await page.waitForTimeout(2500);
      s.first = { title: await page.title(), text: (await page.locator('body').innerText()).replace(/\s+/g, ' ').slice(0, 400), buttons: await page.getByRole('button').allInnerTexts(), problems: problems.slice() };
      s.afterStart = diff(before.files, walk(prog));
      if (steps.includes('scan')) {
        const letter = freeLetter(); if (!letter) throw new Error('no free drive letter M-Z');
        const fx = W + 'fx-' + label.replace(/\W+/g, '-');
        const made = spawnSync('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', MAKE_FIXTURE, '-Root', fx], { encoding: 'utf8' });
        spawnSync('subst', [letter + ':', fx]);
        try {
          const api = page.request, base = url.replace(/\/$/, '');
          const st0 = await (await api.get(base + '/api/state')).json();
          const r = await api.post(base + '/api/scan', { data: { paths: [letter + ':\\'], resume: false, duplicatesOnly: false } });
          let state = null;
          for (let i = 0; i < 240; i++) { await sleep(1000); state = await (await api.get(base + '/api/state')).json(); if (state.Scanned && state.ScanId !== st0.ScanId) break; }
          await page.reload(); await page.waitForTimeout(1500);
          const navs = await page.locator('#nav .nav-item').allInnerTexts();
          for (let i = 0; i < navs.length; i++) { await page.locator('#nav .nav-item').nth(i).click(); await page.waitForTimeout(300); }
          s.scan = { fixture: made.stdout.trim().split('\n').pop(), scanOk: r.ok(), scanned: !!(state && state.Scanned), nav: navs.map(n => n.replace(/\s+/g, ' ')), problems: problems.slice() };
          // --walk: every page a friend would open, with screenshots and the page texts kept (tools\walk.js); the console of the start is checked too
          if (flag('walk')) {
            const w = require('./walk.js');
            s.consoleCheck = w.checkConsole(out, null, note);
            s.walk = await w.walk(page, { url, shotDir: W + 'walk-' + label.replace(/\W+/g, '-') + '\\', note });
          }
        } finally { releaseLetter(letter, fx); try { fs.rmSync(fx, { recursive: true, force: true }); } catch (_) {} }
      }
    }
    if (steps.includes('quit') || steps.includes('remove')) {
      const removing = steps.includes('remove');
      if (removing && !under(prog)) throw new Error('refusing to remove: not under ' + SAFE);
      await page_quit();
      async function page_quit() {
        const page = browser.contexts()[0].pages()[0];
        await page.locator('#quitBtn').click();
        const box = page.locator('#modalBox'); await box.waitFor(); await page.waitForTimeout(800);
        if (removing) {
          s.removeOffer = { first: (await box.innerText()).replace(/\s+/g, ' '), disabledAtFirst: await box.locator('#removeBox').isDisabled() };
          const nd = box.locator('#noDataBox'); if (await nd.isVisible()) await nd.check();
          await page.waitForTimeout(800);
          s.removeOffer.enabledAfterNoData = !(await box.locator('#removeBox').isDisabled());
          if (s.removeOffer.enabledAfterNoData) { await box.locator('#removeBox').check(); await page.waitForTimeout(500); s.removeOffer.confirmText = (await box.innerText()).replace(/\s+/g, ' '); }
        }
        s.quitButton = await box.locator('.modal-actions button.primary').innerText();
        if (!removing || s.removeOffer.enabledAfterNoData) { await box.locator('.modal-actions button.primary').click(); await page.waitForTimeout(2500); s.afterQuitPage = (await page.locator('body').innerText()).replace(/\s+/g, ' ').slice(0, 200); }
      }
      for (let i = 0; i < 90; i++) { await sleep(1000); if (!tree(child.pid)) break; }
      await sleep(removing ? 8000 : 1000);
      s.processesLeft = tree(child.pid); s.batExit = batExit;
      s.programFolderExists = fs.existsSync(prog);
      s.removerFolders = fs.readdirSync(os.tmpdir()).filter(n => /^FileOrganizer-removal-/.test(n));
      if (!removing && fs.existsSync(prog)) s.diffAfterQuit = diff(before.files, walk(prog));
      if (removing) { s.leftInParent = fs.existsSync(copy.dir) ? Object.keys(walk(copy.dir)) : 'parent gone'; }
      if (s.processesLeft) note('high', label + ': processes left after quit: ' + s.processesLeft);
      if (removing && (s.programFolderExists || s.removerFolders.length)) note('high', label + ': after Quit and remove the program folder or the remover folder is still there');
    }
  } finally { if (browser) await browser.close(); kill(); }
  { const m = /Log file: (.+)/.exec(out); let inLog = null; try { if (m) inLog = (fs.readFileSync(m[1].trim(), 'utf8').match(/Local request error/g) || []).length; } catch (_) {} s.localRequestErrors = { inConsole: (out.match(/Local request error/g) || []).length, inLog }; }
  s.problems = problems;
  if (problems.length) note('low', label + ': page problems: ' + problems.join(' | '));
  return s;
}

(async () => {
  try {
    await getZip();
    const main = extract(MAIN_NAME);
    const short = skip.includes('short') ? null : extract(SHORT_NAME);
    const clm = skip.includes('clm') ? null : extract('clm test');
    await runCopy(main, 'main: start, first page, scan, quit', ['first', ...(skip.includes('scan') ? [] : ['scan']), 'quit']);
    if (!skip.includes('remove')) await runCopy(main, 'main: Quit and remove', ['first', 'remove']);
    if (short) await runCopy(short, 'short: 50% off! (copy)', ['first', 'quit']);
    if (clm) {
      const s = await runCopy(clm, 'Constrained Language (simulated)', [], { clm: true });
      if (!s.started) { const t = String(s.consoleAtFailure || '').replace(/\s+/g, ' ').slice(0, 300); if (/can.t run on this PC/i.test(t)) report.steps['Constrained Language (simulated)'].friendlyMessage = true; else note('medium', 'Constrained Language Mode: the start fails with a raw PowerShell error: ' + t); }
    }
    if (flag('defender')) {
      const mp = path.join(process.env.ProgramFiles, 'Windows Defender', 'MpCmdRun.exe');
      const r = spawnSync(mp, ['-Scan', '-ScanType', '3', '-File', (clm || short || main).dir], { encoding: 'utf8' });
      report.steps.defender = { exit: r.status, output: String(r.stdout || '').replace(/\s+/g, ' ').slice(0, 400) };
      if (r.status !== 0) note('high', 'Defender scan did not finish clean (exit ' + r.status + '): stop and report; do not restore or exclude anything');
    }
  } catch (e) { report.error = String(e.stack || e); }
  finally {
    if (!flag('keep')) for (const n of [MAIN_NAME, SHORT_NAME, 'clm test']) { const d = W + n; if (under(d) && fs.existsSync(d)) { try { fs.rmSync(d, { recursive: true, force: true }); } catch (_) {} } }
    const subst = String(spawnSync('subst', [], { encoding: 'utf8' }).stdout || '').trim();
    report.leftovers = { subst: subst || 'none', removerFolders: fs.readdirSync(os.tmpdir()).filter(n => /^FileOrganizer-removal-/.test(n)), copiesLeft: [MAIN_NAME, SHORT_NAME, 'clm test'].filter(n => fs.existsSync(W + n)) };
    fs.writeFileSync(W + 'report.json', JSON.stringify(report, null, 2));
    console.log(JSON.stringify({ work: W, findings: report.findings, leftovers: report.leftovers, error: report.error }, null, 2));
    console.log('Full report: ' + W + 'report.json');
    process.exit(report.error ? 1 : 0);
  }
})();

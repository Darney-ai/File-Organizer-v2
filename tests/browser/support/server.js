// Starts a PRIVATE copy of the organizer for the browser tests, and keeps it up until Playwright stops this process.
//   1. A fresh run folder under %TEMP%, and a free drive letter (subst, M to Z) pointing at its made-up files, because the
//      organizer never scans AppData. On a drive that is not a fixed drive, removals go to <letter>:\_to_delete, never to the
//      real Recycle Bin.
//   2. A copy of the program files in it, so its settings, Data and Reports stay in that folder.
//   3. Made-up pictures and files in it (make-fixture.ps1).
//   4. The organizer, started with -NoBrowser. It picks a random port and a secret path; the small proxy below answers
//      on the fixed port the tests use and adds the secret path, so the tests can use plain addresses like '/'.
// Never the live organizer, never a real folder, never another drive.
const fs = require('fs');
const path = require('path');
const http = require('http');
const { spawn, spawnSync } = require('child_process');
const { PORT, RUN_INFO, RUN_PREFIX, runParent, freeLetter, releaseLetter, removeRunDir } = require('./common');

// FO_PROGRAM_ROOT: test another checkout or archive of the program (a folder holding Organize-Files.ps1) instead of this one.
const repoRoot = process.env.FO_PROGRAM_ROOT ? path.resolve(process.env.FO_PROGRAM_ROOT) : path.resolve(__dirname, '..', '..', '..');
const parent = runParent();
const runDir = fs.mkdtempSync(path.join(parent, RUN_PREFIX));
const appDir = path.join(runDir, 'app');
const fixtureDir = path.join(runDir, 'fixture');
fs.mkdirSync(appDir);
for (const item of ['Organize-Files.ps1', 'src', 'csharp', 'web']) {
  fs.cpSync(path.join(repoRoot, item), path.join(appDir, item), { recursive: true });
}
// FO_TRIMMED_NAMES=1 adds names ending in a dot (made through \\?\ paths) for the S24 spec; removeRunDir removes them the same way.
const fixtureArgs = ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', path.join(__dirname, 'make-fixture.ps1'), '-Root', fixtureDir].concat(process.env.FO_TRIMMED_NAMES ? ['-WithTrimmed'] : []);
const made = spawnSync('powershell.exe', fixtureArgs, { encoding: 'utf8' });
if (made.status !== 0) { console.error('The fixture could not be made:\n' + made.stdout + made.stderr); cleanup(); process.exit(1); }
console.log(made.stdout.trim());
const letter = freeLetter();
if (!letter) { console.error('No free drive letter between M and Z: the run stops.'); cleanup(); process.exit(1); }
const mapped = spawnSync('subst', [letter + ':', fixtureDir], { encoding: 'utf8' });
if (mapped.status !== 0) { console.error('subst ' + letter + ': failed: ' + mapped.stdout + mapped.stderr); cleanup(); process.exit(1); }
const scanRoot = letter + ':\\';
// A second made-up drive, for moves that cross drives: another empty folder under the run folder, behind its own letter.
const destDir = path.join(runDir, 'second-drive');
fs.mkdirSync(path.join(destDir, 'Sorted'), { recursive: true });
const letter2 = freeLetter();
if (!letter2) { console.error('No second free drive letter between M and Z: the run stops.'); cleanup(); process.exit(1); }
const mapped2 = spawnSync('subst', [letter2 + ':', destDir], { encoding: 'utf8' });
if (mapped2.status !== 0) { console.error('subst ' + letter2 + ': failed: ' + mapped2.stdout + mapped2.stderr); cleanup(); process.exit(1); }

// FO_BIN_HALT=record|empty: a stop after a Recycle Bin halt is in place before the organizer starts (Data\recycle-bin-halt.json of this
// private copy only): a readable record, or an empty (unreadable) one. For the build-3 latch tests.
if (process.env.FO_BIN_HALT) {
  fs.mkdirSync(path.join(appDir, 'Data'), { recursive: true });
  const record = process.env.FO_BIN_HALT === 'empty' ? '' : JSON.stringify({ Id: 'browsertest01', Drive: letter + ':', Item: scanRoot + 'made-up-item.txt', Reason: 'made up for the browser test', At: '2026-12-29 07:00', StillThere: false });
  fs.writeFileSync(path.join(appDir, 'Data', 'recycle-bin-halt.json'), record);
}

// FO_MOVE_RECORD=1: a record of a move to another drive that was cut off, in Data\\moving.json of this private copy before the
// organizer starts. Its source is on a drive letter that does not exist (never a real drive), its target on the second made-up
// drive, so the page shows the "not connected" note and "Forget this move" (S23). Nothing is made at either place.
let moveRecordDrive = null;
if (process.env.FO_MOVE_RECORD) {
  moveRecordDrive = ['K', 'L', 'B', 'A'].find(l => !fs.existsSync(l + ':\\'));
  if (!moveRecordDrive) { console.error('No unused drive letter for the made-up record: the run stops.'); cleanup(); process.exit(1); }
  fs.mkdirSync(path.join(appDir, 'Data'), { recursive: true });
  const rec = { Stage: 'copy', Source: moveRecordDrive + ':\\Made up\\photos', Target: letter2 + ':\\Sorted\\photos', Temp: letter2 + ':\\Sorted\\.photos.copying', TempId: '', Started: '2026-12-29T07:00:00' };
  fs.writeFileSync(path.join(appDir, 'Data', 'moving.json'), JSON.stringify(rec));
}

// FO_CULTURE (for example th-TH) runs the organizer under that culture: dates, numbers and calendars of a PC set up that way.
const script = path.join(appDir, 'Organize-Files.ps1');
const args = process.env.FO_CULTURE
  ? ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', "$c = [Globalization.CultureInfo]'" + process.env.FO_CULTURE + "'; [Globalization.CultureInfo]::DefaultThreadCurrentCulture = $c; [Globalization.CultureInfo]::DefaultThreadCurrentUICulture = $c; [Threading.Thread]::CurrentThread.CurrentCulture = $c; [Threading.Thread]::CurrentThread.CurrentUICulture = $c; & '" + script + "' -NoBrowser"]
  : ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', script, '-NoBrowser'];
const organizer = spawn('powershell.exe', args, { cwd: appDir, windowsHide: true });
let out = '';
// FO_CONSOLE_LOG=<file>: everything the organizer prints is also appended to that file (tools\soak.js counts "Local request error" lines in it).
if (process.env.FO_CONSOLE_LOG) { const keep = d => { try { fs.appendFileSync(process.env.FO_CONSOLE_LOG, d); } catch (_) {} }; organizer.stdout.on('data', keep); organizer.stderr.on('data', keep); }
const target = new Promise((resolve, reject) => {
  const onData = d => { out += d; const m = /Organizer page: http:\/\/127\.0\.0\.1:(\d+)(\/[0-9a-f]+)\//.exec(out); if (m) resolve({ port: Number(m[1]), token: m[2] }); };
  organizer.stdout.on('data', onData);
  organizer.stderr.on('data', d => { out += d; });
  organizer.on('exit', code => reject(new Error('The organizer stopped (' + code + '):\n' + out)));
  setTimeout(() => reject(new Error('The organizer gave no address in 60 s:\n' + out)), 60000);
});

function cleanup() {
  try { if (organizer && organizer.pid) spawnSync('taskkill', ['/PID', String(organizer.pid), '/T', '/F']); } catch (_) {}
  try { if (typeof letter2 !== 'undefined' && letter2) releaseLetter(letter2, destDir); } catch (_) {}
  try { if (typeof letter !== 'undefined') releaseLetter(letter, fixtureDir); } catch (_) {}
  removeRunDir(runDir);
}
for (const sig of ['SIGINT', 'SIGTERM', 'SIGBREAK']) process.on(sig, () => { cleanup(); process.exit(0); });
process.on('exit', cleanup);

target.then(({ port, token }) => {
  fs.writeFileSync(RUN_INFO, JSON.stringify({ runDir, fixtureDir, letter, scanRoot, letter2, destDir, moveRecordDrive, organizerPid: organizer.pid, organizerPort: port, token }, null, 2));
  const proxy = http.createServer((req, res) => {
    // The page asks for '/' and '/api/...'; the organizer wants its secret path in front of them.
    const url = req.url.startsWith(token + '/') || req.url === token ? req.url : token + (req.url === '/' ? '/' : req.url);
    const up = http.request({ host: '127.0.0.1', port, path: url, method: req.method, headers: { ...req.headers, host: '127.0.0.1:' + port, connection: 'close' }, agent: false }, r => { res.writeHead(r.statusCode, r.headers); r.pipe(res); });
    up.on('error', e => { res.writeHead(502); res.end(String(e)); });
    req.pipe(up);
  });
  proxy.on('error', e => { console.error('The proxy could not listen on port ' + PORT + ': ' + e.message); cleanup(); process.exit(1); });
  proxy.listen(PORT, '127.0.0.1', () => console.log('Private organizer on http://127.0.0.1:' + PORT + '/ (organizer port ' + port + ')'));
}).catch(e => { console.error(String(e)); cleanup(); process.exit(1); });

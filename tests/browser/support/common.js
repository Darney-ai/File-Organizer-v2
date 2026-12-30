const fs = require('fs');
const path = require('path');
// A port only these tests use. The live organizer picks random ports; this is not one it would hold on purpose.
exports.PORT = 47731;
exports.RUN_INFO = path.join(__dirname, '..', '.run', 'info.json');
exports.RUN_PREFIX = 'fo-browser-tests-';
fs.mkdirSync(path.dirname(exports.RUN_INFO), { recursive: true });
// The run folder lives under %TEMP%, like the Pester suite's test folders. The organizer never scans AppData, so the made-up
// folder is given to it as a drive letter (subst): that also makes every removal go to <letter>:\_to_delete, never to the
// real Recycle Bin.
exports.runParent = () => require('os').tmpdir();
// Only a folder this suite made may be deleted: right parent, right name prefix.
exports.safeToDelete = dir => {
  const p = path.resolve(String(dir || ''));
  const parent = path.resolve(exports.runParent());
  return path.dirname(p).toLowerCase() === parent.toLowerCase() && path.basename(p).startsWith(exports.RUN_PREFIX);
};
exports.readInfo = () => JSON.parse(fs.readFileSync(exports.RUN_INFO, 'utf8'));
// Every file under a folder.
exports.listFiles = (dir, out = []) => { for (const e of fs.readdirSync(dir, { withFileTypes: true })) { const p = path.join(dir, e.name); if (e.isDirectory()) exports.listFiles(p, out); else out.push(p); } return out; };
// What is parked in _to_delete at the root of the test drive letter (names only).
exports.parkedNames = scanRoot => { try { return fs.readdirSync(path.join(scanRoot, '_to_delete')); } catch (_) { return []; } };
const { spawnSync } = require('child_process');
// The free subst letter to use, M to Z (the Pester suite's range), highest first; none if all are taken.
exports.freeLetter = () => {
  const used = String(spawnSync('subst', [], { encoding: 'utf8' }).stdout || '').toUpperCase();
  for (const l of 'ZYXWVUTSRQPONM') { if (!fs.existsSync(l + ':\\') && !used.includes(l + ':\\')) return l; }
  return null;
};
// Removes the letter, only when it still points at the folder this suite mapped.
exports.releaseLetter = (letter, dir) => {
  if (!letter) return;
  const out = String(spawnSync('subst', [], { encoding: 'utf8' }).stdout || '').toLowerCase();
  if (out.includes(letter.toLowerCase() + ':\\: => ' + path.resolve(dir).toLowerCase())) spawnSync('subst', [letter + ':', '/d']);
};
// Removes a run folder this suite made: links first, each on its own and without following it, then the rest.
exports.removeRunDir = dir => {
  if (!exports.safeToDelete(dir) || !fs.existsSync(dir)) return;
  const unlinkLinks = d => { for (const e of fs.readdirSync(d, { withFileTypes: true })) { const p = path.join(d, e.name); const st = fs.lstatSync(p); if (st.isSymbolicLink()) fs.unlinkSync(p); else if (st.isDirectory()) unlinkLinks(p); } };
  try { unlinkLinks(dir); fs.rmSync(dir, { recursive: true, force: true }); } catch (_) {}
  // Names ending in a dot or a space (S24's made-up files) are removed through the \\?\ form too, if a plain removal left any.
  if (fs.existsSync(dir)) spawnSync('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', "[IO.Directory]::Delete('\\\\?\\' + $env:FO_RM_DIR, $true)"], { encoding: 'utf8', env: { ...process.env, FO_RM_DIR: dir } });
};
// The files the removal test moved to _to_delete, one entry per browser: {browser, rel}. zz-nothing-removed expects exactly these.
exports.REMOVED_FILE = path.join(path.dirname(exports.RUN_INFO), 'removed.json');
// What a drive's Recycle Bin holds now: {items, bytes}. Read only (SHQueryRecycleBinW): nothing is opened, emptied or restored.
exports.readBin = (root = 'C:\\') => {
  const r = spawnSync('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', path.join(__dirname, 'bin-query.ps1'), '-Root', root], { encoding: 'utf8' });
  const m = /^(\d+) (\d+)\s*$/.exec(String(r.stdout || '').trim());
  if (!m) throw new Error('The Recycle Bin of ' + root + ' could not be read: ' + String(r.stdout || r.stderr).trim());
  return { items: Number(m[1]), bytes: Number(m[2]) };
};

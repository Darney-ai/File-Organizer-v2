// Runs once at the end: stops the private organizer, removes the drive letter, then the run folder (only one this suite made).
const fs = require('fs');
const { spawnSync } = require('child_process');
const { RUN_INFO, readInfo, releaseLetter, removeRunDir } = require('./common');
module.exports = async () => {
  let info; try { info = readInfo(); } catch (_) { return; }
  try { spawnSync('taskkill', ['/PID', String(info.organizerPid), '/T', '/F']); } catch (_) {}
  await new Promise(r => setTimeout(r, 1000));
  releaseLetter(info.letter2, info.destDir);
  releaseLetter(info.letter, info.fixtureDir);
  removeRunDir(info.runDir);
  try { fs.rmSync(RUN_INFO, { force: true }); fs.rmSync(require('./common').REMOVED_FILE, { force: true }); } catch (_) {}
};

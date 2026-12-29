// Runs once after the private organizer is up: starts a scan of the made-up folder and waits for its results.
const { request } = require('@playwright/test');
const fs = require('fs');
const path = require('path');
const { PORT, RUN_INFO, readInfo, listFiles, parkedNames, REMOVED_FILE } = require('./common');
module.exports = async () => {
  const info = readInfo();
  // What the made-up folder holds now, and what is parked at the drive's root: the last test compares.
  info.fileCount = listFiles(info.fixtureDir).length;
  info.parkedBefore = parkedNames(info.scanRoot);
  fs.writeFileSync(RUN_INFO, JSON.stringify(info, null, 2));
  fs.rmSync(REMOVED_FILE, { force: true });
  const api = await request.newContext({ baseURL: 'http://127.0.0.1:' + PORT });
  const r = await api.post('/api/scan', { data: { paths: [info.scanRoot], resume: false, duplicatesOnly: false } });
  if (!r.ok()) throw new Error('The scan could not start: ' + r.status() + ' ' + await r.text());
  const deadline = Date.now() + 120000;
  for (;;) {
    const s = await (await api.get('/api/state')).json();
    if (s.Scanned) break;
    if (Date.now() > deadline) throw new Error('The scan did not finish in 120 s');
    await new Promise(res => setTimeout(res, 500));
  }
  await api.dispose();
};

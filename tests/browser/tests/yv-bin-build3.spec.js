const { test, expect } = require('@playwright/test');
const fs = require('fs');
const path = require('path');
const { openDuplicates, filterCategory, showAllRows, rescan } = require('../support/helpers');
const { readInfo, listFiles, REMOVED_FILE, readBin } = require('../support/common');

// Step S12 build 3 on the made-up drives (subst letters: no Recycle Bin of their own, so nothing can reach the real one).
// 1. UseToDeleteFolder off: an item that fits neither the Recycle Bin nor _to_delete stays where it is, said with its reason.
//    (The pause that asks Try again / Skip / Stop needs a Recycle Bin that is readable and too full; a made-up drive has none, so
//    that dialog is not reachable here: the page tests and the Pester suite hold it.)
// 2. The latch: run with FO_BIN_HALT=record (or =empty, an unreadable record) so Data\recycle-bin-halt.json is in the private
//    copy's Data folder before the organizer starts. The banner shows on every screen, a removal goes to _to_delete, and
//    "I checked the Recycle Bin" lifts it and deletes the record, with the lift line in the log. Without the variable, those
//    tests are skipped. The stop is lifted by the test, so run it once per browser, each run with its own fresh organizer:
//    FO_BIN_HALT=record npx.cmd playwright test yv-bin --project=edge, then --project=chrome (and the same with =empty).
// C:'s Recycle Bin is read (read only) around each removal and must not change.
// @pending: needs S12 build 3. Until then: npx.cmd playwright test --grep-invert @pending
// "could not go to the Recycle Bin" (a left-alone line) is not a promise; "go to the Recycle Bin" alone is.
const NEVER = /(?<!not )go to the Recycle Bin|fit in the Recycle Bin/;
const below = (dir, p) => path.relative(dir, p).split(path.sep).join('/');
const outside = (fixture, files) => files.filter(f => !below(fixture, f).startsWith('_to_delete/'));
const logText = info => {
  const dir = path.join(info.runDir, 'app', 'Reports');
  const logs = fs.existsSync(dir) ? fs.readdirSync(dir).filter(f => /^FileOrganizer-.*\.log$/.test(f)) : [];
  return logs.map(f => fs.readFileSync(path.join(dir, f), 'utf8')).join('\n');
};
const settingsFile = info => path.join(info.runDir, 'app', 'Organize-Files.settings.json');
const haltFile = info => path.join(info.runDir, 'app', 'Data', 'recycle-bin-halt.json');

// One Documents .txt copy ticked alone on the Duplicates page, then the Final summary of the removal.
const tickOne = async page => {
  await openDuplicates(page);
  await filterCategory(page, 'Documents');
  await showAllRows(page);
  await page.getByRole('button', { name: 'Untick all', exact: true }).click();
  const rows = page.locator('#content tbody tr').filter({ has: page.locator('input[type=checkbox]') });
  const names = await rows.evaluateAll(rs => rs.map(r => { const nm = r.querySelector('td.name-cell .nm'); return nm ? nm.innerText.trim() : ''; }));
  let idx = names.findIndex(n => /^note-\d+\.txt$/.test(n));
  if (idx < 0) idx = names.findIndex(n => /\.txt$/.test(n));
  expect(idx, 'a file row (a .txt) is in Documents').toBeGreaterThanOrEqual(0);
  await rows.nth(idx).locator('input[type=checkbox]').check();
  await page.getByRole('button', { name: /Move selected to Recycle Bin/ }).first().click();
  const box = page.locator('#modalBox');
  await expect(box.getByRole('heading', { name: /Final summary/ })).toBeVisible();
  return { box, fileName: names[idx] };
};
const afterScan = async (page, request, box, scanId) => {
  await box.getByRole('button', { name: 'Scan again' }).click();
  await expect.poll(async () => { const s = await (await request.get('/api/state')).json(); return s.Scanned && s.ScanId !== scanId; }, { timeout: 120000, intervals: [500] }).toBe(true);
};

test.describe('Recycle Bin safety, build 3: _to_delete off @pending', () => {
  test('an item that fits neither bin nor _to_delete stays, with the reason, and no question is asked', async ({ page, request }, testInfo) => {
    test.skip(!!process.env.FO_BIN_HALT, 'a latch is in place in this run');
    const info = readInfo(), fixture = info.fixtureDir, file = settingsFile(info);
    const original = fs.existsSync(file) ? fs.readFileSync(file, 'utf8') : null;
    try {
      const json = original ? JSON.parse(original.replace(/^\uFEFF/, '')) : {};
      json.UseToDeleteFolder = false;
      fs.writeFileSync(file, JSON.stringify(json, null, 2));
      await rescan(request);   // the settings are read again before a scan
      const before = outside(fixture, listFiles(fixture));
      const parkedBefore = listFiles(fixture).filter(f => below(fixture, f).startsWith('_to_delete/'));
      const { box, fileName } = await tickOne(page);
      const lines = box.locator('#binLines');
      await expect(lines).toBeVisible();
      const lineText = (await lines.innerText()).replace(/\s+/g, ' ');
      testInfo.annotations.push({ type: 'bin line with _to_delete off', description: lineText });
      expect(lineText, 'no promise of the Recycle Bin').not.toMatch(NEVER);
      expect(lineText, 'no _to_delete either').not.toContain('_to_delete');
      const binBefore = readBin('C:\\');
      const scanId = (await (await request.get('/api/state')).json()).ScanId;
      await box.getByRole('button', { name: 'Confirm: move to Recycle Bin' }).click();
      await expect(box.getByRole('heading', { name: 'Done' })).toBeVisible({ timeout: 60000 });
      expect(await page.locator('#binPause').count(), 'no question is asked on a drive with no Recycle Bin to wait for').toBe(0);
      testInfo.annotations.push({ type: 'Done text', description: (await box.innerText()).replace(/\s+/g, ' ').slice(0, 400) });
      await expect(box).toContainText(/0 moved to the Recycle Bin, 1 left alone/);
      expect(readBin('C:\\'), 'C: Recycle Bin before Confirm and after Done: STOP and report both readings if it grew').toEqual(binBefore);
      await afterScan(page, request, box, scanId);
      const after = outside(fixture, listFiles(fixture));
      expect(after.sort(), 'every file is where it was').toEqual(before.sort());
      expect(listFiles(fixture).filter(f => below(fixture, f).startsWith('_to_delete/')), 'nothing more parked').toEqual(parkedBefore);
      expect(fileName).toBeTruthy();
    } finally {
      if (original !== null) fs.writeFileSync(file, original); else fs.rmSync(file, { force: true });
      await rescan(request);
    }
  });
});

test.describe('Recycle Bin safety, build 3: the stop (latch) @pending', () => {
  test.skip(!process.env.FO_BIN_HALT, 'run with FO_BIN_HALT=record (or empty) to put a stop in place before the organizer starts');

  test('the banner shows on every screen, a removal goes to _to_delete, and the button lifts the stop', async ({ page, request }, testInfo) => {
    const info = readInfo(), fixture = info.fixtureDir;
    const empty = process.env.FO_BIN_HALT === 'empty';
    expect(fs.existsSync(haltFile(info)), 'the record is in place').toBe(true);
    const banner = page.locator('#binHaltBanner');
    const showsBanner = async label => {
      await expect(banner, 'the banner shows on ' + label).toBeVisible();
      await expect(banner).toContainText('Nothing goes to the Recycle Bin for now.');
    };
    await page.goto('/');
    await expect(page.locator('#results')).toBeVisible();
    await showsBanner('the results');
    testInfo.annotations.push({ type: 'banner', description: (await banner.innerText()).replace(/\s+/g, ' ') });
    if (empty) await expect(banner).toContainText('A stop from before is kept, but');
    else {
      await expect(banner).toContainText('made-up-item.txt');
      await expect(banner).toContainText('the originals of what you move to another drive, go to _to_delete or stay where they are');
    }
    for (const view of ['Duplicates', 'Needs your choice', 'Documents', 'Pictures', 'Review & move', 'Not touched']) {
      const item = page.locator('#nav .nav-item').filter({ has: page.locator('.nav-label', { hasText: new RegExp('^' + view.replace(/[&]/g, '\\&') + '$') }) }).first();
      if (!(await item.count())) continue;
      await item.click();
      await showsBanner(view);
    }
    // A removal while it is in place: _to_delete, never the Recycle Bin.
    const before = outside(fixture, listFiles(fixture));
    const { box, fileName } = await tickOne(page);
    const lines = box.locator('#binLines');
    if (await lines.count()) {
      const t = (await lines.innerText()).replace(/\s+/g, ' ');
      testInfo.annotations.push({ type: 'bin line with the stop in place', description: t });
      expect(t, 'no promise of the Recycle Bin').not.toMatch(NEVER);
    }
    const binBefore = readBin('C:\\');
    const scanId = (await (await request.get('/api/state')).json()).ScanId;
    await box.getByRole('button', { name: 'Confirm: move to Recycle Bin' }).click();
    await expect(box.getByRole('heading', { name: 'Done' })).toBeVisible({ timeout: 60000 });
    await expect(box).toContainText(/0 moved to the Recycle Bin, 1 moved to _to_delete/);
    expect(readBin('C:\\'), 'C: Recycle Bin before Confirm and after Done: STOP and report both readings if it grew').toEqual(binBefore);
    await afterScan(page, request, box, scanId);
    const after = outside(fixture, listFiles(fixture));
    const gone = before.filter(f => !after.includes(f));
    expect(gone.length, 'exactly one file left its place').toBe(1);
    expect(path.basename(gone[0])).toBe(fileName);
    const rel = below(fixture, gone[0]);
    expect(listFiles(fixture).filter(f => below(fixture, f).startsWith('_to_delete/')).map(f => below(fixture, f).replace(/^_to_delete\/[^/]+\//, '')), 'it is the one parked').toContain(rel);
    const all = fs.existsSync(REMOVED_FILE) ? JSON.parse(fs.readFileSync(REMOVED_FILE, 'utf8')) : [];
    all.push({ browser: testInfo.project.name, rel });
    fs.writeFileSync(REMOVED_FILE, JSON.stringify(all, null, 2));
    // Still there after the removal, then lifted by the button.
    await showsBanner('the page after the removal');
    await banner.getByRole('button', { name: 'I checked the Recycle Bin' }).click();
    await expect(banner, 'the banner is gone').toBeHidden();
    await expect.poll(() => fs.existsSync(haltFile(info)), { message: 'the record is deleted', timeout: 15000 }).toBe(false);
    expect(logText(info), 'the log has the lift line').toMatch(/The Recycle Bin stop was lifted on the page/);
    // And it stays lifted after a reload.
    await page.reload();
    await expect(page.locator('#results')).toBeVisible();
    await expect(banner).toBeHidden();
  });
});

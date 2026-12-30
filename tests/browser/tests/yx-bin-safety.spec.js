const { test, expect } = require('@playwright/test');
const fs = require('fs');
const path = require('path');
const { openDuplicates, filterCategory, showAllRows } = require('../support/helpers');
const { readInfo, listFiles, REMOVED_FILE, readBin } = require('../support/common');

// Step S12 build 2: one checked Recycle Bin call, the margin, and a line per drive in both Final summaries and in the log.
// The made-up folder is behind a subst letter, a drive with no Recycle Bin of its own: every removal and move there must park in
// <letter>:\_to_delete, and nothing may ever reach the Recycle Bin call. The tests read only what the page and the log say, and
// move one file, inside the made-up folder.
// SAFETY: if a bin line says "go to the Recycle Bin" for the made-up drive, the tests fail before anything is confirmed.
// @pending: runs once S12 (bin-safety-2-3) is on main. Until then: npx.cmd playwright test --grep-invert @pending
const below = (dir, p) => path.relative(dir, p).split(path.sep).join('/');
const outside = (fixture, files) => files.filter(f => !below(fixture, f).startsWith('_to_delete/'));
const logText = info => {
  const dir = path.join(info.runDir, 'app', 'Reports');
  const logs = fs.existsSync(dir) ? fs.readdirSync(dir).filter(f => /^FileOrganizer-.*\.log$/.test(f)) : [];
  return logs.map(f => fs.readFileSync(path.join(dir, f), 'utf8')).join('\n');
};
// "could not go to the Recycle Bin" (a left-alone line) is not a promise; "go to the Recycle Bin" alone is.
const NEVER = /(?<!not )go to the Recycle Bin|fit in the Recycle Bin/;

test.describe('Recycle Bin safety, build 2 @pending', () => {
  test('the removal\'s Final summary says the made-up drive parks in _to_delete', async ({ page }) => {
    const info = readInfo();
    await openDuplicates(page);
    await page.getByRole('button', { name: /Move selected to Recycle Bin/ }).first().click();
    const box = page.locator('#modalBox');
    await expect(box.getByRole('heading', { name: /Final summary/ })).toBeVisible();
    const lines = box.locator('#binLines');
    await expect(lines, 'the summary has a Recycle Bin line per drive').toBeVisible();
    const text = await lines.innerText();
    expect(text, 'a line names the made-up drive').toContain(info.letter + ':');
    expect(text, 'and says the files are moved to _to_delete').toContain(info.letter + ':\\_to_delete');
    expect(text, 'nothing is said to go to the Recycle Bin').not.toMatch(NEVER);
    await box.getByRole('button', { name: 'Cancel' }).click();
    await expect(page.locator('#modal')).toBeHidden();
  });

  test('the moves\' Final summary never sends anything to the Recycle Bin on the made-up drive', async ({ page }) => {
    await page.goto('/');
    await expect(page.locator('#results')).toBeVisible();
    await page.locator('#nav .nav-item', { hasText: 'Review & move' }).first().click();
    const button = page.getByRole('button', { name: /Final summary of/ });
    if (!(await button.count()) || !(await button.first().isEnabled())) test.skip(true, 'the plan has no move to confirm in this fixture');
    await button.first().click();
    const box = page.locator('#modalBox');
    await expect(box.getByRole('heading', { name: /Final summary: move/ })).toBeVisible();
    // Moves on one drive go by rename and need no Recycle Bin; if the summary has bin lines, none may promise the Recycle Bin here.
    const lines = box.locator('#binLines');
    if (await lines.count()) expect(await lines.innerText(), 'no promise of the Recycle Bin').not.toMatch(NEVER);
    await box.getByRole('button', { name: 'Back' }).click();
    await expect(page.locator('#modal')).toBeHidden();
  });

  test('one removal parks in _to_delete, says 0 moved to the Recycle Bin, and the log shows no Recycle call', async ({ page, request }, testInfo) => {
    const info = readInfo(), fixture = info.fixtureDir;
    const before = outside(fixture, listFiles(fixture));
    await openDuplicates(page);
    await filterCategory(page, 'Documents');
    await showAllRows(page);
    await page.getByRole('button', { name: 'Untick all' }).click();
    const rows = page.locator('#content tbody tr').filter({ has: page.locator('input[type=checkbox]') });
    const names = await rows.evaluateAll(rs => rs.map(r => { const nm = r.querySelector('td.name-cell .nm'); return nm ? nm.innerText.trim() : ''; }));
    let idx = names.findIndex(n => /^note-\d+\.txt$/.test(n));
    if (idx < 0) idx = names.findIndex(n => /\.txt$/.test(n));
    expect(idx, 'a file row (a .txt) is in Documents').toBeGreaterThanOrEqual(0);
    const fileName = names[idx];
    await rows.nth(idx).locator('input[type=checkbox]').check();
    await page.getByRole('button', { name: /Move selected to Recycle Bin/ }).first().click();
    const box = page.locator('#modalBox');
    await expect(box.getByRole('heading', { name: /Final summary/ })).toBeVisible();
    await expect(box).toContainText(fileName);
    const lines = box.locator('#binLines');
    await expect(lines).toBeVisible();
    const lineText = await lines.innerText();
    expect(lineText, 'the bin line for the made-up drive says _to_delete').toContain(info.letter + ':\\_to_delete');
    expect(lineText, 'and does not promise the Recycle Bin').not.toMatch(NEVER);   // stop here, before confirming, if it did
    testInfo.annotations.push({ type: 'bin line for the made-up drive', description: lineText.replace(/\s+/g, ' ') });
    // C: holds the folder behind the made-up drive, so C:'s Recycle Bin is the real one this removal could reach. Read only.
    const binBefore = readBin('C:\\');
    const scanId = (await (await request.get('/api/state')).json()).ScanId;
    await box.getByRole('button', { name: 'Confirm: move to Recycle Bin' }).click();
    await expect(box.getByRole('heading', { name: 'Done' })).toBeVisible({ timeout: 60000 });
    const binAfter = readBin('C:\\');
    expect(binAfter, 'C: Recycle Bin reading before Confirm and after Done: STOP and report both readings if it grew').toEqual(binBefore);
    await expect(box).toContainText(/0 moved to the Recycle Bin, 1 moved to _to_delete on their own drive/);
    await expect(box, 'nothing halted').not.toContainText('Stopped');
    await box.getByRole('button', { name: 'Scan again' }).click();
    await expect.poll(async () => { const s = await (await request.get('/api/state')).json(); return s.Scanned && s.ScanId !== scanId; }, { timeout: 120000, intervals: [500] }).toBe(true);

    // The disk: that file, and only that file, is under _to_delete\<time>\ at its own path.
    const after = outside(fixture, listFiles(fixture));
    const gone = before.filter(f => !after.includes(f));
    expect(gone.length, 'exactly one file left its place').toBe(1);
    expect(path.basename(gone[0])).toBe(fileName);
    expect(after.filter(f => !before.includes(f)), 'nothing new outside _to_delete').toEqual([]);
    const rel = below(fixture, gone[0]);
    const parked = listFiles(fixture).filter(f => below(fixture, f).startsWith('_to_delete/')).map(f => below(fixture, f).replace(/^_to_delete\/[^/]+\//, ''));
    expect(parked.filter(p => p === rel).length, 'it is parked at its own path').toBe(1);

    const all = fs.existsSync(REMOVED_FILE) ? JSON.parse(fs.readFileSync(REMOVED_FILE, 'utf8')) : [];   // recorded first, so zz still agrees if a check below fails
    all.push({ browser: testInfo.project.name, rel });
    fs.writeFileSync(REMOVED_FILE, JSON.stringify(all, null, 2));

    // The log: the bin line for the drive, the finish with 0 to the Recycle Bin, and no sign of the Recycle call or a halt.
    const log = logText(info);
    expect(log, 'the log has the bin line').toContain('Recycle Bin, ' + info.letter + ':');
    expect(log).toMatch(/Removing duplicates finished: 0 moved to the Recycle Bin, 1 moved to _to_delete/);
    expect(log, 'the Recycle Bin never grew, so no check of its growth ran or failed').not.toMatch(/did not grow|Windows did not move it|may have been deleted for good/);
    expect(log.split('\n').filter(l => /Recycle Bin, /.test(l)).join('\n'), 'no bin line promises the Recycle Bin').not.toMatch(NEVER);
  });
});

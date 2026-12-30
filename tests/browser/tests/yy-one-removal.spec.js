const { test, expect } = require('@playwright/test');
const fs = require('fs');
const path = require('path');
const { openDuplicates, filterCategory, showAllRows } = require('../support/helpers');
const { readInfo, listFiles, REMOVED_FILE, readBin } = require('../support/common');

// The one real removal of the suite (the Documents category page is a new place to remove from). Only the made-up folder behind
// the test drive letter: a drive without a Recycle Bin, so the file goes to <letter>:\_to_delete\<time>\<path below the drive>.
// Runs near the end (the file name sorts before zz-nothing-removed). Each browser removes one more file; the file it removed
// is written to .run/removed.json, which zz-nothing-removed checks: nothing else may be gone.
// @pending: needs S10 (category pages with their duplicates): "npx.cmd playwright test --grep-invert @pending" skips it.
const below = (dir, p) => path.relative(dir, p).split(path.sep).join('/');
const outside = (fixture, files) => files.filter(f => !below(fixture, f).startsWith('_to_delete/'));

test.describe('one removal from a category page @pending', () => {
  test('one Documents copy goes to _to_delete; its kept copy and the ticked Music copy stay', async ({ page, request }, testInfo) => {
    const info = readInfo(), fixture = info.fixtureDir;
    const before = outside(fixture, listFiles(fixture));

    // A Music copy is ticked on the Duplicates page (it must not be removed from the Documents page).
    await openDuplicates(page);
    await filterCategory(page, 'Music');
    await showAllRows(page);
    const musicTicked = await page.locator('#content tbody tr').evaluateAll(rows => rows.filter(r => { const c = r.querySelector('input[type=checkbox]'); return c && c.checked; }).length);
    expect(musicTicked, 'a Music copy is ticked').toBeGreaterThan(0);

    // On Documents: nothing ticked here, then exactly one file copy.
    await page.locator('#nav .nav-item').filter({ has: page.locator('.nav-label', { hasText: /^Documents$/ }) }).first().click();
    await expect(page.locator('#catDups h3')).toContainText('Duplicates in Documents');
    await page.locator('#catDups').getByRole('button', { name: 'Untick all' }).click();
    const rows = page.locator('#catDups tbody tr').filter({ has: page.locator('input[type=checkbox]') });
    const names = await rows.evaluateAll(rs => rs.map(r => { const nm = r.querySelector('td.name-cell .nm'); return nm ? nm.innerText.trim() : ''; }));
    const idx = (() => { let i = names.findIndex(n => /^note-\d+\.txt$/.test(n)); if (i < 0) i = names.findIndex(n => /\.txt$/.test(n)); return i; })();
    expect(idx, 'a file row (a .txt) is on the Documents page').toBeGreaterThanOrEqual(0);
    const fileName = names[idx];
    await rows.nth(idx).locator('input[type=checkbox]').check();
    expect(await rows.evaluateAll(rs => rs.filter(r => r.querySelector('input[type=checkbox]').checked).length), 'exactly one copy is ticked here').toBe(1);

    // The Final summary lists that one copy, and says the Music copies are not removed now.
    await page.getByRole('button', { name: /Move selected to Recycle Bin/ }).first().click();
    const box = page.locator('#modalBox');
    await expect(box.getByRole('heading', { name: /Final summary/ })).toBeVisible();
    await expect(box).toContainText(fileName);
    await expect(box).toContainText(/more ticked cop(y is|ies are) in other categories or in rows the filters hide/);
    await expect(box).not.toContainText(/\.mp3|\.jpg/);
    const binBefore = readBin('C:\\');   // read only: the real Recycle Bin of C: must not change
    const stateBefore = (await (await request.get('/api/state')).json()).ScanId;
    await box.getByRole('button', { name: 'Confirm: move to Recycle Bin' }).click();
    await expect(box.getByRole('heading', { name: 'Done' })).toBeVisible({ timeout: 60000 });
    await expect(box).toContainText(/0 moved to the Recycle Bin, 1 moved to _to_delete on their own drive/);
    expect(readBin('C:\\'), 'C: Recycle Bin before Confirm and after Done: STOP and report both readings if it grew').toEqual(binBefore);
    await box.getByRole('button', { name: 'Scan again' }).click();
    await expect.poll(async () => { const s = await (await request.get('/api/state')).json(); return s.Scanned && s.ScanId !== stateBefore; }, { timeout: 120000, intervals: [500] }).toBe(true);

    // On the disk: one file is gone from its place, now under _to_delete; the rest, the kept copy and every Music file included, is still there.
    const after = outside(fixture, listFiles(fixture));
    const gone = before.filter(f => !after.includes(f)), added = after.filter(f => !before.includes(f));
    expect(added, 'no new file appeared outside _to_delete').toEqual([]);
    expect(gone.length, 'exactly one file left its place').toBe(1);
    expect(path.basename(gone[0]), 'it is the ticked copy').toBe(fileName);
    expect(before.filter(f => path.basename(f) === fileName).length - 1, 'its kept copy is still in place').toBe(after.filter(f => path.basename(f) === fileName).length);
    expect(after.filter(f => /\.(mp3)$/.test(f)).length, 'no song moved').toBe(before.filter(f => /\.(mp3)$/.test(f)).length);
    const parked = listFiles(fixture).filter(f => below(fixture, f).startsWith('_to_delete/'));
    const rel = below(fixture, gone[0]);
    const mine = parked.filter(f => below(fixture, f).replace(/^_to_delete\/[^/]+\//, '') === rel);
    expect(mine.length, 'the file is under _to_delete\\<time>\\ at its own path').toBe(1);
    const all = fs.existsSync(REMOVED_FILE) ? JSON.parse(fs.readFileSync(REMOVED_FILE, 'utf8')) : [];
    all.push({ browser: testInfo.project.name, rel });
    fs.writeFileSync(REMOVED_FILE, JSON.stringify(all, null, 2));
  });
});

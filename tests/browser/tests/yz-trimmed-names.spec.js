const { test, expect } = require('@playwright/test');
const fs = require('fs');
const path = require('path');
const crypto = require('crypto');
const { openDuplicates, filterCategory, showAllRows, rescan, dupRows } = require('../support/helpers');
const { readInfo, listFiles, REMOVED_FILE, readBin } = require('../support/common');

// S24: a name ending in a dot or a space is read by Windows as its sibling ("a.jpg." opens "a.jpg"). Such a name is left out of
// the scan with a reason, and is never opened, compared, moved or removed. On main the scan made "Odd\a.jpg." and "Odd\a.jpg" one
// duplicate row and ticked the plain file.
// The made-up files are made (make-fixture.ps1 -WithTrimmed) and removed (the run folder's removal) only through \\?\ paths.
// They are in the fixture only when FO_TRIMMED_NAMES=1 is set, because on a build without S24 they make false rows that other specs
// would trip on: FO_TRIMMED_NAMES=1 npx.cmd playwright test yz-trimmed zz-nothing
// @pending: needs S24. When S24 is merged, make the fixture's -WithTrimmed the default and drop this switch.
const below = (dir, p) => path.relative(dir, p).split(path.sep).join('/');
const REASON = "Name ends in a dot or a space, which Windows drops: opening it could reach another item (such as 'a.jpg' for 'a.jpg.'), so it is not compared, moved or removed";
const ODD = ['Odd/a.jpg.', 'Odd/a.jpg', 'Dot./b.jpg', 'Dot/b.jpg', 'Lone./f.jpg'];
const sha = p => crypto.createHash('sha256').update(fs.readFileSync(p)).digest('hex');

test.describe('names ending in a dot or a space @pending', () => {
  test.skip(!process.env.FO_TRIMMED_NAMES, 'run with FO_TRIMMED_NAMES=1 to put the made-up names in the fixture');

  test('they are left out with the reason, in no duplicate row, and one removal elsewhere still works', async ({ page, request }, testInfo) => {
    const info = readInfo(), fixture = info.fixtureDir, root = info.scanRoot;
    const hashesBefore = Object.fromEntries(ODD.map(r => [r, sha(path.join(fixture, ...r.split('/')))]));
    expect(hashesBefore['Odd/a.jpg.'], 'the twins hold different text').not.toBe(hashesBefore['Odd/a.jpg']);
    expect(hashesBefore['Dot./b.jpg'], 'the Dot pair holds the same file twice').toBe(hashesBefore['Dot/b.jpg']);
    const before = listFiles(fixture).filter(f => !below(fixture, f).startsWith('_to_delete/'));

    await rescan(request);
    const state = await (await request.get('/api/state')).json();

    // Left out, each with the reason (a folder once, the files of a folder in one line of their own).
    const left = (state.Skipped || []).filter(s => s.Reason === REASON);
    const leftPaths = left.map(s => s.Path.replace(/\//g, '\\')).sort();
    for (const p of [root + 'Odd\\a.jpg.', root + 'Dot.', root + 'Lone.']) expect(leftPaths, 'left out: ' + p).toContain(p);
    expect(left.find(s => s.Path === root + 'Odd\\a.jpg.').Name, 'listed under its own name').toBe('a.jpg.');
    expect((state.Skipped || []).filter(s => /^(a\.jpg|Dot|Lone|Odd)$/.test(s.Name)).length, 'the plain twins are not left out').toBe(0);
    testInfo.annotations.push({ type: 'left out', description: leftPaths.join(' | ') });

    // Odd holds one: nothing in or of Odd is offered for a move.
    const oddItems = (state.Items || []).filter(i => i.Path === root + 'Odd' || i.Path.startsWith(root + 'Odd\\'));
    for (const i of oddItems) {
      expect(['blocked', 'stay'], 'Odd cannot be moved: ' + i.Path + ' is ' + i.Status).toContain(i.Status);
      expect(i.Reason, 'and says why').toContain('Holds a name ending in a dot or a space');
    }
    testInfo.annotations.push({ type: 'Odd items', description: oddItems.map(i => `${i.Path}: ${i.Status}: ${i.Reason}`).join(' | ') || 'none (Odd is not an item of this scan)' });

    // No duplicate row names either twin (neither a.jpg nor a.jpg., neither Dot nor Dot.), on the Duplicates page.
    await openDuplicates(page);
    await showAllRows(page);
    const rows = await dupRows(page);
    for (const r of rows) expect(r.text, 'no duplicate row holds a trimmed name or its twin').not.toMatch(/\ba\.jpg\b|\bb\.jpg\b|\bf\.jpg\b|\bOdd\b|\bDot\.?(\s|$)|\bLone\b/);
    await expect(page.locator('#content')).not.toContainText(/Odd\\a\.jpg|\bDot\.?\\b\.jpg/);

    // The Not touched list shows each, word for word.
    await page.locator('#nav .nav-item', { hasText: 'Not touched' }).first().click();
    await expect(page.locator('#content h2', { hasText: 'Not touched' })).toBeVisible();
    await showAllRows(page);
    const table = await page.locator('#content tbody tr').evaluateAll(trs => trs.map(tr => [...tr.children].map(td => td.innerText.trim())));
    for (const [name, where] of [['a.jpg.', root + 'Odd\\a.jpg.'], ['Dot.', root + 'Dot.'], ['Lone.', root + 'Lone.']]) {
      const row = table.find(c => c[0] === name && c[1] === where);
      expect(row, 'Not touched lists ' + where).toBeTruthy();
      expect(row[2], 'with the reason, word for word').toBe(REASON);
    }

    // One removal elsewhere still works: one Documents copy, nothing of the made-up names in the summary.
    await openDuplicates(page);
    await filterCategory(page, 'Documents');
    await showAllRows(page);
    await page.getByRole('button', { name: 'Untick all' }).click();
    const docRows = page.locator('#content tbody tr').filter({ has: page.locator('input[type=checkbox]') });
    const names = await docRows.evaluateAll(rs => rs.map(r => { const nm = r.querySelector('td.name-cell .nm'); return nm ? nm.innerText.trim() : ''; }));
    let idx = names.findIndex(n => /^note-\d+\.txt$/.test(n)); if (idx < 0) idx = names.findIndex(n => /\.txt$/.test(n));
    expect(idx, 'a file row (a .txt) is on the page').toBeGreaterThanOrEqual(0);
    const fileName = names[idx];
    await docRows.nth(idx).locator('input[type=checkbox]').check();
    await page.getByRole('button', { name: /Move selected to Recycle Bin/ }).first().click();
    const box = page.locator('#modalBox');
    await expect(box.getByRole('heading', { name: /Final summary/ })).toBeVisible();
    await expect(box).toContainText(fileName);
    await expect(box).not.toContainText(/a\.jpg|b\.jpg|f\.jpg|\bOdd\b|\bDot\b|\bLone\b/);
    const binBefore = readBin('C:\\');   // read only: the real Recycle Bin of C: must not change
    const scanBefore = (await (await request.get('/api/state')).json()).ScanId;
    await box.getByRole('button', { name: 'Confirm: move to Recycle Bin' }).click();
    await expect(box.getByRole('heading', { name: 'Done' })).toBeVisible({ timeout: 60000 });
    await expect(box).toContainText(/0 moved to the Recycle Bin, 1 moved to _to_delete/);
    expect(readBin('C:\\'), 'C: Recycle Bin before Confirm and after Done: STOP and report both readings if it grew').toEqual(binBefore);
    await box.getByRole('button', { name: 'Scan again' }).click();
    await expect.poll(async () => { const s = await (await request.get('/api/state')).json(); return s.Scanned && s.ScanId !== scanBefore; }, { timeout: 120000, intervals: [500] }).toBe(true);

    // On the disk: exactly one file left its place (the ticked copy); the made-up names are all there, byte for byte.
    const after = listFiles(fixture).filter(f => !below(fixture, f).startsWith('_to_delete/'));
    const gone = before.filter(f => !after.includes(f));
    expect(after.filter(f => !before.includes(f)), 'no new file appeared outside _to_delete').toEqual([]);
    expect(gone.length, 'exactly one file left its place').toBe(1);
    expect(path.basename(gone[0]), 'it is the ticked copy').toBe(fileName);
    for (const r of ODD) expect(sha(path.join(fixture, ...r.split('/'))), r + ' is unchanged').toBe(hashesBefore[r]);
    expect(listFiles(fixture).filter(f => /(^|\/)_to_delete\/.*\/(Odd|Dot\.?|Lone\.?)\//.test(below(fixture, f))), 'none of them was parked').toEqual([]);
    const rel = below(fixture, gone[0]);
    const all = fs.existsSync(REMOVED_FILE) ? JSON.parse(fs.readFileSync(REMOVED_FILE, 'utf8')) : [];
    all.push({ browser: testInfo.project.name, rel });
    fs.writeFileSync(REMOVED_FILE, JSON.stringify(all, null, 2));
  });
});

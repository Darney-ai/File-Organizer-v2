const { test, expect } = require('@playwright/test');
const fs = require('fs');
const path = require('path');
const { rescan } = require('../support/helpers');
const { readInfo, listFiles, readBin } = require('../support/common');

// A move that crosses drives, on two made-up drives (two subst letters, each on its own folder under the run folder, so
// neither has a Recycle Bin of its own): the Movies folder goes to <letter2>:\Sorted. The original is "removed" after its copy is
// checked, on a drive with no Recycle Bin: the moves' Final summary (BinLines in /api/review) says _to_delete and never the
// Recycle Bin; after Confirm the original sits under <letter>:\_to_delete\<time>\ or stays beside its checked copy; C:'s Recycle Bin
// does not change (read only). The test puts everything back at the end (the original and an empty second drive), so the
// other specs and zz-nothing-removed see the made-up files as they were made.
// @pending: needs S12 build 2 (BinLines). Until then: npx.cmd playwright test --grep-invert @pending
// "could not go to the Recycle Bin" (a left-alone line) is not a promise; "go to the Recycle Bin" alone is.
const NEVER = /(?<!not )go to the Recycle Bin|fit in the Recycle Bin/;
const below = (dir, p) => path.relative(dir, p).split(path.sep).join('/');
const underRun = (info, p) => path.resolve(p).toLowerCase().startsWith(path.resolve(info.runDir).toLowerCase() + path.sep);

test.describe('a move across drives, Recycle Bin lines @pending', () => {
  test('the Final summary says _to_delete, the original is parked or stays, and C: bin is unchanged', async ({ page, request }, testInfo) => {
    const info = readInfo(), fixture = info.fixtureDir;
    expect(info.letter2, 'the run has a second made-up drive').toBeTruthy();
    const clip = path.join(fixture, 'Movies', 'Short film', 'clip.mp4');
    expect(fs.existsSync(clip), 'the clip is where it was made').toBe(true);
    const original = fs.readFileSync(clip);
    const dest = info.letter2 + ':\\Sorted';
    try {
      // The plan: only Movies has a destination, on the second drive; the folders that need a choice stay where they are (the
      // Final summary waits until every question is answered).
      const st = await (await request.get('/api/state')).json();
      const plan = { categories: st.Categories.map(c => ({ name: c.Name, destination: c.Name === 'Movies' ? dest : '', skip: !!c.Skipped })), overrides: [], skips: st.Items.filter(i => i.Status === 'ask').map(i => i.Id), roles: [] };   // an unclear folder is answered "leave it where it is"
      const upd = await request.post('/api/update', { data: plan });
      expect(upd.ok(), 'the plan is accepted').toBeTruthy();

      await page.goto('/');
      await expect(page.locator('#results')).toBeVisible();
      await page.locator('#nav .nav-item', { hasText: 'Review & move' }).first().click();
      const summary = page.getByRole('button', { name: /Final summary of/ });
      await expect(summary, 'the plan holds a move to confirm').toBeEnabled();
      await expect(summary).toContainText('1 move');
      await summary.click();
      const box = page.locator('#modalBox');
      await expect(box.getByRole('heading', { name: /Final summary: move 1 item/ })).toBeVisible();
      await expect(box.locator('#otherDriveNote'), 'it is a move to another drive').toContainText('another drive');
      const lines = box.locator('#binLines');
      await expect(lines, 'the summary has the Recycle Bin line of the drive the original is on').toBeVisible();
      const lineText = (await lines.innerText()).replace(/\s+/g, ' ');
      testInfo.annotations.push({ type: 'moves bin line', description: lineText });
      expect(lineText, 'it names the drive').toContain(info.letter + ':');
      expect(lineText, 'and says _to_delete (or leaves it alone), never the Recycle Bin').toMatch(/_to_delete|are left alone/);
      expect(lineText, 'nothing is promised to the Recycle Bin').not.toMatch(NEVER);   // stop before Confirm if it was

      const binBefore = readBin('C:\\');
      await box.getByRole('button', { name: 'Confirm: move now' }).click();
      await expect.poll(async () => { const s = await (await request.get('/api/state')).json(); return s.Apply && s.Apply.Phase; }, { timeout: 90000, intervals: [500] }).toBe('done');
      const done = (await (await request.get('/api/state')).json()).Apply;
      expect(done.Halted, 'the move was not halted').toBeFalsy();
      expect(readBin('C:\\'), 'C: Recycle Bin before Confirm and after the move: STOP and report both readings if it grew').toEqual(binBefore);

      // The disk: a checked copy on the second drive, and the original parked or still in place.
      const copies = listFiles(info.destDir).filter(f => path.basename(f) === 'clip.mp4');
      expect(copies.length, 'one copy on the second drive').toBe(1);
      expect(fs.readFileSync(copies[0]).equals(original), 'the copy is identical').toBe(true);
      const parked = listFiles(fixture).filter(f => below(fixture, f).startsWith('_to_delete/') && path.basename(f) === 'clip.mp4');
      const where = fs.existsSync(clip) ? 'stays beside its checked copy' : (parked.length === 1 ? 'parked under _to_delete' : 'MISSING');
      testInfo.annotations.push({ type: 'the original', description: where });
      expect(where, 'the original is parked or still in place').not.toBe('MISSING');
      if (parked.length === 1) expect(below(fixture, parked[0]).replace(/^_to_delete\/[^/]+\//, ''), 'parked at its own path').toBe('Movies/Short film/clip.mp4');
      // Then a restore, below.
      if (!fs.existsSync(clip) && parked.length === 1) { fs.mkdirSync(path.dirname(clip), { recursive: true }); fs.renameSync(parked[0], clip); }
    } finally {
      // Put everything back (only inside this run's own folders): the second drive empty, the plan without a destination.
      for (const e of fs.readdirSync(info.destDir)) { const p = path.join(info.destDir, e); if (underRun(info, p)) fs.rmSync(p, { recursive: true, force: true }); }
      fs.mkdirSync(path.join(info.destDir, 'Sorted'), { recursive: true });
      const parkedRoot = path.join(fixture, '_to_delete');
      if (underRun(info, parkedRoot) && fs.existsSync(parkedRoot) && listFiles(parkedRoot).length === 0) fs.rmSync(parkedRoot, { recursive: true, force: true });
      const st = await (await request.get('/api/state')).json();
      if (st.Categories) await request.post('/api/update', { data: { categories: st.Categories.map(c => ({ name: c.Name, destination: '', skip: !!c.Skipped })), overrides: [], skips: [], roles: [] } });
      await rescan(request);
    }
  });
});

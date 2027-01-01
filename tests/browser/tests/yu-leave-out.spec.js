const { test, expect } = require('@playwright/test');
const fs = require('fs');
const path = require('path');
const { openDuplicates, showAllRows, rescan } = require('../support/helpers');
const { readInfo, listFiles } = require('../support/common');

// S35 "Leave out": the buttons on the Duplicates page that hide one category or more (b2e5c7f). Left-out ticks are never counted,
// shown or removed, also a row under a pair that goes by its own category; the Final summary lists exactly what /api/dedupe is sent;
// one copy of every group stays; Tick all / Untick all leave left-out rows alone; the latest click wins; focus and names.
// Nothing is removed: the request to /api/dedupe is caught and stopped in the browser (route.abort), so what the page SENDS can be
// compared with what it lists. The suite's other specs keep their default ticks: a rescan at the end puts them back.
// A made-up pair of folders with pictures AND texts in common is added for the "row under a pair" check, and removed again.
const SHARED = 5;
const extra = info => path.join(info.fixtureDir, 'LeaveOutTest');
const allPaths = state => { const m = new Map(); for (const g of state.Duplicates || []) for (const x of g.Members || []) m.set(x.Path, { cat: g.Category, kind: g.Kind, id: g.Id, group: g }); return m; };
const norm = p => String(p || '').replace(/\//g, '\\').toLowerCase();

test.describe.configure({ mode: 'serial' });

let mixed = null;   // { pair, childCats } found after the extra folders are scanned, or null

test.beforeAll(async ({ request }) => {
  const info = readInfo(), dir = extra(info);
  fs.rmSync(dir, { recursive: true, force: true });
  for (const side of ['LO-A', 'LO-B']) {
    fs.mkdirSync(path.join(dir, side), { recursive: true });
    for (let i = 1; i <= SHARED; i++) {
      fs.writeFileSync(path.join(dir, side, 'lo-shared-' + i + '.jpg'), Buffer.from('made-up picture ' + i + ' '.repeat(2000 + i)));
      fs.writeFileSync(path.join(dir, side, 'lo-shared-' + i + '.txt'), 'made-up text ' + i + ' ' + 'lorem '.repeat(300 + i));
    }
  }
  fs.writeFileSync(path.join(dir, 'LO-A', 'lo-only-a.txt'), 'made-up, only in A ' + 'alpha '.repeat(400));
  fs.writeFileSync(path.join(dir, 'LO-B', 'lo-only-b.txt'), 'made-up, only in B, other text ' + 'beta '.repeat(450));
  await rescan(request);
  const state = await (await request.get('/api/state')).json();
  const byId = new Map((state.Duplicates || []).map(g => [g.Id, g]));
  for (const g of state.Duplicates || []) {
    if (g.Kind !== 'pair') continue;
    const kids = (state.Duplicates || []).filter(c => c.ParentId === g.Id);
    const cats = [...new Set(kids.map(c => c.Category))];
    if (cats.some(c => c !== g.Category) && /LeaveOutTest/i.test(JSON.stringify(g.Members || []))) { mixed = { pair: g, kids, childCats: cats }; break; }
  }
});

test.afterAll(async ({ request }) => {
  const info = readInfo();
  fs.rmSync(extra(info), { recursive: true, force: true });
  await rescan(request);   // new results, default ticks again, for the specs that run after this one
});

// Catches what the page sends to /api/dedupe and stops it. Returns { payload() }.
async function catchDedupe(page) {
  let body = null;
  await page.route('**/api/dedupe', route => { try { body = JSON.parse(route.request().postData() || 'null'); } catch (_) { body = 'unreadable'; } route.abort(); });
  return { payload: () => body, reset: () => { body = null; } };
}
const leaveOutBtn = (page, cat) => page.locator('#leaveOut-' + cat);
const bubbleCats = page => page.locator('.leave-out button').evaluateAll(bs => bs.map(b => b.id.replace('leaveOut-', '')));
const summaryCount = async page => { const t = (await page.locator('#dupSummary').innerText()).trim(); const m = /^(\d+) selected/.exec(t); return m ? Number(m[1]) : 0; };
// Opens the Final summary of the Duplicates page: the paths it lists, and what is sent on Confirm.
async function finalSummary(page, state, caught) {
  await page.getByRole('button', { name: /Move selected to Recycle Bin/ }).first().click();
  const box = page.locator('#modalBox');
  await expect(box.getByRole('heading', { name: /Final summary/ })).toBeVisible();
  const listed = (await box.locator('.modal-list .path').allInnerTexts()).map(t => t.replace(/^[^\w\\/.:]*\s*/u, '').replace(/\s+\((?:all its files stay|same files, some|the book stays|[\d.,]+ [KMG]?B of different)[^)]*\).*$/u, '').replace(/\s+\u26A0.*$/u, '').trim());
  const hiddenNote = (await box.innerText()).match(/(\d+) more ticked cop(?:y is|ies are)[^.]*/);
  await box.getByRole('button', { name: 'Confirm: move to Recycle Bin' }).click();
  await expect.poll(() => caught.payload(), { timeout: 15000 }).not.toBeNull();
  const sent = caught.payload();
  const sentPaths = [].concat(...((sent && sent.groups) || []).map(g => g.delete));
  return { listed, sent, sentPaths, hiddenNote: hiddenNote ? hiddenNote[0] : null };
}
const filterGroupsOk = (sent, map) => {
  // one copy of every group always stays: nothing sent removes every member of a group
  const bad = [];
  for (const g of (sent && sent.groups) || []) {
    const full = [...map.values()].find(v => v.id === g.id);
    if (!full) { bad.push('unknown group ' + g.id); continue; }
    const left = full.group.Members.filter(m => !g.delete.some(d => norm(d) === norm(m.Path)));
    if (full.group.Kind !== 'pair' && left.length < 1) bad.push('group ' + g.id + ' loses every copy');
  }
  return bad;
};

test('the buttons: one per present category, names, pressed state, focus and keyboard', async ({ page }) => {
  await openDuplicates(page);
  const cats = await bubbleCats(page);
  expect(cats.length, 'a Leave out button for each category with rows').toBeGreaterThan(2);
  for (const c of cats) {
    const b = leaveOutBtn(page, c);
    await expect(b, c + ' is not pressed at first').toHaveAttribute('aria-pressed', 'false');
    await expect(page.getByRole('button', { name: 'Leave out ' + c, exact: true })).toHaveCount(1);
    expect(await b.getAttribute('title'), c + ' tooltip').toContain('Leave out ' + c);
  }
  const first = cats[0];
  await leaveOutBtn(page, first).click();
  await expect(leaveOutBtn(page, first)).toHaveAttribute('aria-pressed', 'true');
  expect(await page.evaluate(() => document.activeElement && document.activeElement.id), 'focus is on the new button after the list is drawn again').toBe('leaveOut-' + first);
  expect(await leaveOutBtn(page, first).getAttribute('title'), 'pressed tooltip').toContain('click to bring it back');
  await expect(page.getByRole('button', { name: 'Leave out ' + first, pressed: true })).toHaveCount(1);
  await page.keyboard.press('Space');
  await expect(leaveOutBtn(page, first), 'Space on the focused button brings the category back').toHaveAttribute('aria-pressed', 'false');
  expect(await page.evaluate(() => document.activeElement && document.activeElement.id), 'focus stays on it').toBe('leaveOut-' + first);
  await page.keyboard.press('Enter');
  await expect(leaveOutBtn(page, first), 'Enter leaves it out again').toHaveAttribute('aria-pressed', 'true');
  await leaveOutBtn(page, first).click();
  await expect(leaveOutBtn(page, first)).toHaveAttribute('aria-pressed', 'false');
});

test('a left-out category: no row, no tick counted, nothing sent, the same list and the same request, one copy stays', async ({ page, request }) => {
  const state = await (await request.get('/api/state')).json();
  const map = allPaths(state);
  await openDuplicates(page);
  await showAllRows(page);
  const cats = await bubbleCats(page);
  const caught = await catchDedupe(page);
  const problems = [];
  for (const out of cats) {
    await page.goto('/'); await expect(page.locator('#results')).toBeVisible();
    await page.locator('#nav .nav-item', { hasText: 'Duplicates' }).first().click();
    await showAllRows(page);
    const before = await summaryCount(page);
    await leaveOutBtn(page, out).click();
    await showAllRows(page);
    // no row of the left-out category is shown: the Category column of every row with a tick box names another category
    const catIdx = (await page.locator('#content thead th').allInnerTexts()).findIndex(t => /^Category/i.test(t.trim()));
    expect(catIdx, 'the table has a Category column').toBeGreaterThan(0);
    const cellCats = await page.locator('#content tbody tr').evaluateAll((rs, i) => rs.filter(r => r.querySelector('input[type=checkbox]') && r.children.length > i).map(r => r.children[i].innerText.replace(/\s+/g, ' ').trim()), catIdx);
    const reallyShown = cellCats.filter(t => t.includes(out));
    if (reallyShown.length) problems.push(out + ': ' + reallyShown.length + ' row(s) of the left-out category are shown (Category column: ' + reallyShown[0] + ')');
    const count = await summaryCount(page);
    const hasTicks = [...map.values()].some(v => v.cat === out && v.group.Members.some(m => m.Delete));
    if (count > before) problems.push(out + ': "' + count + ' selected" is more than before (' + before + ')');
    if (count === 0) { await expect(page.locator('#dupSummary')).toHaveText('Nothing selected'); await leaveOutBtn(page, out).click(); continue; }
    caught.reset();
    const r = await finalSummary(page, state, caught);
    const leftPaths = r.sentPaths.filter(p => (map.get(p) || {}).cat === out);
    if (leftPaths.length) problems.push(out + ': the request removes ' + leftPaths.length + ' copy(ies) of the left-out category, e.g. ' + leftPaths[0]);
    const listedPaths = r.listed.map(norm).sort(), sentSorted = r.sentPaths.map(norm).sort();
    if (JSON.stringify(listedPaths) !== JSON.stringify(sentSorted)) problems.push(out + ': the Final summary lists ' + listedPaths.length + ' items, the request sends ' + sentSorted.length + ' (the lists differ; first listed only: ' + listedPaths.filter(x => !sentSorted.includes(x)).slice(0, 2).join(' | ') + ')');
    if (r.sentPaths.length !== count) problems.push(out + ': "' + count + ' selected" but the request sends ' + r.sentPaths.length);
    for (const b of filterGroupsOk(r.sent, map)) problems.push(out + ': ' + b);
    if (hasTicks && !r.hiddenNote) problems.push(out + ': ticked copies are left out but the Final summary has no "more ticked copies" note');
    // the stopped request leaves the page in an error state: the next round starts from a fresh load
  }
  expect(problems, problems.join('\n')).toEqual([]);
});

test('Untick all and Tick all leave the left-out rows alone', async ({ page, request }) => {
  await openDuplicates(page); await showAllRows(page);
  const cats = await bubbleCats(page);
  const out = cats.find(c => c === 'Documents') || cats[0];
  const counts = async () => {   // ticked boxes per category, over the rows of the full list (every category brought back first)
    const state = await (await request.get('/api/state')).json(); const map = allPaths(state);
    return page.locator('#content tbody tr').evaluateAll(rs => rs.filter(r => r.querySelector('input[type=checkbox]')).map(r => ({ ticked: r.querySelector('input[type=checkbox]').checked, text: r.innerText.replace(/\s+/g, ' ') })))
      .then(rows => ({ rows, map }));
  };
  const summary = async () => summaryCount(page);
  const total0 = await summary();
  await leaveOutBtn(page, out).click();
  const withOut = await summary();
  await page.getByRole('button', { name: 'Untick all', exact: true }).first().click();
  await expect(page.locator('#dupSummary')).toHaveText('Nothing selected');
  await leaveOutBtn(page, out).click();   // bring it back
  const afterBack = await summary();
  expect(total0 - withOut, 'the left-out category had ticks that the count left out').toBeGreaterThanOrEqual(0);
  expect(afterBack, 'what Untick all left (the left-out rows) equals what the count left out').toBe(total0 - withOut);
  // Tick all with the category left out again: it ticks only what is shown; the left-out ticks stay as they were
  await leaveOutBtn(page, out).click();
  await page.getByRole('button', { name: 'Tick all', exact: true }).first().click();
  const shownAfterTick = await summary();
  await leaveOutBtn(page, out).click();
  const back2 = await summary();
  expect(back2, 'after Tick all with the category left out: the left-out ticks are unchanged, all else is ticked again').toBe(total0);
  expect(shownAfterTick, 'the count of Tick all with a category left out is the total minus the left-out ticks').toBe(withOut);
});

test('the latest click wins: a chosen category comes back; leaving out the chosen one goes back to All', async ({ page }) => {
  await openDuplicates(page);
  const cats = await bubbleCats(page);
  const a = cats[0], b = cats[1];
  const select = page.locator('#content').getByLabel('Filter by category');
  await leaveOutBtn(page, a).click();
  await leaveOutBtn(page, b).click();
  await select.selectOption(a);
  await expect(leaveOutBtn(page, a), 'choosing a left-out category brings it back').toHaveAttribute('aria-pressed', 'false');
  await expect(leaveOutBtn(page, b), 'the other left-out category waits').toHaveAttribute('aria-pressed', 'true');
  await leaveOutBtn(page, a).click();
  await expect(select, 'leaving out the chosen category goes back to All categories').toHaveValue('All');
  await expect(leaveOutBtn(page, a)).toHaveAttribute('aria-pressed', 'true');
  await expect(leaveOutBtn(page, b)).toHaveAttribute('aria-pressed', 'true');
  // with one category chosen, the left-out ones wait: its rows are all shown
  await leaveOutBtn(page, a).click();   // a back
  await select.selectOption(a);
  const n1 = await page.locator('#content tbody tr input[type=checkbox]').count();
  await leaveOutBtn(page, cats[2]).click();
  expect(await page.locator('#content tbody tr input[type=checkbox]').count(), 'with a category chosen, Leave out of another changes no row').toBe(n1);
});

test('a row under a pair goes by its own category (9ef54ad): left out, it is not shown, counted or sent', async ({ page, request }) => {
  test.skip(!mixed, 'the scan did not make a pair with rows of two categories from the extra folders: not covered (see the report)');
  const state = await (await request.get('/api/state')).json(); const map = allPaths(state);
  const pair = mixed.pair, kids = mixed.kids;
  const kidCat = mixed.childCats.find(c => c !== pair.Category);
  const kidPaths = kids.filter(k => k.Category === kidCat).flatMap(k => k.Members.map(m => m.Path));
  await openDuplicates(page); await showAllRows(page);
  const caught = await catchDedupe(page);
  // The starting ticks depend on what earlier specs and browsers did (ticks are kept by the organizer), so: Tick all, then every copy of the
  // pair's rows of the category that will be left out is ticked by hand, so something of it is ticked for sure.
  await page.getByRole('button', { name: 'Tick all', exact: true }).first().click();
  await showAllRows(page);
  const kidNames = kidPaths.map(p => path.basename(p).toLowerCase());
  const kidRows = page.locator('#content tbody tr').filter({ has: page.locator('input[type=checkbox]') });
  const kidTexts = await kidRows.allInnerTexts();
  let tickedByHand = 0;   // the page keeps one copy of a group: a second tick in a group may be refused
  for (let i = 0; i < kidTexts.length; i++) { if (/lo-shared-\d\.\w+/.test(kidTexts[i].toLowerCase()) && kidTexts[i].includes(kidCat)) { const box = kidRows.nth(i).locator('input[type=checkbox]'); if (!(await box.isChecked())) await box.check({ timeout: 3000 }).catch(() => {}); if (await box.isChecked()) tickedByHand++; } }
  expect(tickedByHand, 'rows of ' + kidCat + ' under the pair are on the page and ticked').toBeGreaterThan(0);
  const before = await summaryCount(page);
  expect(before, 'something is ticked before the category is left out').toBeGreaterThan(0);
  await leaveOutBtn(page, kidCat).click(); await showAllRows(page);
  const names = kidPaths.map(p => path.basename(p).toLowerCase());
  const rowsText = (await page.locator('#content tbody tr').allInnerTexts()).join('\n').toLowerCase();
  const stillShown = names.filter(n => /^lo-shared/.test(n) && rowsText.includes(n));
  expect(stillShown.filter(n => !kids.some(k => k.Category !== kidCat && k.Members.some(m => path.basename(m.Path).toLowerCase() === n))), 'no row of ' + kidCat + ' under the pair is shown').toEqual([]);
  const count = await summaryCount(page);
  expect(count, 'the count did not grow').toBeLessThanOrEqual(before);
  const r = await finalSummary(page, state, caught);
  const leaked = r.sentPaths.filter(p => kidPaths.some(k => norm(k) === norm(p)));
  expect(leaked, 'no copy of ' + kidCat + ' under the pair is sent').toEqual([]);
  expect(r.listed.map(norm).sort(), 'the Final summary lists what is sent').toEqual(r.sentPaths.map(norm).sort());
  expect(filterGroupsOk(r.sent, map)).toEqual([]);
});

test('nothing was removed and the extra folders are still all there', async () => {
  const info = readInfo();
  const files = listFiles(extra(info)).filter(f => !/_to_delete/.test(f));
  expect(files.length, 'all made-up files of this spec are still in place (the request was stopped in the browser)').toBe(SHARED * 4 + 2);
});

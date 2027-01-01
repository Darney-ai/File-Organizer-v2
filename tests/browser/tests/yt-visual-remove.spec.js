const { test, expect } = require('@playwright/test');
const fs = require('fs');
const path = require('path');
const { openDuplicates, filterCategory, rescan } = require('../support/helpers');
const { readInfo, listFiles, readBin } = require('../support/common');

// S38-3 for real: removing the ticked copies from Visual compare (the tab shows the Duplicates page's Final summary and removal).
// Tick all and Untick all (size range, a locked copy, one copy of every group stays, the Duplicates page's other ticks are not
// touched), the red button's Final summary with its "more ticked copies" lines, Confirm, the progress with the Prevent sleep switch,
// Done, Back to Visual compare; the file really parked under <letter>:\_to_delete (never a real Recycle Bin), the pair's other copy
// still in place; then the Duplicates tab's "out of date" box and its button. No page shows the text "null" or "undefined".
// A made-up pair of identical photos in two folders that each hold a photo of their own is added (S38Test\) and removed at the end,
// with its parked copy; the suite's own made-up files are never the ones removed. The one real removal here leaves no trace
// zz-nothing-removed would count.
const COPY = 'Pictures/Misc2/Photo.jpg';
const below = (dir, p) => path.relative(dir, p).split(path.sep).join('/');
const norm = p => String(p || '').replace(/\//g, '\\').toLowerCase();
test.describe.configure({ mode: 'serial' });

let extraDir, mine = null;   // mine: { name, a, b } paths of the pair
test.beforeAll(async ({ request }) => {
  const info = readInfo(); extraDir = path.join(info.fixtureDir, 'S38Test');
  fs.rmSync(extraDir, { recursive: true, force: true });
  const base = fs.readFileSync(path.join(info.fixtureDir, ...COPY.split('/')));
  const name = 's38-pair.jpg';
  for (const side of ['V-A', 'V-B']) {
    fs.mkdirSync(path.join(extraDir, side), { recursive: true });
    fs.writeFileSync(path.join(extraDir, side, name), Buffer.concat([base, Buffer.from('s38 shared tail')]));
    fs.writeFileSync(path.join(extraDir, side, 'own-' + side + '.jpg'), Buffer.concat([base, Buffer.from('own ' + side)]));
  }
  await rescan(request);
  mine = { name, a: path.join(extraDir, 'V-A', name), b: path.join(extraDir, 'V-B', name), pa: path.join(info.scanRoot, 'S38Test', 'V-A', name), pb: path.join(info.scanRoot, 'S38Test', 'V-B', name) };
});
test.afterAll(async ({ request }) => {
  const info = readInfo();
  fs.rmSync(extraDir, { recursive: true, force: true });
  // its parked copy (this spec's own file, by its name) and the folders left empty by it
  const parkedRoot = path.join(info.fixtureDir, '_to_delete');
  if (fs.existsSync(parkedRoot)) {
    for (const f of listFiles(parkedRoot)) if (/S38Test/i.test(f)) fs.rmSync(f, { force: true });
    const prune = d => { for (const e of fs.readdirSync(d, { withFileTypes: true })) if (e.isDirectory()) { prune(path.join(d, e.name)); if (!fs.readdirSync(path.join(d, e.name)).length) fs.rmdirSync(path.join(d, e.name)); } };
    prune(parkedRoot);
  }
  await rescan(request);   // default ticks and the same list for the specs after this one
});

// Text nodes that read just "null" or "undefined", anywhere in the page.
const nullTexts = page => page.evaluate(() => { const out = []; const w = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT); for (let n = w.nextNode(); n; n = w.nextNode()) if (/^\s*(null|undefined)\s*$/.test(n.nodeValue)) out.push((n.parentElement && (n.parentElement.id || n.parentElement.className)) || 'text'); return out; });
const getJson = async (request, url) => (await request.get(url)).json();
const keysOf = d => new Set(d.Keys || []);
const photoGroups = async request => ((await getJson(request, '/api/photos')).Groups || []).filter(g => g.Kind === 'files' && !g.Between);
const keyOf = (g, m) => g.Id + '|' + m.Path;
const tickedText = page => page.locator('#tickedText').innerText();
const tickedCount = async page => { const t = await tickedText(page); const m = /^(\d+) ticked/.exec(t.trim()); return m ? Number(m[1]) : 0; };

test('Visual compare: Tick all, Untick all, size range, locked copy, other ticks untouched', async ({ page, request, context }) => {
  const problems = [];
  const groups = await photoGroups(request);
  const allGroups = (await getJson(request, '/api/photos')).Groups || [];
  expect(groups.some(g => g.Members.some(m => norm(m.Path) === norm(mine.pa))), 'the made-up pair is one group in Visual compare; groups seen: ' + JSON.stringify(groups.filter(g => g.Members.some(m => /s38/i.test(m.Path))).map(g => ({ k: g.Kind, b: g.Between, p: g.Members.map(m => m.Path) }))) + ' of ' + groups.length).toBeTruthy();
  const mineGroup = groups.find(g => g.Members.some(m => norm(m.Path) === norm(mine.pa)));
  const locked = allGroups.flatMap(g => g.Members.filter(m => m.Locked).map(m => keyOf(g, m)));
  const suggested = new Set(allGroups.flatMap(g => g.Members.filter(m => m.Delete && !m.Locked).map(m => keyOf(g, m))));
  const myKeys = new Set(allGroups.flatMap(g => g.Members.map(m => keyOf(g, m))));

  await openDuplicates(page); await filterCategory(page, 'Pictures');
  const [review] = await Promise.all([context.waitForEvent('page'), page.locator('#visualBtn').click()]);
  await review.waitForLoadState('domcontentloaded');
  await expect(review.locator('#tickedText')).toBeVisible();

  const otherKeys = async () => { const all = keysOf(await getJson(request, '/api/photo-ticks')); return [...all].filter(k => !myKeys.has(k)).sort(); };
  const photoKeys = async () => new Set([...keysOf(await getJson(request, '/api/photo-ticks'))].filter(k => myKeys.has(k)));
  const others0 = await otherKeys();

  // Untick all: this tab's copies only
  await review.locator('#untickAllBtn').click();
  await expect(review.locator('#tickedText')).toHaveText('Nothing ticked for removal');
  await expect.poll(async () => [...(await photoKeys())].filter(k => myKeys.has(k)).length, { timeout: 10000 }).toBe(0);
  expect(await otherKeys(), "Untick all did not touch the Duplicates page's other ticks").toEqual(others0);
  // Tick all: the suggested copies, never a locked one, one copy of every group stays
  await review.locator('#tickAllBtn').click();
  await expect.poll(async () => (await photoKeys()).size, { timeout: 10000 }).toBe(suggested.size);
  const afterTick = await photoKeys();
  expect([...afterTick].filter(k => locked.includes(k)), 'no locked copy is ticked').toEqual([]);
  for (const g of groups) expect(g.Members.some(m => !afterTick.has(keyOf(g, m))), 'one copy of group ' + g.Id + ' stays unticked').toBeTruthy();
  expect(await tickedCount(review), 'the summary counts the suggested copies').toBe(suggested.size);
  expect(await otherKeys(), "Tick all did not touch the Duplicates page's other ticks").toEqual(others0);
  if (!locked.length) test.info().annotations.push({ type: 'locked copy', description: 'this fixture has no locked copy in Visual compare: that part is not covered' });

  // a size range that leaves some groups outside: Untick all and Tick all touch only the groups inside
  // sizes are compared in whole KB here (the box has KB, MB, GB): cut at the first KB boundary that leaves groups on both sides
  const sizes = [...new Set(allGroups.map(g => Number(g.Size)))].sort((a, b) => a - b);
  const cutKB = sizes.map(z => Math.ceil(z / 1024)).find(k => allGroups.some(g => Number(g.Size) >= k * 1024) && allGroups.some(g => Number(g.Size) < k * 1024));
  if (!cutKB) { test.info().annotations.push({ type: 'size range', description: 'no whole-KB cut leaves groups on both sides in this fixture: not covered' }); await review.close(); return; }
  const inside = new Set(allGroups.filter(g => Number(g.Size) >= cutKB * 1024).flatMap(g => g.Members.map(m => keyOf(g, m))));
  await review.locator('#sizeMinUnit').selectOption('KB');
  await review.locator('#sizeMin').fill(String(cutKB)); await review.locator('#sizeMin').press('Tab');
  await expect(review.locator('#sizeNote')).toContainText('Outside this size');
  const outsideBefore = [...(await photoKeys())].filter(k => !inside.has(k)).sort();
  if (!outsideBefore.length) test.info().annotations.push({ type: 'size range', description: 'no tick outside the range to keep: Tick all first' });
  await review.locator('#untickAllBtn').click();
  await expect.poll(async () => [...(await photoKeys())].filter(k => inside.has(k)).length, { timeout: 10000 }).toBe(0);
  expect([...(await photoKeys())].filter(k => !inside.has(k)).sort(), 'Untick all with a size range leaves the ticks outside it').toEqual(outsideBefore);
  // the red button needs a tick inside: tick one inside copy by hand, see the Final summary lines, cancel
  await review.locator('#tickAllBtn').click();
  await expect.poll(async () => [...(await photoKeys())].filter(k => inside.has(k)).length, { timeout: 10000 }).toBeGreaterThan(0);
  expect([...(await photoKeys())].filter(k => !inside.has(k)).sort(), 'Tick all with a size range leaves the ticks outside it as they were').toEqual(outsideBefore);
  await review.locator('#recycleBtn').click();
  const box = review.locator('#modalBox');
  await expect(box.getByRole('heading', { name: /Final summary/ })).toBeVisible();
  const text = (await box.innerText()).replace(/\s+/g, ' ');
  if (outsideBefore.length) expect(text, 'the line for ticked copies in groups outside the size').toMatch(/more ticked cop(y|ies).*outside this size.*not removed/);
  if (others0.length) expect(text, 'the line for ticks in rows this tab does not show').toMatch(/more ticked cop(y|ies).*does not show.*Duplicates tab.*not removed/);
  const listed = (await box.locator('.modal-list .path').allInnerTexts()).map(t => norm(t.replace(/^[^\w\\/.:]*\s*/u, '').replace(/\s+\u26A0.*$/u, '').trim()));
  expect(listed.some(p => [...outsideBefore].some(k => norm(k.split('|').slice(1).join('|')) === p)), 'nothing outside the size is listed').toBeFalsy();
  expect(await nullTexts(review), 'no "null" text in the Final summary').toEqual([]);
  await box.getByRole('button', { name: 'Cancel' }).click();
  await expect(box).toBeHidden();
  // clear the range, back to all
  await review.locator('#sizeClear').click();
  expect(await nullTexts(review), 'no "null" text on the list').toEqual([]);
  expect(problems).toEqual([]);
  await review.close();
});

test('Visual compare: remove one copy: Final summary, progress with Prevent sleep, Done, Back; the file parked; the Duplicates tab says it is out of date', async ({ page, request, context }) => {
  const info = readInfo();
  const files = () => listFiles(info.fixtureDir).map(f => below(info.fixtureDir, f)).filter(f => !f.startsWith('_to_delete/')).sort();
  const before = files();
  const binBefore = readBin('C:\\');
  await openDuplicates(page); await filterCategory(page, 'Pictures');
  const [review] = await Promise.all([context.waitForEvent('page'), page.locator('#visualBtn').click()]);
  await review.waitForLoadState('domcontentloaded');
  await expect(review.locator('#tickedText')).toBeVisible();
  const problems = [];
  review.on('pageerror', e => problems.push('script error: ' + e.message));
  review.on('console', m => { if (m.type() === 'error' && !/'data:,'/.test(m.text())) problems.push('console error: ' + m.text()); });
  // exactly the made-up pair's copy in V-B is ticked
  await review.locator('#untickAllBtn').click();
  await expect(review.locator('#tickedText')).toHaveText('Nothing ticked for removal');
  await review.locator('#pagerTop').getByRole('button', { name: '200', exact: true }).click();   // the folder groups come first: show every group on one page
  const group = review.locator('section.group').filter({ has: review.locator('.path', { hasText: 'S38Test' }) }).first();
  await expect(group).toBeVisible();
  const tile = group.locator('.tile').filter({ has: review.locator('.path', { hasText: /V-B/ }) }).first();
  await tile.locator('input[type=checkbox]').check();
  await expect(review.locator('#tickedText')).toContainText('1 ticked for removal');
  await review.locator('#recycleBtn').click();
  const box = review.locator('#modalBox');
  await expect(box.getByRole('heading', { name: /Final summary/ })).toBeVisible();
  await expect(box).toContainText('V-B');
  const listed = await box.locator('.modal-list .path').allInnerTexts();
  expect(listed.length, 'the Final summary lists one copy').toBe(1);
  expect(norm(listed[0]), 'and it is the ticked one').toContain(norm(mine.pb));
  expect(await nullTexts(review), 'no "null" text in the Final summary').toEqual([]);
  // hold the request for two seconds, so the progress dialog can be looked at
  await review.route('**/api/photo-dedupe', async route => { await new Promise(r => setTimeout(r, 2500)); await route.continue(); });
  await box.getByRole('button', { name: 'Confirm: move to Recycle Bin' }).click();
  await expect(box.getByRole('heading', { name: /Removing duplicates/ })).toBeVisible();
  await expect(box.locator('#sleepBtnModal, [id^=sleepBtn]').first(), 'the Prevent sleep switch is in the progress dialog').toBeVisible();
  expect(await nullTexts(review), 'no "null" text in the progress dialog').toEqual([]);
  await expect(box.getByRole('heading', { name: 'Done' })).toBeVisible({ timeout: 60000 });
  await expect(box).toContainText(/0 moved to the Recycle Bin, 1 moved to _to_delete on their own drive/);
  expect(await nullTexts(review), 'no "null" text in Done').toEqual([]);
  expect(readBin('C:\\'), 'the real Recycle Bin of C: is unchanged').toEqual(binBefore);
  await expect(box.getByRole('button', { name: 'Back to Visual compare' })).toBeVisible();
  await expect(box.getByRole('button', { name: 'Scan again' }), 'no Scan again here').toHaveCount(0);
  // the disk: V-B's copy is parked at its own path, V-A's copy and every other file are still in place
  const after = files();
  const gone = before.filter(f => !after.includes(f)), added = after.filter(f => !before.includes(f));
  expect(added, 'no new file appeared outside _to_delete').toEqual([]);
  expect(gone, 'exactly the ticked copy left its place').toEqual(['S38Test/V-B/' + mine.name]);
  expect(fs.existsSync(mine.a), 'the pair\'s other copy is still in place').toBeTruthy();
  const parked = listFiles(path.join(info.fixtureDir, '_to_delete')).map(f => below(info.fixtureDir, f)).filter(f => f.endsWith('S38Test/V-B/' + mine.name));
  expect(parked.length, 'the copy is under _to_delete at its own path').toBe(1);
  // Back to Visual compare: the tab loads again, and the group has one copy left (so it is no group of duplicates any more)
  await box.getByRole('button', { name: 'Back to Visual compare' }).click();
  await expect(review.locator('#tickedText')).toBeVisible();
  await expect(review.locator('section.group').filter({ has: review.locator('.path', { hasText: 'S38Test' }) }), 'the pair is gone from Visual compare').toHaveCount(0);
  expect(await nullTexts(review), 'no "null" text after Back').toEqual([]);
  // the Duplicates tab: its list is out of date; the box says so, with a button that reads it again
  const rowsBox = page.locator('#rowsBox');
  await expect(rowsBox, 'the Duplicates tab says its list is out of date').toBeVisible({ timeout: 30000 });
  await expect(rowsBox).toContainText('Copies were removed in Visual compare, so this list is out of date.');
  expect(await nullTexts(page), 'no "null" text on the Duplicates tab').toEqual([]);
  await page.locator('#rowsNow').click();
  await expect(rowsBox).toBeHidden();
  await expect(page.locator('#content tbody tr').filter({ hasText: mine.name }), 'the removed pair is no longer listed').toHaveCount(0);
  expect(problems, 'what the Visual compare tab logged: ' + problems.join(' | ')).toEqual([]);
  await review.close();
});

const { test, expect, devices } = require('@playwright/test');
const fs = require('fs');
const { rescan, openDuplicates, showAllRows } = require('../support/helpers');

// S30 (size filter) and S22 (category pages), by what a person does: type a size, tab between the boxes, click straight after
// typing, tap on a touch screen, tick copies the filters hide, hand the range over to Visual compare. Nothing is removed: the
// red button only opens its Final summary (never Confirm), and Export writes a CSV into the private copy's Reports folder.
// @pending: needs S22 and S30 (the 2.0-beta.18 candidate).
const KB = 1024;
const state = async request => (await (await request.get('/api/state')).json());
const topGroups = s => (s.Duplicates || []).filter(g => !g.ParentId);
const sizeBoxes = { min: '#dupSizeMin', max: '#dupSizeMax', minUnit: '#dupSizeMinUnit', maxUnit: '#dupSizeMaxUnit', clear: '#dupSizeClear' };
// How many times the tools were drawn: the page keeps that count in a variable no test can reach, so every new row of filter bubbles that holds a size box is counted (one for each drawing).
const watchDraws = page => page.evaluate(() => { window.__draws = 0; new MutationObserver(ms => { for (const m of ms) for (const n of m.addedNodes) if (n.nodeType === 1 && n.classList.contains('filter-bubbles') && n.querySelector('#dupSizeMin')) window.__draws++; }).observe(document.body, { childList: true, subtree: true }); });
const draws = page => page.evaluate(() => window.__draws);
const focused = page => page.evaluate(() => (document.activeElement && document.activeElement.id) || '');
// A real press at the middle of an element (also when it is disabled, as a person's click does not know that).
const pressAt = async (page, loc) => { await loc.scrollIntoViewIfNeeded(); const b = await loc.boundingBox(); await page.mouse.click(b.x + b.width / 2, b.y + b.height / 2, { delay: 120 }); };   // held for 120 ms, as a hand does: the box is left at the press, the click lands at the release
// A finger on the element for 120 ms (touch start, then end), through the browser's own touch input.
const touchTap = async (page, loc) => {
  await loc.scrollIntoViewIfNeeded(); const b = await loc.boundingBox(); const cdp = await page.context().newCDPSession(page);
  const point = { x: b.x + b.width / 2, y: b.y + b.height / 2, id: 1 };
  await cdp.send('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: [point] });
  await page.waitForTimeout(120);
  await cdp.send('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] });
  await cdp.detach();
};
const goCategory = async (page, name) => {
  await page.locator('#nav .nav-item').filter({ has: page.locator('.nav-label', { hasText: new RegExp('^' + name + '$') }) }).first().click();
  await expect(page.locator('#catDups h3')).toContainText('Duplicates in ' + name);
};
const tickedBoxes = page => page.locator('#content tbody tr input[type=checkbox]:checked').count();
const hiddenCount = async page => { const t = (await page.locator('#dupHiddenNote').innerText()).trim(); const m = /^([\d,]+) more ticked cop(y is|ies are) (in other categories or )?in rows the filters hide/.exec(t); return m ? Number(m[1].replace(/,/g, '')) : 0; };
const outsideNote = async page => { const t = await page.locator('#dupSizeNote').innerText(); const m = /Outside this size: ([\d,]+) rows? hidden/.exec(t); return m ? Number(m[1].replace(/,/g, '')) : null; };
const applySize = async (page, which, text, unit) => { const box = page.locator(sizeBoxes[which]); await box.fill(text); if (unit) await page.locator(sizeBoxes[which + 'Unit']).selectOption(unit); await box.press('Enter'); await page.waitForTimeout(250); };
const waitDrawn = async (page, from) => { await expect.poll(() => draws(page), { timeout: 5000 }).toBeGreaterThan(from); await page.waitForTimeout(250); };

test.describe('size filter and category pages @pending', () => {
  test.beforeAll(async ({ request }) => { await rescan(request); });

  test('1. the size boxes on Duplicates, on a category page and in Visual compare', async ({ page, request, context }, testInfo) => {
    const s = await state(request), tops = topGroups(s);
    await openDuplicates(page);
    for (const k of ['min', 'max', 'minUnit', 'maxUnit', 'clear']) await expect(page.locator(sizeBoxes[k]), 'Duplicates has ' + k).toBeVisible();
    await expect(page.locator(sizeBoxes.clear), 'Clear is off while no size is set').toBeDisabled();
    await applySize(page, 'min', '15', 'KB');
    const expected = tops.filter(g => Number(g.Size) < 15 * KB).length;
    expect(await outsideNote(page), 'rows hidden under 15 KB, as the results say').toBe(expected);
    testInfo.annotations.push({ type: 'hidden under 15 KB', description: String(expected) + ' of ' + tops.length });

    // Kept on a category page, with its unit.
    await goCategory(page, 'Pictures');
    await expect(page.locator('#catDups ' + sizeBoxes.min)).toHaveValue('15');
    await expect(page.locator('#catDups ' + sizeBoxes.minUnit)).toHaveValue('KB');
    await expect(page.locator('#catDups ' + sizeBoxes.max)).toHaveValue('');
    // Visual compare's own boxes are filled from the Duplicates range.
    const [photo] = await Promise.all([context.waitForEvent('page'), page.locator('#visualBtn').click()]);
    await photo.waitForLoadState();
    await expect(photo.locator('#sizeMin')).toHaveValue('15');
    await expect(photo.locator('#sizeMinUnit')).toHaveValue('KB');
    await expect(photo.locator('#sizeMax')).toHaveValue('');
    await expect(photo.locator('#sizeClear')).toBeEnabled();
    testInfo.annotations.push({ type: 'Visual compare url', description: photo.url().replace(/^.*\/photos/, '/photos').slice(0, 120) });
    await photo.close();
  });

  test('2. focus between the boxes: Tab moves without a second change, Enter applies once and keeps focus, fast typing applies once', async ({ page }, testInfo) => {
    await openDuplicates(page);
    await watchDraws(page);
    const min = page.locator(sizeBoxes.min), max = page.locator(sizeBoxes.max);
    let d = await draws(page);
    await min.click(); await page.keyboard.type('15', { delay: 0 });
    expect(await draws(page), 'typing draws nothing').toBe(d);
    await page.keyboard.press('Tab');
    await waitDrawn(page, d);
    testInfo.annotations.push({ type: 'draws after Tab', description: String(await draws(page) - d) });
    expect(await draws(page), 'Tab to the other box applied the size once').toBe(d + 1);
    expect(await focused(page), 'the focus is on the next control after the page is drawn again').toMatch(/dupSizeMinUnit|dupSizeMax/);
    d = await draws(page);
    await page.keyboard.press('Tab');
    await page.waitForTimeout(500);
    expect(await draws(page), 'Tab onward with nothing changed draws nothing').toBe(d);
    // The largest box: fast typing, then Enter: once, focus kept.
    await max.click(); d = await draws(page);
    await page.keyboard.type('300', { delay: 0 });
    await page.keyboard.press('Enter');
    await waitDrawn(page, d);
    expect(await draws(page), 'Enter applied once').toBe(d + 1);
    expect(await focused(page), 'Enter keeps the focus in the box').toBe('dupSizeMax');
    await expect(max).toHaveValue('300');
    await page.waitForTimeout(500);
    expect(await draws(page), 'and nothing draws later').toBe(d + 1);
  });

  test('3. a click right after typing a size takes effect at once: Clear, a tick box, Tick all, the red button, Export', async ({ page, request }, testInfo) => {
    await openDuplicates(page); await showAllRows(page);
    const notes = [];
    // Clear: a size is applied, another is typed (not applied yet); one click clears both and does not apply the typed number.
    await applySize(page, 'min', '15', 'KB');
    await expect(page.locator(sizeBoxes.clear)).toBeEnabled();
    await page.locator(sizeBoxes.max).click(); await page.keyboard.type('300', { delay: 0 });
    await pressAt(page, page.locator(sizeBoxes.clear));
    await page.waitForTimeout(700);
    await expect(page.locator(sizeBoxes.min), 'Clear cleared the applied size').toHaveValue('');
    await expect(page.locator(sizeBoxes.max), 'Clear cleared the typed number, it was not applied').toHaveValue('');
    expect(await outsideNote(page), 'no size is applied').toBeNull();
    notes.push('Clear: ok');
    // With nothing applied yet Clear is off: a press on it then applies the typed number (the button had nothing to clear).
    await page.locator(sizeBoxes.min).click(); await page.keyboard.type('15', { delay: 0 });
    await pressAt(page, page.locator(sizeBoxes.clear));
    await page.waitForTimeout(700);
    notes.push('Clear while off: min box "' + await page.locator(sizeBoxes.min).inputValue() + '", note ' + await outsideNote(page));

    // A tick box: the first click toggles it (the size typed is applied too).
    await applySize(page, 'min', '', null);
    await page.locator(sizeBoxes.min).click(); await page.keyboard.type('15', { delay: 0 });
    const holiday = page.locator('#content tbody tr').filter({ has: page.locator('input[type=checkbox]') }).filter({ hasText: 'Holiday copy' }).first().locator('input[type=checkbox]');
    const was = await holiday.isChecked();
    await pressAt(page, holiday);
    await page.waitForTimeout(700);
    const after = page.locator('#content tbody tr').filter({ has: page.locator('input[type=checkbox]') }).filter({ hasText: 'Holiday copy' }).first().locator('input[type=checkbox]');
    expect(await after.isChecked(), 'the first click on the tick box toggled it').toBe(!was);
    await expect(page.locator(sizeBoxes.min)).toHaveValue('15');
    expect(await outsideNote(page), 'and the size was applied').not.toBeNull();
    notes.push('tick box: ok');
    await after.click();   // put it back

    // Tick all: typed, one click: the size applies and every shown row is ticked.
    await page.locator('#untickAllBtn').click();
    await page.locator(sizeBoxes.max).click(); await page.keyboard.type('250', { delay: 0 });   // 250 MB: no row hides
    const t0 = await tickedBoxes(page);
    await pressAt(page, page.locator('#tickAllBtn'));
    await page.waitForTimeout(700);
    expect(await tickedBoxes(page), 'Tick all ticked rows on the first click').toBeGreaterThan(t0);
    notes.push('Tick all: ok (ticked ' + t0 + ' -> ' + await tickedBoxes(page) + ')');

    // The red button opens the Final summary on the first click (never Confirm).
    await page.locator(sizeBoxes.max).click(); await page.keyboard.type('0', { delay: 0 });
    await pressAt(page, page.locator('#recycleBtn'));
    await expect(page.locator('#modalBox').getByRole('heading', { name: /Final summary/ })).toBeVisible({ timeout: 8000 });
    notes.push('red button: ok (Final summary opened, not confirmed)');
    await page.keyboard.press('Escape');
    if (await page.locator('#modalBox').isVisible()) await page.locator('#modalBox').getByRole('button', { name: /Cancel|Close/ }).first().click();

    // Export: the first click exports.
    await page.locator(sizeBoxes.max).click(); await page.keyboard.type('5', { delay: 0 });
    await pressAt(page, page.getByRole('button', { name: /Export selected to CSV/ }));
    await expect(page.getByText(/Exported [\d,]+ rows? to /)).toBeVisible({ timeout: 8000 });
    notes.push('Export: ok');
    testInfo.annotations.push({ type: 'first clicks', description: notes.join('; ') });
  });

  test('4. on a touch screen: type a size, tap another page, that page stays', async ({ browser }, testInfo) => {
    const ctx = await browser.newContext({ hasTouch: true, viewport: { width: 1366, height: 900 }, baseURL: testInfo.project.use.baseURL });   // a touch screen on a desktop-size window (the nav is beside the page, as on a tablet)
    try {
      const page = await ctx.newPage();
      await page.goto('/');
      await expect(page.locator('#results')).toBeVisible();
      await page.locator('#nav .nav-item', { hasText: 'Duplicates' }).first().tap();
      await expect(page.locator('#content h2', { hasText: 'Duplicates' })).toBeVisible();
      await page.locator(sizeBoxes.min).tap(); await page.keyboard.type('15', { delay: 0 });
      await touchTap(page, page.locator('#nav .nav-item').filter({ has: page.locator('.nav-label', { hasText: /^Pictures$/ }) }).first());
      await page.waitForTimeout(1200);
      await expect(page.locator('#catDups h3'), 'the Pictures page stays').toContainText('Duplicates in Pictures');
      await expect(page.locator('#content h2', { hasText: /^🗂️ Duplicates/ }), 'the Duplicates page is not drawn over it').toHaveCount(0);
    } finally { await ctx.close(); }
  });

  test('5. ticks in hidden rows stay, are counted, and are not in the CSV, the confirm list or the summary', async ({ page, request }, testInfo) => {
    const s = await state(request), tops = topGroups(s);
    await openDuplicates(page); await showAllRows(page);
    const rowsTicked0 = await tickedBoxes(page);
    expect(rowsTicked0, 'some copies are ticked to start with').toBeGreaterThan(0);
    // A row under another (a folder inside another) hides with it: each group is judged by its top row's size.
    const all = s.Duplicates || [], byId = Object.fromEntries(all.map(g => [g.Id, g]));
    const rootSize = g => { while (g.ParentId) g = byId[g.ParentId]; return Number(g.Size); };
    const hiddenTicksBelow = limit => { let n = 0; for (const g of all) if (rootSize(g) < limit) n += (g.Members || []).filter(m => m.Delete).length; return n; };
    await applySize(page, 'min', '100', 'KB');
    const hidden = await hiddenCount(page);
    const expected = hiddenTicksBelow(100 * KB);
    testInfo.annotations.push({ type: 'hidden ticks under 100 KB', description: 'page says ' + hidden + ', results say ' + expected });
    expect(hidden, 'the note counts the ticked copies in the rows the size hides').toBe(expected);
    expect(hidden).toBeGreaterThan(0);
    await expect(page.locator('#dupHiddenNote')).toContainText('not counted and won\'t be removed while hidden');
    // They are not in the CSV.
    const hiddenPaths = []; for (const g of all) if (rootSize(g) < 100 * KB) for (const m of g.Members || []) if (m.Delete) hiddenPaths.push(m.Path);
    await page.getByRole('button', { name: /Export selected to CSV/ }).click();
    const toast = await page.getByText(/Exported [\d,]+ rows? to /).first().innerText();
    const csvPath = /to (.+\.csv)/i.exec(toast.replace(/\s+/g, ' ')) && /to (.+\.csv)/i.exec(toast.replace(/\s+/g, ' '))[1];
    expect(csvPath, 'the toast names the CSV').toBeTruthy();
    const csv = fs.readFileSync(csvPath.trim(), 'utf8');
    for (const p of hiddenPaths) expect(csv, 'a hidden ticked copy is not in the CSV: ' + p).not.toContain(p);
    // Not in the confirm list nor the Final summary's list; the note is.
    await page.locator('#recycleBtn').click();
    const box = page.locator('#modalBox');
    await expect(box.getByRole('heading', { name: /Final summary/ })).toBeVisible();
    const boxText = await box.innerText();
    for (const p of hiddenPaths) expect(boxText, 'a hidden ticked copy is not in the Final summary: ' + p).not.toContain(p);
    expect(boxText).toMatch(new RegExp(hidden.toLocaleString('en-US') + ' more ticked cop(y is|ies are) in rows the filters hide'));
    await page.keyboard.press('Escape');
    if (await box.isVisible()) await box.getByRole('button', { name: /Cancel|Close/ }).first().click();

    // Tick all and Untick all touch only the shown rows; Untick all's tip says so.
    expect(await page.locator('#untickAllBtn').getAttribute('title')).toContain('every filter on All, no size and no category left out');
    await page.locator('#untickAllBtn').click();
    expect(await tickedBoxes(page), 'Untick all unticked the shown rows').toBe(0);
    expect(await hiddenCount(page), 'and left the hidden ticks').toBe(hidden);
    await page.locator('#tickAllBtn').click();
    expect(await hiddenCount(page), 'Tick all left the hidden rows as they were').toBe(hidden);
    await page.locator(sizeBoxes.clear).click();
    await page.waitForTimeout(500);
    expect(await outsideNote(page), 'no size now').toBeNull();
    // Under another filter (a category): the same rule.
    await page.locator('#content').getByLabel('Filter by category').selectOption('Music');
    await page.waitForTimeout(300);
    const outsideMusic = await hiddenCount(page);
    testInfo.annotations.push({ type: 'hidden ticks under category Music', description: String(outsideMusic) });
    expect(outsideMusic, 'ticks in other categories stay and are counted').toBeGreaterThan(0);
    await expect(page.locator('#dupHiddenNote')).toContainText('in rows the filters hide');
  });

  test('6. category pages: each page\'s tools cover only its category', async ({ page }, testInfo) => {
    await openDuplicates(page); await showAllRows(page);
    await page.locator('#untickAllBtn').click();
    expect(await tickedBoxes(page), 'nothing ticked').toBe(0);
    await goCategory(page, 'Pictures');
    await page.locator('#catDups').getByRole('button', { name: 'Tick all' }).first().click();
    const pictures = await page.locator('#catDups tbody tr input[type=checkbox]:checked').count();
    expect(pictures, 'Tick all on Pictures ticks picture copies').toBeGreaterThan(0);
    await goCategory(page, 'Music');
    expect(await page.locator('#catDups tbody tr input[type=checkbox]:checked').count(), 'Music has none ticked by the Pictures page').toBe(0);
    const note = await page.locator('#dupHiddenNote').innerText().catch(() => '');
    testInfo.annotations.push({ type: 'Music page note', description: note.trim() });
    expect(note, 'the Music page says ticks are in other categories').toMatch(/in other categories or in rows the filters hide/);
    // Export on the Music page: no picture in it.
    await page.locator('#catDups').getByRole('button', { name: 'Tick all' }).first().click();
    await page.getByRole('button', { name: /Export selected to CSV/ }).click();
    const toast = await page.getByText(/Exported [\d,]+ rows? to /).first().innerText();
    const csvPath = (/to (.+\.csv)/i.exec(toast.replace(/\s+/g, ' ')) || [])[1];
    const csv = fs.readFileSync(csvPath.trim(), 'utf8');
    expect(csv, 'Music CSV has music').toMatch(/Music|\.mp3/i);
    expect(csv, 'Music CSV has no picture page row').not.toMatch(/\\Pictures\\/);
    // Duplicates covers every category again.
    await openDuplicates(page);
    await expect(page.locator('#content').getByLabel('Filter by category')).toHaveValue('All');
    // Not covered here: a failed scan after a removal ("Scan again"): it needs a removal, which this check never makes.
  });

  test('7. the # hand-over to Visual compare: a new hash reloads the page, a bad hash falls back', async ({ page, context }, testInfo) => {
    await openDuplicates(page);
    await page.locator('#content').getByLabel('Filter by category').selectOption('Pictures');
    await applySize(page, 'min', '10', 'KB');
    const [photo] = await Promise.all([context.waitForEvent('page'), page.locator('#visualBtn').click()]);
    await photo.waitForLoadState();
    await expect(photo.locator('#sizeMin')).toHaveValue('10');
    // A new range, the same tab: the page loads again with the new hash.
    await applySize(page, 'min', '12', 'KB');
    let loads = 0; photo.on('load', () => { loads++; });
    await page.locator('#visualBtn').click();
    await expect(photo.locator('#sizeMin')).toHaveValue('12', { timeout: 8000 });
    await expect.poll(() => loads, { timeout: 8000, message: 'the tab loaded again' }).toBeGreaterThan(0);
    // A bad hash: nothing breaks, the boxes fall back.
    const base = photo.url().replace(/#.*$/, '');
    const errors = []; photo.on('pageerror', e => errors.push(e.message));
    await photo.goto(base + '#min=%E0%A4%A&minUnit=ZZ&max=abc&maxUnit=%00&n=1');
    await photo.waitForLoadState();
    await photo.waitForTimeout(800);
    testInfo.annotations.push({ type: 'bad hash', description: 'min "' + await photo.locator('#sizeMin').inputValue() + '" unit ' + await photo.locator('#sizeMinUnit').inputValue() + ', max "' + await photo.locator('#sizeMax').inputValue() + '" unit ' + await photo.locator('#sizeMaxUnit').inputValue() });
    await expect(photo.locator('#sizeMin')).toBeVisible();
    expect(await photo.locator('#sizeMinUnit').inputValue(), 'an unknown unit falls back to MB').toBe('MB');
    expect(errors, 'no script error').toEqual([]);
    // And the hash changing by itself reloads.
    await photo.goto(base + '#min=5&minUnit=KB&max=&maxUnit=MB&n=2');
    await expect(photo.locator('#sizeMin')).toHaveValue('5');
    await photo.evaluate(() => { location.hash = '#min=7&minUnit=KB&max=&maxUnit=MB&n=3'; });
    await expect(photo.locator('#sizeMin')).toHaveValue('7', { timeout: 8000 });
    await photo.close();
  });
});

const { test, expect } = require('@playwright/test');
const { openDuplicates, filterCategory, openVisualCompare, showAllRows, firstIdenticalGroup, folderName, rescan } = require('../support/helpers');
const { readInfo, listFiles } = require('../support/common');

// Step S10: each category page shows "Duplicates in <Name>" on top, with the Duplicates page's tools for that category only,
// and "Items to sort" (the move list) below. Ticks and filters are shared with the Duplicates page, except its Category filter.
// @pending: runs once step S10 (category-duplicates) is on main. Until then: npx.cmd playwright test --grep-invert @pending
const REFRESH = 15000;

// The category page, from the left list.
const openCategory = async (page, name) => {
  // From another page of the same tab by a click (a reload would forget the ticks and filters kept in the page).
  if (!(await page.locator('#results').isVisible().catch(() => false))) await page.goto('/');
  await expect(page.locator('#results')).toBeVisible();
  await page.locator('#nav .nav-item').filter({ has: page.locator('.nav-label', { hasText: new RegExp('^' + name + '$') }) }).first().click();
  await expect(page.locator('#content h2', { hasText: name })).toBeVisible();
};
const backToDuplicates = async page => {
  await page.locator('#nav .nav-item', { hasText: 'Duplicates' }).first().click();
  await expect(page.locator('#content h2', { hasText: 'Duplicates' })).toBeVisible();
};
// The rows of the duplicates part only (the move table below has checkboxes too).
const catRows = page => page.locator('#catDups tbody tr').evaluateAll(rows => rows
  .filter(r => r.querySelector('input[type=checkbox]'))
  .map(r => { const cell = r.querySelector('td.name-cell'); const nm = cell && cell.querySelector('.nm'); return { name: nm ? nm.innerText.replace('📁', '').trim() : '', ticked: r.querySelector('input[type=checkbox]').checked }; }));
const tickedHere = async page => (await catRows(page)).filter(r => r.ticked).length;
// The ticked rows of one category on the Duplicates page.
const tickedOnDuplicates = async (page, category) => {
  await backToDuplicates(page);
  await filterCategory(page, category);
  await showAllRows(page);
  return page.locator('#content tbody tr').evaluateAll(rows => rows.filter(r => { const c = r.querySelector('input[type=checkbox]'); return c && c.checked; }).length);
};
const finalSummary = async page => {
  await page.getByRole('button', { name: /Move selected to Recycle Bin/ }).first().click();
  const box = page.locator('#modalBox');
  await expect(box.getByRole('heading', { name: /Final summary/ })).toBeVisible();
  return box;
};

test.describe('category pages show their own duplicates @pending', () => {
  test.afterEach(async ({ request }) => { await rescan(request); });

  test('Documents: the duplicates sit above the items to sort', async ({ page }) => {
    await openCategory(page, 'Documents');
    await expect(page.locator('#catDups h3')).toContainText('Duplicates in Documents');
    await expect(page.locator('#catDups .dry')).toBeVisible();
    await expect(page.locator('#catMove h3')).toHaveText('Items to sort');
    await expect(page.locator('#moveTable')).toBeVisible();
    await expect(page.locator('#catDups tbody tr').first()).toBeVisible();
    const a = await page.locator('#catDups').boundingBox(), b = await page.locator('#catMove').boundingBox();
    expect(a.y + a.height, 'the duplicates end before the move list starts').toBeLessThanOrEqual(b.y + 1);
    // The Duplicates page's tools, for this category only: no Category filter, but Match, Drive, Tier, Tick all, the red button.
    await expect(page.locator('#catDups').getByLabel('Filter by category')).toHaveCount(0);
    for (const l of ['Filter by relation', 'Filter by drive', 'Filter by tier']) await expect(page.locator('#catDups').getByLabel(l)).toBeVisible();
    await expect(page.locator('#catDups #tickAllBtn')).toBeVisible();
    await expect(page.getByRole('button', { name: /Move selected to Recycle Bin/ })).toBeVisible();
    // Only this category's rows are in the list.
    const names = (await catRows(page)).map(r => r.name);
    expect(names.length).toBeGreaterThan(0);
    for (const n of names) expect(n, 'no picture, song or movie row on the Documents page').not.toMatch(/\.(jpg|mp3|mp4)$|^Holiday|^Album|^Box set/);
  });

  test('the Final summary lists this page\'s ticks and says how many more are elsewhere', async ({ page }) => {
    const fixture = readInfo().fixtureDir;
    const before = listFiles(fixture).length;
    await openCategory(page, 'Documents');
    expect(await tickedHere(page), 'the Documents page has ticked copies').toBeGreaterThan(0);
    const box = await finalSummary(page);
    await expect(box).toContainText(/more ticked cop(y is|ies are) in other categories or in rows the filters hide/);
    await expect(box, 'no Pictures or Music rows in a Documents summary').not.toContainText(/Holiday|IMG_10|Album|\.mp3/);
    await box.getByRole('button', { name: 'Cancel' }).click();
    await expect(page.locator('#modal')).toBeHidden();
    expect(listFiles(fixture).length, 'Cancel moved nothing').toBe(before);
  });

  test('Tick all and Untick all act on this category only; ticks elsewhere stay', async ({ page }) => {
    // Pictures: untick all there, so a Tick all on Documents that leaked would show.
    await openDuplicates(page);
    await filterCategory(page, 'Pictures');
    await page.getByRole('button', { name: 'Untick all', exact: true }).click();
    expect(await tickedOnDuplicates(page, 'Pictures'), 'Pictures start with no ticks').toBe(0);
    const musicBefore = await tickedOnDuplicates(page, 'Music');
    await openCategory(page, 'Documents');
    await page.locator('#catDups').getByRole('button', { name: 'Untick all' }).click();
    expect(await tickedHere(page), 'Untick all clears this page').toBe(0);
    await page.locator('#catDups').getByRole('button', { name: 'Tick all', exact: true }).click();
    const documentsTicked = await tickedHere(page);
    expect(documentsTicked, 'Tick all ticks the Documents rows').toBeGreaterThan(0);
    expect(await tickedOnDuplicates(page, 'Pictures'), 'Tick all on Documents ticked no picture').toBe(0);
    expect(await tickedOnDuplicates(page, 'Music'), 'Music ticks are as they were').toBe(musicBefore);
    // Untick all on Documents leaves the Music ticks alone.
    await openCategory(page, 'Documents');
    await page.locator('#catDups').getByRole('button', { name: 'Untick all' }).click();
    expect(await tickedOnDuplicates(page, 'Music'), 'Untick all on Documents left Music alone').toBe(musicBefore);
  });

  test('a filter set on Documents shows on Duplicates, but the Category filter there never changes', async ({ page }) => {
    await openDuplicates(page);
    await filterCategory(page, 'Music');
    await openCategory(page, 'Documents');
    const pick = async label => {
      const sel = page.locator('#catDups').getByLabel(label);
      const values = await sel.locator('option').evaluateAll(o => o.map(x => x.value));
      if (values.length < 2) return null;
      await sel.selectOption(values[1]);
      return values[1];
    };
    const rel = await pick('Filter by relation');
    expect(rel, 'Documents offers a match filter').not.toBeNull();
    const drive = await pick('Filter by drive');
    const tier = await pick('Filter by tier');
    await backToDuplicates(page);
    await expect(page.getByLabel('Filter by relation')).toHaveValue(rel);
    if (drive) await expect(page.getByLabel('Filter by drive')).toHaveValue(drive);
    if (tier) await expect(page.getByLabel('Filter by tier')).toHaveValue(tier);
    await expect(page.locator('#content').getByLabel('Filter by category'), 'the Category filter stays on Music').toHaveValue('Music');
    // And back: Documents keeps the filters and shows no Category filter.
    await openCategory(page, 'Documents');
    await expect(page.locator('#catDups').getByLabel('Filter by category')).toHaveCount(0);
  });

  test('Pictures: Visual compare opens the review tab, and the ticks are shared', async ({ page }) => {
    await openCategory(page, 'Pictures');
    await expect(page.locator('#catDups h3')).toContainText('Duplicates in Pictures');
    const [review] = await Promise.all([page.context().waitForEvent('page'), page.locator('#catDups #visualBtn').click()]);
    await review.waitForLoadState('domcontentloaded');
    await expect(review.getByText('folder groups of photos')).toBeVisible();
    await showAllRows(review);
    const { going } = firstIdenticalGroup(review);
    const name = await folderName(going);
    const reviewBox = review.getByLabel('Remove the folder ' + name, { exact: true });
    const hereBox = page.locator('#catDups tbody tr', { hasText: name }).filter({ has: page.locator('input[type=checkbox]') }).first().locator('input[type=checkbox]');
    await showAllRows(page);
    await expect(reviewBox).toBeChecked();
    await expect(hereBox).toBeChecked();
    await reviewBox.uncheck();
    await expect(hereBox, 'the category page shows the tick removed in Visual compare').not.toBeChecked({ timeout: REFRESH });
    await hereBox.check();
    await expect(reviewBox, 'Visual compare shows the tick made on the category page').toBeChecked({ timeout: REFRESH });
  });

  test('a category with no duplicates says so', async ({ page }) => {
    await openCategory(page, 'Movies');
    await expect(page.locator('#catDups h3')).toContainText('Duplicates in Movies');
    await expect(page.locator('#catNoDups')).toHaveText('No duplicates in Movies.');
    await expect(page.locator('#catDupLimit')).toHaveCount(0);
    await expect(page.locator('#catMove h3')).toHaveText('Items to sort');
    await expect(page.locator('#moveTable')).toBeVisible();
  });
});

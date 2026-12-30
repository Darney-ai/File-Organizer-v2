const { expect } = require('@playwright/test');
const { readInfo } = require('./common');

// The date form the pages show: 2026-12-29 01:04
exports.DATE = /\d{4}-\d\d-\d\d \d\d:\d\d/;

// Scans the made-up folder again (fresh results, default ticks) and waits until the new results are in.
exports.rescan = async request => {
  const before = (await (await request.get('/api/state')).json()).ScanId;
  const r = await request.post('/api/scan', { data: { paths: [readInfo().scanRoot], resume: false, duplicatesOnly: false } });
  expect(r.ok(), 'the scan starts').toBeTruthy();
  await expect.poll(async () => { const s = await (await request.get('/api/state')).json(); return s.Scanned && s.ScanId !== before; }, { timeout: 120000, intervals: [500] }).toBe(true);
};

// The results page, on its Duplicates view.
exports.openDuplicates = async page => {
  await page.goto('/');
  await expect(page.locator('#results')).toBeVisible();
  await page.locator('#nav .nav-item', { hasText: 'Duplicates' }).first().click();
  await expect(page.locator('#content h2', { hasText: 'Duplicates' })).toBeVisible();
};

// Filters the Duplicates page to one category.
exports.filterCategory = async (page, name) => {
  await page.locator('#content').getByLabel('Filter by category').selectOption(name);
};

// Collects everything that goes wrong in a page: script errors, console errors, failed requests.
exports.watch = (page, problems, label) => {
  const at = () => (label ? label + ': ' : '');
  page.on('pageerror', e => problems.push(`${at()}script error: ${e.message}`));
  page.on('console', m => { if (m.type() === 'error' && !/favicon/.test(m.text() + (m.location().url || ''))) problems.push(`${at()}console error: ${m.text()}`); });
  page.on('response', r => { if (r.status() >= 400 && !/favicon\.ico/.test(r.url())) problems.push(`${at()}HTTP ${r.status()}: ${r.url()}`); });
};

// Opens Visual compare from the Duplicates page by a normal click; returns the new tab.
exports.openVisualCompare = async page => {
  await exports.openDuplicates(page);
  await exports.filterCategory(page, 'Pictures');
  const [review] = await Promise.all([page.context().waitForEvent('page'), page.locator('#visualBtn').click()]);
  await review.waitForLoadState('domcontentloaded');
  await expect(review.getByText('folder groups of photos')).toBeVisible();
  return review;
};

// The names of the folder groups on the Visual compare page, in the order shown.
exports.groupTitles = review => review.locator('.group-title, h3').allInnerTexts();

// Shows every row on one page, on the Duplicates page and on Visual compare, so a group can be found by its name.
exports.showAllRows = async (page) => {
  // The rows-per-page bar shows only when there are more rows than its smallest size.
  const all = page.getByRole('button', { name: '200', exact: true });
  if (await all.count()) await all.last().click();
};

// The Remove checkbox of a folder on the Duplicates page, found by the folder's name.
exports.dupsFolderBox = (page, name) => page.locator('#content tbody tr', { hasText: name }).filter({ has: page.locator('input[type=checkbox]') }).first().locator('input[type=checkbox]');

// The first group of identical folders on Visual compare: its row, the folder that goes and the folder that stays.
exports.firstIdenticalGroup = review => {
  const row = review.locator('section.group.folder', { hasText: 'Identical folders' }).first();
  return { row, going: row.locator('.folder-row.remove').first(), staying: row.locator('.folder-row.keep').first() };
};
exports.folderName = async el => (await el.locator('.name').first().innerText()).replace('📁', '').trim();

// Every row of the Duplicates list that has a Remove box: the file or folder name (first line of the Name cell), whether
// it is ticked for removal, and the cell's whole text (it holds the "suggested keeper" and similar badges).
exports.dupRows = page => page.locator('#content tbody tr').evaluateAll(rows => rows
  .filter(r => r.querySelector('input[type=checkbox]'))
  .map(r => { const cell = r.querySelector('td.name-cell'); const nm = cell && cell.querySelector('.nm'); const text = cell ? cell.innerText.trim() : ''; return { name: nm ? nm.innerText.replace('📁', '').trim() : '', ticked: r.querySelector('input[type=checkbox]').checked, text: text.replace(/\s+/g, ' ') }; }));

// Starts a scan of the made-up folder and holds it (pause) while step 4, Compare folders, runs, so the page can be looked at
// without a race. Returns a function that lets the scan go on and waits for its results.
exports.holdStep4 = async request => {
  const before = (await (await request.get('/api/state')).json()).ScanId;
  const started = await request.post('/api/scan', { data: { paths: [readInfo().scanRoot], resume: false, duplicatesOnly: false } });
  expect(started.ok(), 'the scan starts').toBeTruthy();
  await expect.poll(async () => {
    const p = await (await request.get('/api/progress')).json();
    // Phase 'folders' is step 4; LiveReady says the list of duplicates found so far can be asked for.
    if (p.Phase === 'folders' && p.LiveReady && !p.Paused) await request.post('/api/scan-pause', { data: { paused: true } });
    return p.Phase === 'folders' && !!p.LiveReady && !!p.Paused;
  }, { message: 'the scan reaches step 4 and pauses there', timeout: 60000, intervals: [25] }).toBe(true);
  return async () => {
    await request.post('/api/scan-pause', { data: { paused: false } });
    await expect.poll(async () => { const s = await (await request.get('/api/state')).json(); return s.Scanned && s.ScanId !== before; }, { timeout: 90000, intervals: [500] }).toBe(true);
  };
};

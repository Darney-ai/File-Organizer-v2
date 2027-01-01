const { test, expect } = require('@playwright/test');
const { watch, rescan, openVisualCompare } = require('../support/helpers');
const { readInfo, listFiles } = require('../support/common');

// Buttons that change or open real things. They get their own tests of the confirmation step (final-summary.spec.js);
// the others open File Explorer, the photo app or a save folder on the person's screen, or stop the private organizer.
const LEFT_OUT = /remove|move selected|apply|start moving|confirm|delete|quit|show in folder|open in photo app|open folder|collect testing data|save scan|empty folders/i;

// Clicks every button of a view, one after the other, each from a fresh page, and notes what went wrong.
// A view with many rows has the same kind of button in every row: the first few different ones stand for them.
// A row's Location (.loc, a button by its role, named by its path) opens File Explorer: never clicked here either.
const MAX_BUTTONS = 14;
async function sweep(page, problems, { prepare, scope, label, keep = [] }) {
  await prepare();
  // A row's Location is a control (class loc, role button) that opens File Explorer: never clicked here.
  const texts = await scope().getByRole('button').evaluateAll(els => els.filter(e => !e.classList.contains('loc')).map(e => e.innerText));
  const names = [...new Set(texts.map(t => t.trim()).filter(t => t && !LEFT_OUT.test(t)))].slice(0, MAX_BUTTONS);
  expect(names.length, label + ' has buttons').toBeGreaterThan(0);
  for (const name of names) {
    // A click can change what the page offers (answering a question removes it from "Needs your choice"): then this view is done.
    let why = null;
    await prepare().catch(e => { why = String(e.message).split('\n')[0]; });
    if (why) { if (process.env.FO_VERBOSE) console.log(`  [${label}] the view changed, stopping here (${why})`); break; }
    const button = scope().getByRole('button', { name, exact: true }).and(page.locator(':not(.loc)')).first();
    if (!(await button.isVisible()) || !(await button.isEnabled())) continue;
    const before = problems.length, t0 = Date.now();
    await button.click({ timeout: 5000 });
    await page.waitForLoadState('networkidle');
    if (process.env.FO_VERBOSE) console.log(`  [${label}] "${name}" ${Date.now() - t0} ms`);
    for (const extra of page.context().pages()) if (extra !== page && !keep.includes(extra)) await extra.close().catch(() => {});
    if (problems.length > before) problems.splice(before, 0, `${label}, after clicking "${name}":`);
  }
}

test.describe('every button', () => {
  test.setTimeout(10 * 60 * 1000);
  test.afterEach(async ({ request }) => { await rescan(request); });
  // Belt and braces: a request that would open File Explorer or the photo app never reaches the organizer from these tests.
  test.beforeEach(async ({ context }) => { await context.route(/\/api\/(open-location|open-folder|photo-open)(\?|$)/, route => route.abort()); });

  test('every button on the results pages works without errors', async ({ page }) => {
    const problems = [];
    watch(page, problems);
    page.context().on('page', p => watch(p, problems, 'a new tab'));
    await page.goto('/');
    await expect(page.locator('#results')).toBeVisible();
    const all = await page.locator('#nav .nav-item .nav-label').allInnerTexts();
    const views = ['Duplicates', 'Needs your choice', 'Pictures', 'Documents', 'Movies', 'Not touched', 'Review & move'].filter(v => all.includes(v));
    expect(views).toContain('Duplicates');
    for (const view of views) {
      await sweep(page, problems, {
        label: view,
        prepare: async () => { await page.goto('/'); await expect(page.locator('#results')).toBeVisible(); const item = page.locator('#nav .nav-item', { hasText: view }).first(); await expect(item).toBeVisible({ timeout: 3000 }); await item.click(); },
        scope: () => page.locator('#content, #nav .nav-actions'),
      });
    }
    expect(problems, problems.join('\n')).toEqual([]);
    expect(listFiles(readInfo().fixtureDir).length, 'no file moved').toBe(readInfo().fileCount);
  });

  test('every button on Visual compare works without errors', async ({ page }) => {
    const problems = [];
    watch(page, problems);
    let review = await openVisualCompare(page);
    const url = review.url();
    watch(review, problems, 'Visual compare');
    await sweep(review, problems, {
      label: 'Visual compare',
      keep: [page],
      prepare: async () => { await review.goto(url); await expect(review.getByText(/folder groups of photos/)).toBeVisible(); await review.locator('button.fold').first().click(); await expect(review.locator('.tiles img').first()).toBeVisible(); },
      scope: () => review.locator('body'),
    });
    expect(problems, problems.join('\n')).toEqual([]);
  });
});

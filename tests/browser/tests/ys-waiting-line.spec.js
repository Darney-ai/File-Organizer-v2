const { test, expect } = require('@playwright/test');
const { openDuplicates, filterCategory, rescan } = require('../support/helpers');

// S41's waiting line: common.js asks /api/waiting (every second, while a request has had no answer for a second) only on a page that
// has #waitBox, which only the Duplicates page has. Visual compare never asks it, however slow a request is. A slow request is
// made here by holding a page's own request for 2.5 s in the browser (page.route): nothing is changed on the organizer.
// The organizer's own line ("Waiting for Windows to ...") shows only while Windows itself is slow, which this fixture cannot make:
// so what is checked is the asking, and that no line shows when the answer is empty.
const HOLD_MS = 2500;
const countWaiting = page => { const seen = []; page.on('request', r => { if (/\/api\/waiting(\?|$)/.test(r.url())) seen.push(r.url()); }); return seen; };

test.describe('the waiting line (S41)', () => {
  test.afterEach(async ({ request }) => { await rescan(request); });

  test('Visual compare never asks /api/waiting: open, tick, Tick all, Final summary, even with a slow request', async ({ page, context }) => {
    await openDuplicates(page); await filterCategory(page, 'Pictures');
    const [review] = await Promise.all([context.waitForEvent('page'), page.locator('#visualBtn').click()]);
    const seen = countWaiting(review);
    await review.waitForLoadState('domcontentloaded');
    await expect(review.locator('#tickedText')).toBeVisible();
    await expect(review.locator('#waitBox'), 'this page has no waiting line').toHaveCount(0);
    // a tick, held for 2.5 s: more than the second after which a page with the line would ask
    let held = 0;
    await review.route('**/api/photo-ticks', async route => { held++; await new Promise(r => setTimeout(r, HOLD_MS)); await route.continue(); });
    await review.locator('#untickAllBtn').click();
    await review.waitForTimeout(HOLD_MS + 800);
    await review.unroute('**/api/photo-ticks');
    expect(held, 'the tick request really was held for 2.5 s (so the test is not vacuous)').toBeGreaterThan(0);
    await review.locator('#tickAllBtn').click();
    await expect(review.locator('#tickedText')).toContainText('ticked for removal');
    await review.locator('#recycleBtn').click();
    await expect(review.locator('#modalBox').getByRole('heading', { name: /Final summary/ })).toBeVisible();
    await review.waitForTimeout(1500);
    await review.locator('#modalBox').getByRole('button', { name: 'Cancel' }).click();
    expect(seen, 'Visual compare asked /api/waiting: ' + seen.join(', ')).toEqual([]);
    await review.close();
  });

  test('the Duplicates page asks /api/waiting while a request waits, and shows no line when the answer is empty', async ({ page }) => {
    await openDuplicates(page);
    const seen = countWaiting(page);
    await expect(page.locator('#waitBox')).toHaveCount(1);
    await expect(page.locator('#waitBox'), 'no line while nothing waits').toBeHidden();
    // a request of the page held for 2.5 s: Untick all sends its ticks
    await page.route('**/api/ticks', async route => { await new Promise(r => setTimeout(r, HOLD_MS)); await route.continue(); });
    await page.locator('#untickAllBtn').click();   // sends the changed ticks to /api/ticks
    await expect.poll(() => seen.length, { message: '/api/waiting is asked once a request is a second old', timeout: 6000 }).toBeGreaterThan(0);
    await expect(page.locator('#waitBox'), 'the organizer has nothing to say (no Windows wait), so no line shows').toBeHidden();
    await page.waitForTimeout(HOLD_MS);
    await page.unroute('**/api/ticks');
    const after = seen.length;
    await page.waitForTimeout(2500);
    expect(seen.length, 'no more asks once every request has its answer').toBe(after);
  });
});

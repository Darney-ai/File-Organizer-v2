const { test, expect } = require('@playwright/test');
const { openDuplicates, filterCategory, openVisualCompare, rescan } = require('../support/helpers');

// A picture is asked for only once its tile is in the document (isConnected): a stand-in page lets a mistake there through.
async function expectPicturesLoaded(page, atLeast) {
  await expect.poll(() => page.evaluate(() => {
    const imgs = [...document.querySelectorAll('#groups img')];
    return imgs.length > 0 && imgs.every(i => i.complete && i.naturalWidth > 0) ? imgs.length : 0;
  }), { timeout: 20000 }).toBeGreaterThanOrEqual(atLeast);
}

test.describe('Visual compare', () => {
  test.afterEach(async ({ request }) => { await rescan(request); });

  test('one click opens one new tab and it shows the photo groups', async ({ page }) => {
    await openDuplicates(page);
    await filterCategory(page, 'Pictures');
    const before = page.context().pages().length;
    const [review] = await Promise.all([page.context().waitForEvent('page'), page.locator('#visualBtn').click()]);
    await review.waitForLoadState('domcontentloaded');
    expect(review.url(), 'the tab is the photo review page').toMatch(/\/photos(#.*)?$/);   // S30: the size range goes after the #
    await expect(review.getByText('DRY RUN')).toBeVisible();
    await expect(review.getByText(/folder groups of photos/)).toBeVisible();
    expect(page.context().pages().length, 'exactly one tab was added').toBe(before + 1);
    // a second click goes to the same tab
    await page.locator('#visualBtn').click();
    await expect.poll(() => page.context().pages().length).toBe(before + 1);
  });

  test('the pictures of a photo group are really loaded', async ({ page }) => {
    const review = await openVisualCompare(page);
    // the file groups (identical photos in one folder) are on the last page
    await expect(review.locator('#groups section.group').first()).toBeVisible();
    const open = review.locator('button.fold').first();
    await open.click();
    await expectPicturesLoaded(review, 8);
  });

  test('a folder row opens and closes, and names each photo\'s folder', async ({ page }) => {
    const review = await openVisualCompare(page);
    const row = review.locator('section.group.folder').first();
    const fold = row.locator('button.fold');
    await expect(fold).toHaveText(/Show the photos/);
    await fold.click();
    await expect(fold).toHaveText(/Hide the photos/);
    await expect(row.locator('.tiles img').first()).toBeVisible();
    await expect(row.getByText(/In “/).first()).toBeVisible();
    await fold.click();
    await expect(fold).toHaveText(/Show the photos/);
    await expect(row.locator('.tiles')).toHaveCount(0);
  });

  test('rows per page: 50 at first, 100 and 25 from the bottom bar, the first group stays', async ({ page }) => {
    const review = await openVisualCompare(page);
    const cards = review.locator('#groups section.group');
    await expect(review.getByText('Rows per page:')).toHaveCount(2);
    await expect(cards).toHaveCount(50);
    await expect(review.locator('#pagerTop')).toContainText(/Page 1 of 2/);
    await review.locator('#pagerBottom').getByRole('button', { name: 'Next' }).click();
    const firstOnPage2 = (await cards.first().locator('b').first().innerText()).trim();
    await review.locator('#pagerBottom').getByRole('button', { name: '100', exact: true }).click();
    await expect(review.locator('#pagerBottom').getByRole('button', { name: '100', exact: true })).toHaveAttribute('aria-pressed', 'true');
    await expect(review.locator('#groups')).toContainText(firstOnPage2);
    await review.locator('#pagerBottom').getByRole('button', { name: '25', exact: true }).click();
    await expect(cards).toHaveCount(25);
    await expect(review.locator('#pagerTop')).toContainText(/Page \d+ of 3/);
  });

  test('Page Down in the large view goes from one group to the next', async ({ page }) => {
    const review = await openVisualCompare(page);
    await review.locator('#pagerBottom').getByRole('button', { name: '100', exact: true }).click();
    const first = review.locator('section.group.folder').nth(0);
    await first.locator('button.fold').click();
    await review.locator('section.group.folder').nth(1).locator('button.fold').click();
    await expectPicturesLoaded(review, 4);
    await first.locator('button.thumb').first().click();
    await expect(review.locator('#viewer')).toBeVisible();
    const pathOf = () => review.locator('#viewerPath').innerText();
    const a = await pathOf();
    await review.keyboard.press('PageDown');
    await expect.poll(pathOf).not.toBe(a);
    await review.keyboard.press('PageUp');
    await expect.poll(pathOf).toBe(a);
    await review.keyboard.press('Escape');
    await expect(review.locator('#viewer')).toBeHidden();
  });
});

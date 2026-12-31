const { test, expect } = require('@playwright/test');
const { openDuplicates, rescan } = require('../support/helpers');
const { readInfo, listFiles } = require('../support/common');

const countFiles = dir => listFiles(dir).length;

test.describe('removing duplicates asks first', () => {
  test.afterEach(async ({ request }) => { await rescan(request); });

  test('the red button shows the Final summary, and Cancel leaves every file where it is', async ({ page }) => {
    const fixture = readInfo().fixtureDir;
    const before = countFiles(fixture);
    await openDuplicates(page);
    await page.getByRole('button', { name: /Move selected to Recycle Bin/ }).click();
    const box = page.locator('#modalBox');
    await expect(box.getByRole('heading', { name: /Final summary/ })).toBeVisible();
    await expect(box).toContainText('This frees about');
    await expect(box).toContainText('Each one and the copy that stays are hashed again first');
    await expect(box.getByRole('button', { name: 'Cancel' })).toBeVisible();
    await box.getByRole('button', { name: 'Cancel' }).click();
    await expect(page.locator('#modal')).toBeHidden();
    expect(countFiles(fixture), 'no file moved').toBe(before);
  });

  test('with nothing ticked the red button removes nothing', async ({ page }) => {
    await openDuplicates(page);
    await page.getByRole('button', { name: 'Untick all' }).click();
    await expect(page.getByText('Nothing selected')).toBeVisible();
    await expect(page.getByRole('button', { name: /Move selected to Recycle Bin/ }), 'the red button is off').toBeDisabled();
  });
});

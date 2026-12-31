const { test, expect } = require('@playwright/test');
const { readInfo, listFiles } = require('../support/common');
const { holdStep4 } = require('../support/helpers');

// While step 4 (Compare folders) runs, "Duplicates found so far" is read-only: just for looking at what was found.
// Needs S21 (live-list-identical, checked on d3fc7d8): the live list is read-only and leaves out files inside two identical folders.
test.describe('Duplicates found so far, during step 4', () => {
  test.setTimeout(120000);

  test('the list is read-only, lists nothing inside two identical folders, and a removal request is refused', async ({ page, request }) => {
    await page.goto('/');
    await expect(page.locator('#results')).toBeVisible();
    const release = await holdStep4(request);
    try {
      await page.goto('/');
      await expect(page.locator('#scanning')).toBeVisible();
      await page.locator('#liveBtn').click();
      const rows = page.locator('#liveBody tr');
      await expect(rows.first()).toBeVisible({ timeout: 20000 });
      // read-only: no tick boxes, no Remove column, no "removed so far", no remove button
      await expect(page.locator('#scanning input[type=checkbox]')).toHaveCount(0);
      await expect(page.locator('#scanning th', { hasText: 'Remove' })).toHaveCount(0);
      await expect(page.locator('#scanning')).not.toContainText('removed so far');
      await expect(page.locator('#scanning').getByRole('button', { name: /remove|recycle/i })).toHaveCount(0);
      // nothing inside two identical folders is listed (Holiday and Holiday copy, Many\SetNN and SetNN copy)
      const text = await page.locator('#liveBody').innerText();
      expect(text, 'no file of two identical folders').not.toMatch(/IMG_100\d|\bp[12]\.jpg/);
      // a removal request is refused, and nothing is removed
      const filesBefore = listFiles(readInfo().fixtureDir).length;
      const removal = await request.post('/api/live-remove', { data: { paths: [] } });
      expect(removal.status()).toBe(404);
      expect(await removal.text()).toContain('Not found');
      expect(listFiles(readInfo().fixtureDir).length, 'nothing was removed').toBe(filesBefore);
    } finally {
      await release();
    }
  });
});

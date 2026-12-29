const { test, expect } = require('@playwright/test');
const { readInfo } = require('../support/common');

// While step 4 (Compare folders) runs, "Duplicates found so far" is read-only: just for looking at what was found.
// @pending: runs once step S21 (live-list-identical) is on main. Until then: npx.cmd playwright test --grep-invert @pending
test.describe('Duplicates found so far, during step 4 @pending', () => {
  test.setTimeout(120000);

  test('the list is read-only, lists nothing inside two identical folders, and a removal request is refused', async ({ page, request }) => {
    const before = (await (await request.get('/api/state')).json()).ScanId;
    await page.goto('/');
    await expect(page.locator('#results')).toBeVisible();
    const started = await request.post('/api/scan', { data: { paths: [readInfo().scanRoot], resume: false, duplicatesOnly: false } });
    expect(started.ok()).toBeTruthy();
    // Wait for step 4 and hold the scan there (pause), so the list can be looked at without a race.
    let phase = '';
    await expect.poll(async () => {
      const p = await (await request.get('/api/progress')).json();
      phase = JSON.stringify(p);
      if (/Compar/i.test(phase) && !p.Paused) await request.post('/api/scan-pause', { data: { paused: true } });
      return /Compar/i.test(phase);
    }, { timeout: 60000, intervals: [25] }).toBe(true);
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
      const filesBefore = require('../support/common').listFiles(readInfo().fixtureDir).length;
      const removal = await request.post('/api/live-remove', { data: { paths: [] } });
      expect(removal.status()).toBe(404);
      expect(await removal.text()).toContain('Not found');
      expect(require('../support/common').listFiles(readInfo().fixtureDir).length, 'nothing was removed').toBe(filesBefore);
    } finally {
      await request.post('/api/scan-pause', { data: { paused: false } });
      await expect.poll(async () => { const s = await (await request.get('/api/state')).json(); return s.Scanned && s.ScanId !== before; }, { timeout: 90000, intervals: [500] }).toBe(true);
    }
  });
});

const { test, expect } = require('@playwright/test');
const { rescan } = require('../support/helpers');

// S29: the header reads Prevent sleep, New scan, Quit (left to right). Looked at by position on the page, not by the order in
// the file, and kept as a picture in the report.
// @pending: needs S29 (header order), in main with the next release.
test.describe('the header controls @pending', () => {
  test('Prevent sleep comes before New scan, then Quit', async ({ page, request }, testInfo) => {
    await rescan(request);
    await page.goto('/');
    await expect(page.locator('#results')).toBeVisible();
    const boxes = {};
    for (const id of ['sleepBtn', 'newScanBtn', 'quitBtn']) {
      const el = page.locator('#' + id);
      await expect(el, id + ' is shown').toBeVisible();
      boxes[id] = await el.boundingBox();
    }
    const order = Object.keys(boxes).sort((a, b) => boxes[a].x - boxes[b].x).map(id => ({ sleepBtn: 'Prevent sleep', newScanBtn: 'New scan', quitBtn: 'Quit' }[id]));
    testInfo.annotations.push({ type: 'header order', description: order.join(', ') });
    const shot = await page.locator('header').screenshot();
    await testInfo.attach('header', { body: shot, contentType: 'image/png' });
    if (process.env.FO_SHOT_DIR) require('fs').writeFileSync(require('path').join(process.env.FO_SHOT_DIR, 'header-' + testInfo.project.name + '.png'), shot);
    expect(order, 'left to right').toEqual(['Prevent sleep', 'New scan', 'Quit']);
  });
});

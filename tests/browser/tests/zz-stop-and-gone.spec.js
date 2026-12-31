const { test, expect } = require('@playwright/test');
const fs = require('fs');
const path = require('path');
const { openDuplicates, filterCategory } = require('../support/helpers');
const { readInfo } = require('../support/common');

// S38-3 / B5, for a short run of its own (FO_STOP_RUN=1, run after the main suite): this spec STOPS the private organizer, so it
// is skipped in every other run. A broken settings file (the private copy's own, under the run folder) before a scan: the page
// shows the stop box (#fatalBox) and the organizer exits; the Visual compare tab, which pings, then shows the gone box (#goneBox).
test.skip(!process.env.FO_STOP_RUN, 'stops the organizer: only in the short run of its own (FO_STOP_RUN=1)');
const nullTexts = page => page.evaluate(() => { const out = []; const w = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT); for (let n = w.nextNode(); n; n = w.nextNode()) if (/^\s*(null|undefined)\s*$/.test(n.nodeValue)) out.push('text'); return out; });

test('a broken settings file: the stop box on the Duplicates page, the gone box in Visual compare', async ({ page, context }) => {
  const info = readInfo();
  const settings = path.join(info.runDir, 'app', 'Organize-Files.settings.json');
  expect(fs.existsSync(settings), 'the private copy has a settings file').toBeTruthy();
  await openDuplicates(page); await filterCategory(page, 'Pictures');
  const [review] = await Promise.all([context.waitForEvent('page'), page.locator('#visualBtn').click()]);
  await review.waitForLoadState('domcontentloaded');
  await expect(review.locator('#tickedText')).toBeVisible();
  await expect(review.locator('#goneBox')).toBeHidden();
  fs.writeFileSync(settings, '{ this is not valid json', 'utf8');
  await page.locator('#newScanBtn').click();
  // the folder box lists the drives first: only the made-up drive is ticked, and no real folder is opened
  await page.locator('#browseScan').click();
  await expect(page.locator('#folderModal')).toBeVisible();
  await page.locator('#folderModal .pick').filter({ hasText: new RegExp('💽 ' + info.letter + ':') }).locator('input[type=checkbox]').check();
  await page.locator('#addSelected').click();
  await page.locator('#startScan').click();
  const fatal = page.locator('#fatalBox');
  await expect(fatal, 'the stop box shows').toBeVisible({ timeout: 30000 });
  await expect(fatal).toContainText('⛔');
  await expect(fatal).toContainText('The organizer has stopped. Fix the settings file, then start the organizer again (Start File Organizer.bat).');
  expect(await nullTexts(page), 'no "null" text in the stop box page').toEqual([]);
  await expect(review.locator('#goneBox'), 'the Visual compare tab says the organizer is gone').toBeVisible({ timeout: 60000 });
  await expect(review.locator('#goneBox')).toContainText('The organizer is no longer running');
  await expect(review.locator('#goneBox')).toContainText('To go on, start it again with Start File Organizer.');
  expect(await nullTexts(review), 'no "null" text in the gone box page').toEqual([]);
});

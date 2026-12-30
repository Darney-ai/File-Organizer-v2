const { test, expect } = require('@playwright/test');
const { openDuplicates, filterCategory, openVisualCompare, showAllRows, dupsFolderBox, firstIdenticalGroup, folderName, rescan } = require('../support/helpers');

// The two tabs tell each other about ticks within their 10-second refresh.
const REFRESH = 15000;

test.describe('ticks between the Duplicates tab and Visual compare', () => {
  test.afterEach(async ({ request }) => { await rescan(request); });

  test('a tick removed in Visual compare shows on the Duplicates tab, and back', async ({ page }) => {
    await openDuplicates(page);
    await filterCategory(page, 'Pictures');
    await showAllRows(page);
    const review = await openVisualCompare(page);
    await showAllRows(review);
    const { going } = firstIdenticalGroup(review);
    const name = await folderName(going);
    const reviewBox = review.getByLabel('Remove the folder ' + name, { exact: true });
    const dupsBox = dupsFolderBox(page, name);
    await expect(reviewBox).toBeChecked();
    await expect(dupsBox).toBeChecked();
    await reviewBox.uncheck();
    await expect(dupsBox, 'the Duplicates tab shows it within the refresh').not.toBeChecked({ timeout: REFRESH });
    await dupsBox.check();
    await expect(reviewBox, 'Visual compare shows it within the refresh').toBeChecked({ timeout: REFRESH });
  });

  test('Keep this one swaps which folder stays, and the Duplicates tab follows', async ({ page }) => {
    await openDuplicates(page);
    await filterCategory(page, 'Pictures');
    await showAllRows(page);
    const review = await openVisualCompare(page);
    await showAllRows(review);
    const { row, going, staying } = firstIdenticalGroup(review);
    const goingName = await folderName(going), stayingName = await folderName(staying);
    const ticked = await review.locator('#tickedText').innerText();
    await going.getByRole('button', { name: 'Keep this one' }).click();
    await expect(row.locator('.folder-row.keep .name')).toContainText(goingName);
    await expect(row.locator('.folder-row.remove .name')).toContainText(stayingName);
    await expect(review.locator('#tickedText'), 'the same number stays ticked').toHaveText(ticked);
    await expect(dupsFolderBox(page, goingName)).not.toBeChecked({ timeout: REFRESH });
    await expect(dupsFolderBox(page, stayingName)).toBeChecked({ timeout: REFRESH });
  });
});

const { test, expect } = require('@playwright/test');
const { openDuplicates, filterCategory, showAllRows, dupRows } = require('../support/helpers');

// A copy mark on either side makes the plain name the kept one: "Копия X", "Копия (2) X", "Копія X", "Copy (2) of X",
// "X copy 2" and "X копия 2" (older Windows and macOS). The made-up pairs are in Documents\Names (make-fixture.ps1).
// @pending: runs once step S19 (copy-names) is on main. Until then: npx.cmd playwright test --grep-invert @pending
const RU = String.fromCharCode(0x41A, 0x43E, 0x43F, 0x438, 0x44F), UA = String.fromCharCode(0x41A, 0x43E, 0x43F, 0x456, 0x44F), RU_LOW = RU.toLowerCase();
const PAIRS = [
  ['report-a.txt', `${RU} report-a.txt`],
  ['report-b.txt', `${RU} (2) report-b.txt`],
  ['report-c.txt', `${UA} report-c.txt`],
  ['report-d.txt', 'Copy (2) of report-d.txt'],
  ['report-e.txt', 'report-e copy 2.txt'],
  ['report-f.txt', `report-f ${RU_LOW} 2.txt`],
];

test.describe('copy marks in names @pending', () => {
  test('the plain name is the kept one, the marked name is ticked for removal', async ({ page }) => {
    await openDuplicates(page);
    await filterCategory(page, 'Documents');
    await showAllRows(page);
    await expect(page.locator('#content tbody tr', { hasText: 'report-f.txt' }).first()).toBeVisible();
    const rows = await dupRows(page);
    for (const [plain, marked] of PAIRS) {
      const keep = rows.find(r => r.name === plain), copy = rows.find(r => r.name === marked);
      expect(keep, `a row for ${plain}`).toBeTruthy();
      expect(copy, `a row for ${marked}`).toBeTruthy();
      expect(keep.ticked, `${plain} is not ticked`).toBe(false);
      expect(keep.text, `${plain} is the suggested keeper`).toContain('suggested keeper');
      expect(copy.ticked, `${marked} is ticked for removal`).toBe(true);
    }
  });
});

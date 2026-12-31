const { test, expect } = require('@playwright/test');
const { DATE, openDuplicates, filterCategory } = require('../support/helpers');

test.describe('the Duplicates page', () => {
  test('the results page loads and the Duplicates list fills', async ({ page, request }) => {
    await page.goto('/');
    await expect(page).toHaveTitle(/Local File Organizer/);
    await expect(page.locator('#results')).toBeVisible();
    await expect(page.getByText(/Scan finished on/)).toBeVisible();
    await openDuplicates(page);
    await expect(page.getByText('DRY RUN')).toBeVisible();
    const rows = page.locator('#content tbody tr');
    await expect(rows.first()).toBeVisible();
    const state = await (await request.get('/api/state')).json();
    expect(state.Duplicates.length, 'the made-up folders hold more than 60 duplicate groups').toBeGreaterThan(60);
  });

  test('every date is shown as year-month-day hour:minute', async ({ page }) => {
    await openDuplicates(page);
    const dates = await page.locator('#content tbody tr:has(input[type=checkbox]) td:last-child').allInnerTexts();
    const shown = dates.map(d => d.trim()).filter(Boolean);
    expect(shown.length).toBeGreaterThan(0);
    for (const d of shown) expect(d).toMatch(new RegExp('^' + DATE.source + '$'));
  });

  test('choosing a category shows only that category', async ({ page }) => {
    await openDuplicates(page);
    const all = await page.locator('#content tbody tr').count();
    await filterCategory(page, 'Documents');
    await expect(page.locator('#content tbody tr').first()).toBeVisible();
    const docs = await page.locator('#content tbody tr').count();
    expect(docs).toBeLessThan(all);
    for (const c of await page.locator('#content tbody tr:has(input[type=checkbox]) td:nth-child(5)').allInnerTexts()) if (c.trim()) expect(c).toContain('Documents');
  });

  test('rows per page above and below the list change the page size', async ({ page }) => {
    await openDuplicates(page);
    const bars = page.getByText('Rows per page:');
    await expect(bars).toHaveCount(2);
    await expect(page.getByText(/1–50 of \d+ rows/).first()).toBeVisible();
    await page.getByRole('button', { name: '100', exact: true }).last().click();
    await expect(page.getByText(/1–100 of \d+ rows|1–\d+ of \d+ rows/).first()).toBeVisible();
    await page.getByRole('button', { name: '25', exact: true }).first().click();
    await expect(page.getByText(/1–25 of \d+ rows/).first()).toBeVisible();
  });
});

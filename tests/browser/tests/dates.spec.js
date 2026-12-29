const fs = require('fs');
const { test, expect } = require('@playwright/test');
const { DATE, openDuplicates } = require('../support/helpers');

// Dates and times come in one fixed form (year-month-day hour:minute, the Gregorian year) whatever the PC's culture.
// Run once more with the organizer under a Thai PC's culture: set FO_CULTURE=th-TH before npx.cmd playwright test.
const YEAR = String(new Date().getFullYear());

test.describe('dates in one fixed form', () => {
  test('the scan time and the dates in the lists carry the current year, not another calendar\'s', async ({ page, request }) => {
    const state = await (await request.get('/api/state')).json();
    expect(String(state.ScanFinished || ''), 'the scan time in the results').toMatch(new RegExp('^' + YEAR + '-\\d\\d-\\d\\d \\d\\d:\\d\\d$'));
    await openDuplicates(page);
    const dates = (await page.locator('#content tbody tr:has(input[type=checkbox]) td:last-child').allInnerTexts()).map(d => d.trim()).filter(Boolean);
    expect(dates.length).toBeGreaterThan(0);
    for (const d of dates) expect(d).toMatch(new RegExp('^' + YEAR + '-\\d\\d-\\d\\d \\d\\d:\\d\\d$'));
  });

  test('the scan report shows its creation time in the fixed form', async ({ request }) => {
    const state = await (await request.get('/api/state')).json();
    expect(state.ScanReportPath, 'a scan report was written').toBeTruthy();
    // Proof that the Thai culture is really on: the file's name keeps the PC's own form (Buddhist year, 2569).
    if (process.env.FO_CULTURE === 'th-TH') expect(state.ScanReportPath, 'the organizer runs under th-TH').toMatch(/Scan-Report-25\d\d/);
    const html = fs.readFileSync(state.ScanReportPath, 'utf8');
    expect(html).toMatch(new RegExp('Created ' + YEAR + '-\\d\\d-\\d\\d \\d\\d:\\d\\d'));
  });
});

const { test, expect } = require('@playwright/test');
const { openDuplicates, openVisualCompare } = require('../support/helpers');

// A page load logs no console error, no script error, no failed or refused request, and no Content Security Policy violation
// (the page's policy is default-src 'self' with no wider img-src: a `data:` icon or an inline image would be refused on every load,
// as the S26 icon was). Looked at on the first page, the Duplicates page, Visual compare (a second tab) and the review page of
// folders that need a look (its name differs between builds). Nothing is clicked that changes anything.
// No favicon request is made either (S26: "no favicon request"): a request for /favicon.ico fails the check.
const watchAll = (page, label, problems) => {
  page.on('pageerror', e => problems.push(label + ': script error: ' + e.message));
  page.on('console', m => { if (m.type() === 'error' || m.type() === 'warning') problems.push(label + ': console ' + m.type() + ': ' + m.text().slice(0, 200)); });
  page.on('requestfailed', r => problems.push(label + ': request failed: ' + r.url().replace(/[0-9a-f]{16,}/, '(key)') + ' ' + ((r.failure() || {}).errorText || '')));
  page.on('response', r => { if (r.status() >= 400) problems.push(label + ': HTTP ' + r.status() + ': ' + r.url().replace(/[0-9a-f]{16,}/, '(key)')); });
  page.on('request', r => { if (/favicon/i.test(r.url())) problems.push(label + ': a favicon request was made: ' + r.url().replace(/[0-9a-f]{16,}/, '(key)')); });
};
const violations = async page => page.evaluate(() => window.__cspViolations || []);
const install = ctx => ctx.addInitScript(() => { window.__cspViolations = []; document.addEventListener('securitypolicyviolation', e => window.__cspViolations.push(e.violatedDirective + ' blocked ' + (e.blockedURI || '').slice(0, 60))); });

test.describe('a page load is clean', () => {
  test('first page, Duplicates page, Visual compare and the review page: no console error, no CSP violation, no favicon request', async ({ page }) => {
    const problems = [];
    await install(page.context());                       // in every page of the context, also the tab Visual compare opens
    watchAll(page, 'page', problems);
    let tabs = 0; page.context().on('page', p => { if (p !== page) watchAll(p, 'tab ' + (++tabs), problems); });
    await page.goto('/');
    await expect(page.locator('#results')).toBeVisible();
    await page.waitForTimeout(800);
    expect.soft(await violations(page), 'first page: CSP violations').toEqual([]);

    await openDuplicates(page);
    await page.waitForTimeout(500);
    expect.soft(await violations(page), 'Duplicates page: CSP violations').toEqual([]);

    // Visual compare, in its own tab
    await page.locator('#content').getByLabel('Filter by category').selectOption('Pictures');
    const [review] = await Promise.all([page.context().waitForEvent('page'), page.locator('#visualBtn').click()]);
    await review.waitForLoadState('domcontentloaded');
    await expect(review.getByText('folder groups of photos')).toBeVisible();
    await review.waitForTimeout(800);
    expect.soft(await violations(review), 'Visual compare: CSP violations').toEqual([]);
    await review.close();

    // the page of folders that need a look: "Needs review" (S26), "Needs your choice" before it; skipped when this build has none in the left list
    const nav = page.locator('#nav .nav-item', { hasText: /Needs (review|your choice)/ }).first();
    if (await nav.count()) { await nav.click(); await page.waitForTimeout(600); expect.soft(await violations(page), 'review page: CSP violations').toEqual([]); }
    else test.info().annotations.push({ type: 'review page', description: 'no "Needs review" item in the left list of this scan: not looked at' });

    expect.soft(problems, 'what the browser logged: ' + problems.join(' | ')).toEqual([]);
  });
});

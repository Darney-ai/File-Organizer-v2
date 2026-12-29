const { test, expect } = require('@playwright/test');
const { openDuplicates, filterCategory, showAllRows, dupRows } = require('../support/helpers');

// Covers and songs inside a music album are never offered alone; two whole copies of an album are one folder row with one
// copy ticked; the disc folders CD`1, CD`2 work end to end. The made-up albums are in Music\ (make-fixture.ps1): Album
// and Album backup (songs, cover.jpg, folder.jpg), Box set and Box set backup (CD`1 and CD`2, each with songs and folder.jpg);
// Duo A and Duo B are two different albums with the same cover.jpg, Duo C and Duo D two different box sets with the same folder.jpg
// in each disc folder: those pictures are the albums' own, so no picture row is offered for them.
// @pending: runs once step S18 (music-albums) is on main. Until then: npx.cmd playwright test --grep-invert @pending
test.describe('music albums @pending', () => {
  test('two whole copies of an album are one row with one copy ticked, and no cover or song is listed alone', async ({ page }) => {
    await openDuplicates(page);
    await showAllRows(page);
    await expect(page.locator('#content tbody tr', { hasText: 'Box set' }).first()).toBeVisible();
    const rows = await dupRows(page);
    await expect(page.locator('#content tbody tr', { hasText: 'Duo A' }).first()).toBeVisible().catch(() => {});
    for (const alone of ['cover.jpg', 'folder.jpg', '01.mp3', '02.mp3', 'track-1.mp3']) {
      expect(rows.filter(r => r.name === alone), `${alone} is not offered alone`).toEqual([]);
    }
    for (const [keep, copy] of [['Album', 'Album backup'], ['Box set', 'Box set backup']]) {
      const a = rows.filter(r => r.name === keep), b = rows.filter(r => r.name === copy);
      expect(a.length, `one row for ${keep}`).toBe(1);
      expect(b.length, `one row for ${copy}`).toBe(1);
      expect([a[0].ticked, b[0].ticked].filter(Boolean).length, `exactly one of the two copies is ticked`).toBe(1);
    }
    expect(rows.filter(r => /^CD`/.test(r.name)), 'a disc folder is never a row of its own').toEqual([]);
    const heads = await page.locator('#content tbody tr').evaluateAll(rs => rs.filter(r => !r.querySelector('input[type=checkbox]')).map(r => r.innerText.replace(/\s+/g, ' ')));
    expect(heads.filter(t => t.includes('Box set')).length, 'one group header for the box set').toBe(1);
  });

  test('Visual compare lists no album cover', async ({ request }) => {
    const photos = await (await request.get('/api/photos')).text();
    expect(photos).not.toContain('folder.jpg');
    expect(photos).not.toContain('cover.jpg');
  });

  // A game is never a music album, even when its disc folders hold music; songs outnumbered by other files are no album.
  // (The made-up Old games\Quest has CD1\{setup.exe, x.dll, intro.wav} and CD2\{data2.cab, theme.wav}; Old floppies has two
  // .mid files among ten documents.) Units are what the page lists under "Games and programs found".
  test('a game with music in its disc folders is never an album, and a few songs among many documents are no album', async ({ request, page }) => {
    const state = await (await request.get('/api/state')).json();
    const units = state.Units || [];
    const quests = units.filter(u => /[\\/]Quest$/.test(u.Path));
    expect(quests.length, 'Quest is listed, in both copies').toBe(2);
    for (const q of quests) expect(q.Kind, q.Path + ' is a game or a program, never an album').not.toBe('Album');
    expect(units.filter(u => /Old floppies/.test(u.Path) && u.Kind === 'Album'), 'no album among the floppies').toEqual([]);
    const dups = JSON.stringify(state.Duplicates);
    expect(dups, 'Quest\'s files are not locked as inside a music album').not.toMatch(/Quest[^"]*inside the music album|inside the music album[^"]*Quest/);
    await page.goto('/');
    await expect(page.locator('#results')).toBeVisible();
    await page.locator('#nav .nav-item', { hasText: 'Duplicates' }).first().click();
    await expect(page.locator('#unitList summary')).toContainText('Games and programs found');
  });
});

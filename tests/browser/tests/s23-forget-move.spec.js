const { test, expect } = require('@playwright/test');
const fs = require('fs');
const path = require('path');
const { readInfo, listFiles } = require('../support/common');

// S23: a cut-off move whose drive is not connected. The record is made by support/server.js (FO_MOVE_RECORD=1) before the
// organizer starts: its source is on a letter no drive has, its target on the made-up second drive; nothing exists at either.
// The note says the drive is not connected, "Forget this move" asks to confirm, and drops the record: no file is touched.
// Run with: FO_MOVE_RECORD=1 npx.cmd playwright test s23-forget zz-nothing
// @pending: needs S23 (one-organizer), in main with the next release.
test.describe('a cut-off move with a drive that is not connected @pending', () => {
  test.skip(!process.env.FO_MOVE_RECORD, 'run with FO_MOVE_RECORD=1 to put the made-up record in place');

  test('the note names the missing drive, and Forget this move drops the record after a confirm', async ({ page, request }, testInfo) => {
    // The record is forgotten once: the browsers share one organizer, and Edge runs first.
    test.skip(testInfo.project.name !== 'edge', 'the record is forgotten in the first browser; the organizer is shared');
    const info = readInfo(), fixture = info.fixtureDir, drive = info.moveRecordDrive + ':';
    expect(drive, 'a made-up drive letter was chosen').toMatch(/^[A-Z]:$/);
    const record = path.join(info.runDir, 'app', 'Data', 'moving.json');
    const before = listFiles(fixture).filter(f => !f.replace(/\\/g, '/').includes('/_to_delete/'));
    const state = await (await request.get('/api/state')).json();
    testInfo.annotations.push({ type: 'MoveKeptDrives', description: JSON.stringify(state.MoveKeptDrives) });
    testInfo.annotations.push({ type: 'MoveNote', description: String(state.MoveNote).slice(0, 400) });
    if (!fs.existsSync(record)) {
      // The record the organizer kept for a start with the drive connected: it must still be here, as it is kept.
      throw new Error('the record of the cut-off move is not in Data: it should be kept while its drive is not connected');
    }
    expect(state.MoveKeptDrives, 'the missing drive is named').toContain(drive + '\\');

    await page.goto('/');
    await expect(page.locator('#results')).toBeVisible();
    await page.locator('#nav .nav-item', { hasText: 'Review & move' }).first().click();
    const note = page.locator('#moveNote');
    await expect(note).toBeVisible();
    await expect(note).toContainText('not connected');
    await expect(note).toContainText(drive);
    const forget = page.locator('#forgetMove');
    await expect(forget, 'the Forget button is offered').toBeVisible();
    await testInfo.attach('note-with-forget-button', { body: await note.screenshot(), contentType: 'image/png' });
    if (process.env.FO_SHOT_DIR) fs.writeFileSync(path.join(process.env.FO_SHOT_DIR, 'forget-move-' + testInfo.project.name + '.png'), await page.screenshot());

    // Cancel first: nothing happens. Then accept: the record goes, the note goes, and no file is touched.
    let asked = '';
    page.once('dialog', d => { asked = d.message(); void d.dismiss(); });
    await forget.click();
    await expect.poll(() => asked, { message: 'the confirm was asked' }).not.toBe('');
    testInfo.annotations.push({ type: 'confirm text', description: asked.replace(/\s+/g, ' ').slice(0, 500) });
    expect(asked).toContain('Forget this move?');
    expect(asked).toContain(drive);
    expect(fs.existsSync(record), 'Cancel keeps the record').toBe(true);
    await expect(note).toBeVisible();

    page.once('dialog', d => { void d.accept(); });
    await forget.click();
    await expect(page.locator('#moveNote')).toHaveCount(0, { timeout: 15000 });
    expect(fs.existsSync(record), 'the record is dropped').toBe(false);
    const after = await (await request.get('/api/state')).json();
    expect(after.MoveNote || null, 'no note is left').toBeNull();
    const files = listFiles(fixture).filter(f => !f.replace(/\\/g, '/').includes('/_to_delete/'));
    expect(files, 'no file was touched').toEqual(before);
  });
});

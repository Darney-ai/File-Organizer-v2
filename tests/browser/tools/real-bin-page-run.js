// The run part of pause-buttons.js: Try again, a reload during the pause, Skip this item, Stop, then Skip the rest. Each step
// reads the real bin of C: (read only) and stops at any change. Nothing is sent to the bin (the items are refused by size/room).
const fs = require('fs');
const path = require('path');
module.exports = async ({ page, api, base, readBin, bin0, same, binText, log, scan, rowsInfo, BIGDIR, problems, notesFile }) => {
  const notes = [];
  const note = (k, v) => { notes.push(k + ': ' + v); log(k + ':', v); };
  const assertBin = label => { const b = readBin(); if (!same(b, bin0)) throw new Error('STOP: the bin changed at "' + label + '": was ' + binText(bin0) + ', now ' + binText(b)); };
  const files = ['A\\same.bin', 'B\\same.bin', 'C\\other.bin', 'D\\other.bin'];
  const allThere = () => files.every(f => fs.existsSync(path.join(BIGDIR, f)));
  const box = page.locator('#modalBox');
  const boxes = () => page.locator('#content tbody tr').filter({ has: page.locator('input[type=checkbox]') });
  const checkedCount = async () => (await rowsInfo()).filter(r => r.box && r.checked).length;
  const clickRemove = async () => {
    assertBin('before Remove');                           // the guard: the room is as sized
    await page.getByRole('button', { name: /Move selected to Recycle Bin/ }).first().click();
    await box.getByRole('heading', { name: /Final summary/ }).waitFor();
    note('final summary bin line', (await box.locator('#binLines').innerText().catch(() => '(none)')).replace(/\s+/g, ' '));
    assertBin('before Confirm');
    await box.getByRole('button', { name: 'Confirm: move to Recycle Bin' }).click();
  };
  const pauseText = async () => (await page.locator('#binPause').innerText()).replace(/\s+/g, ' ');
  const answers = page.locator('#binPause + .big-actions button');   // the four answers sit beside the question box, not inside it
  const buttons = async () => answers.allInnerTexts();

  // Job A: A and C are ticked by default (the non-keeper of each pair).
  note('ticked on the page', await checkedCount());
  if ((await checkedCount()) !== 2) throw new Error('expected two ticked folders');
  await clickRemove();
  await page.locator('#binPause').waitFor({ timeout: 120000 });
  note('pause 1 text', await pauseText());
  note('pause 1 buttons', (await buttons()).join(' | '));
  if ((await answers.count()) !== 4) throw new Error('STOP: expected the four answers (Stop, Skip the rest, Skip this item, Try again), found ' + (await answers.count()));
  assertBin('pause 1');
  if (!allThere()) throw new Error('a test file left its place at pause 1');

  await answers.filter({ hasText: /Try again/ }).click();
  await page.locator('#binPause').waitFor({ timeout: 60000 });
  await page.waitForTimeout(1500);
  note('after Try again, still paused', await pauseText());
  assertBin('after Try again'); if (!allThere()) throw new Error('a file moved after Try again');

  await page.reload();
  await page.locator('#binPause').waitFor({ timeout: 60000 });
  note('after reload, question is back', await pauseText());
  note('buttons after reload', (await buttons()).join(' | '));
  assertBin('after reload');

  await answers.filter({ hasText: /Skip this item/ }).click();
  await page.locator('#binPause').waitFor({ timeout: 60000 });
  await page.waitForTimeout(800);
  note('pause 2 (next item) text', await pauseText());
  assertBin('pause 2'); if (!allThere()) throw new Error('a file moved at pause 2');

  await answers.filter({ hasText: /Stop removing/ }).click();
  await box.getByRole('heading', { name: 'Done' }).waitFor({ timeout: 60000 });
  note('Done after Stop', (await box.innerText()).replace(/\s+/g, ' ').slice(0, 500));
  assertBin('after Stop'); if (!allThere()) throw new Error('a file moved after Stop');

  // Job B: scan again, one folder ticked, Skip the rest.
  await box.getByRole('button', { name: 'Scan again' }).click();
  await page.locator('#content h2', { hasText: 'Duplicates' }).waitFor({ timeout: 120000 }).catch(() => {});
  await scan();
  const info = await rowsInfo();
  note('rows after the second scan', info.filter(r => r.box).map(r => (r.checked ? '[x] ' : '[ ] ') + r.text.slice(0, 30)).join(' ; '));
  const bs = boxes();
  const n = await bs.count();
  for (let i = 0; i < n; i++) { const c = bs.nth(i).locator('input[type=checkbox]'); if ((await c.isChecked()) && i > 1) await c.uncheck(); }
  note('ticked now', await checkedCount());
  if ((await checkedCount()) !== 1) throw new Error('expected one ticked folder');
  await clickRemove();
  await page.locator('#binPause').waitFor({ timeout: 120000 });
  note('pause 3 text', await pauseText());
  assertBin('pause 3');
  await answers.filter({ hasText: /Skip the rest/ }).click();
  await box.getByRole('heading', { name: 'Done' }).waitFor({ timeout: 60000 });
  note('Done after Skip the rest', (await box.innerText()).replace(/\s+/g, ' ').slice(0, 500));
  assertBin('after Skip the rest'); if (!allThere()) throw new Error('a file moved after Skip the rest');
  note('page problems', problems.length ? problems.join(' | ') : 'none');
  note('C: bin at the end', binText(readBin()));
  fs.writeFileSync(notesFile, notes.join('\n'));
};

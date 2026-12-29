const { test, expect } = require('@playwright/test');
const { readInfo, listFiles, parkedNames } = require('../support/common');

// Runs last (the file name sorts last): after all the clicking, every made-up file is still where it was made, and
// nothing was parked in <letter>:\\_to_delete.
test('after all the clicking, no made-up file has moved or gone', async () => {
  const info = readInfo();
  expect(listFiles(info.fixtureDir).length, 'the made-up files are all still there').toBe(info.fileCount);
  expect(parkedNames(info.scanRoot), 'nothing was parked').toEqual(info.parkedBefore);
});

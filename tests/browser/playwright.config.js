// Browser tests of the organizer's pages, in the Edge and the Chrome already installed (nothing is downloaded).
// A PRIVATE copy of the organizer is started with made-up files in a fresh folder every run (support/server.js), on a
// port only these tests use. reuseExistingServer is false: if something holds the port, the run stops instead of
// testing it. These tests never touch the live organizer, a real folder, or another drive.
const { defineConfig } = require('@playwright/test');
const { PORT } = require('./support/common');

module.exports = defineConfig({
  testDir: './tests',
  workers: 1,                       // the tests share one private organizer and its results
  fullyParallel: false,
  reporter: [['list'], ['html', { open: 'never' }]],
  globalSetup: require.resolve('./support/global-setup'),
  globalTeardown: require.resolve('./support/global-teardown'),
  use: {
    baseURL: `http://127.0.0.1:${PORT}`,
    trace: 'retain-on-failure',
    screenshot: 'only-on-failure',
    viewport: { width: 1366, height: 900 },
    actionTimeout: 15_000,           // a click on something that is not there fails in 15 s instead of waiting for the test's end
  },
  projects: [
    { name: 'edge', use: { channel: 'msedge' } },
    { name: 'chrome', use: { channel: 'chrome' } },
  ],
  webServer: {
    command: 'node support/server.js',
    url: `http://127.0.0.1:${PORT}/api/ping`,
    reuseExistingServer: false,
    timeout: 90_000,
    stdout: 'pipe',
    stderr: 'pipe',
  },
});

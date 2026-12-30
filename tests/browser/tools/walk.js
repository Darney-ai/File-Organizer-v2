// The page walk of the fresh-friend check (tools\fresh-friend.js --walk): every page a friend would open, from the first page to
// Settings, with a screenshot and the page's own text kept for each, and the machine-checkable parts of the "finding" rules
// checked in code. It only reads and clicks navigation, filters and Untick/Tick buttons: it removes and moves nothing (the
// removal and the Quit/remove steps stay in fresh-friend.js's own steps). Not part of the Playwright suite.
//
// What counts as a finding (the human part is read from the saved texts and screenshots afterwards):
//   confusing   a word a non-technical friend would not know, or a sentence that does not say what happens next
//   inconsistent  the same thing named two ways, a number that differs between two pages, a label that differs from its heading
//   dead end    a screen with no way forward or back, a button that does nothing, an empty page with no explanation
//   technical   a console error, a 404, a layout break, a focus trap, anything left behind
const fs = require('fs');
const path = require('path');

// Words that must no longer appear anywhere a friend can see (renamed or removed steps), and words that name one thing in two ways.
const GONE = [
  [/Needs your choice/i, 'the old name of "Needs review"'],
  [/Only look for duplicates in this scan/i, 'the removed duplicates-only checkbox'],
  [/Local File Organizer/, 'the old product name (now "File Organizer")'],
];
const PAIRS = [
  [/\bcopies\b/i, /\bduplicates\b/i, 'copies / duplicates'],
  [/Recycle Bin/, /\bTrash\b|\bwaste ?bin\b/i, 'Recycle Bin / Trash'],
  [/Needs review/, /Needs your choice|\bto decide\b/i, 'Needs review / needs your choice'],
];
const clean = s => String(s || '').replace(/\s+/g, ' ').trim();

async function walk(page, ctx) {
  const dir = ctx.shotDir; fs.mkdirSync(dir, { recursive: true });
  const out = { pages: [], findings: [], latency: { slowest: 0, over1s: 0, probes: 0 } };
  const base = String(ctx.url).replace(/\/$/, '');
  // A small request before and after every click: an answer that comes late means the single thread was busy (a spare browser connection that sends nothing can hold it up to 5 s).
  const ping = async where => { const t = Date.now(); try { await page.request.get(base + '/api/ping', { timeout: 15000 }); } catch (_) {} const d = Date.now() - t; out.latency.probes++; if (d > out.latency.slowest) out.latency.slowest = d; if (d > 1000) { out.latency.over1s++; (out.latency.late = out.latency.late || []).push(where + ': ' + d + ' ms'); } };
  const seen = [];   // [pageName, text]
  const f = (severity, where, text) => { out.findings.push({ severity, where, text }); ctx.note && ctx.note(severity, 'walk: ' + where + ': ' + text); };
  const shot = async name => { const p = path.join(dir, name.replace(/[^\w.-]+/g, '-') + '.png'); await page.screenshot({ path: p, fullPage: false }).catch(() => {}); return path.basename(p); };
  const visible = async () => ({ title: await page.title(), body: clean(await page.locator('body').innerText()), buttons: (await page.getByRole('button').allInnerTexts()).map(clean).filter(Boolean), links: (await page.getByRole('link').allInnerTexts()).map(clean).filter(Boolean) });

  // the first page: name, title, header
  await page.goto(ctx.url); await page.waitForTimeout(1500);
  let v = await visible();
  const first = { name: 'first page', title: v.title, shot: await shot('00-first-page'), buttons: v.buttons };
  out.pages.push(first); seen.push(['first page', v.body]);
  if (!/File Organizer/.test(v.title)) f('medium', 'first page', 'the tab title does not say "File Organizer": "' + v.title + '"');
  if (!/File Organizer/.test(v.body)) f('medium', 'first page', 'the header does not say "File Organizer"');

  // the OneDrive box, if shown: "Got it" hides it, also after a reload
  const od = page.locator('text=/This organizer.s folder is in OneDrive/');
  if (await od.count()) {
    first.oneDriveBox = true;
    await page.getByRole('button', { name: 'Got it' }).first().click(); await page.waitForTimeout(300);
    await page.reload(); await page.waitForTimeout(1200);
    if (await od.count()) f('medium', 'first page', 'the OneDrive box is back after "Got it" and a reload');
  }

  // every navigation item, in order
  const navCount = await page.locator('#nav .nav-item').count();
  for (let i = 0; i < navCount; i++) {
    const item = page.locator('#nav .nav-item').nth(i);
    const label = clean(await item.innerText());
    await ping('before ' + label); await item.click(); await ping('after click on ' + label); await page.waitForTimeout(500);
    v = await visible();
    const headings = (await page.locator('#content h1, #content h2, #content h3').allInnerTexts()).map(clean).filter(Boolean);
    const rec = { name: label, headings, buttons: v.buttons, shot: await shot(String(i + 1).padStart(2, '0') + '-' + label.slice(0, 30)) };
    const content = clean(await page.locator('#content').innerText().catch(() => v.body));
    rec.textChars = content.length;
    out.pages.push(rec); seen.push([label, v.body]);
    if (content.length < 20) f('medium', label, 'the page is (almost) empty: no explanation for a friend');
    if (!headings.length) f('low', label, 'no heading on this page');
    // a page with no button and no link at all is a dead end unless the left list is the way back (it always is: noted only when the left list is gone)
    if (!(await page.locator('#nav .nav-item').count())) f('high', label, 'the left list is gone: no way back');
  }

  // Duplicates: the tier help, the filters and the size filter are only looked at (their text is saved), never used to remove
  const dups = page.locator('#nav .nav-item', { hasText: 'Duplicates' }).first();
  if (await dups.count()) {
    await dups.click(); await page.waitForTimeout(500);
    const extra = { name: 'Duplicates (filters)', shot: await shot('90-duplicates') };
    extra.tooltips = (await page.locator('#content [title]').evaluateAll(es => es.map(e => e.getAttribute('title')))).map(clean).filter(Boolean);
    extra.hasSizeBoxes = !!(await page.locator('#dupSizeMin').count());
    out.pages.push(extra); seen.push(['Duplicates tooltips', extra.tooltips.join(' | ')]);
    if (!extra.hasSizeBoxes) f('low', 'Duplicates', 'no size filter boxes (#dupSizeMin) on the Duplicates page');
  }

  // Settings and the log link, if there is a button for them
  for (const label of ['Settings', 'Log']) {
    const b = page.getByRole('button', { name: new RegExp('^' + label, 'i') }).first();
    if (await b.count()) { await b.click().catch(() => {}); await page.waitForTimeout(600); const t = clean(await page.locator('body').innerText()); out.pages.push({ name: label, shot: await shot('95-' + label) }); seen.push([label, t]); await page.keyboard.press('Escape'); await page.waitForTimeout(300); }
  }

  // machine-checkable consistency
  for (const [name, text] of seen) for (const [re, why] of GONE) if (re.test(text)) f('medium', name, 'shows "' + (re.exec(text) || [''])[0] + '": ' + why);
  const all = seen.map(s => s[1]).join('\n');
  for (const [a, b, label] of PAIRS) if (a.test(all) && b.test(all)) f('low', 'all pages', 'both words are used: ' + label + ' (read the places in walk-texts.json before judging)');

  if (out.latency.over1s) f('medium', 'all pages', out.latency.over1s + ' request(s) to the organizer answered after more than 1 s (slowest ' + out.latency.slowest + ' ms): ' + out.latency.late.join('; '));
  fs.writeFileSync(path.join(dir, 'walk-texts.json'), JSON.stringify(seen.map(([name, text]) => ({ name, text })), null, 2));
  out.textsFile = path.join(dir, 'walk-texts.json');
  return out;
}

// The console text of the start, checked against the strings the friend should see (ctx.consoleText is what the .bat window printed).
function checkConsole(text, version, note) {
  const t = String(text || '');
  const must = [
    [/File Organizer .* is running on this PC only \(listening on 127\.0\.0\.1:\d+; no network interface is opened\)\./, 'the "is running on this PC only" line'],
    [/Organizer page: http:\/\/127\.0\.0\.1:\d+\//, 'the "Organizer page:" line'],
    [/Log file: /, 'the "Log file:" line'],
    [/To stop it, click Quit on the page\. Keep this window open while the organizer runs\./, 'the "To stop it" line'],
    [/Settings: the built-in defaults\.|Settings that differ from the built-in defaults/, 'the settings line'],
  ];
  const missing = [];
  for (const [re, what] of must) if (!re.test(t)) { missing.push(what); note && note('medium', 'console: missing ' + what); }
  return { missing, text: clean(t).slice(0, 800) };
}

module.exports = { walk, checkConsole };

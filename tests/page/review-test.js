// Runs the photo review page (web\review.html, Visual compare) with the DOM stand-in (dom.js) and made-up photo groups,
// and checks what it shows and asks the organizer. Run it with run-page-tests.ps1, which sets REVIEW_FILE. The page
// script is taken from that file at run time, so no copy of it is kept here. No picture is made or read: the organizer's
// answers are stood in for.
'use strict';
const fs = require('fs');
const { El } = require('./dom.js');
if (!process.env.REVIEW_FILE) { console.log('FAIL  REVIEW_FILE is not set: run run-page-tests.ps1'); process.exit(1); }
const pageText = fs.readFileSync(process.env.REVIEW_FILE, 'utf8');
const scriptStart = pageText.indexOf('<script>'), scriptEnd = pageText.lastIndexOf('</script>');
if (scriptStart < 0 || scriptEnd < scriptStart) { console.log('FAIL  no <script> in ' + process.env.REVIEW_FILE); process.exit(1); }
let js = pageText.slice(scriptStart + '<script>'.length, scriptEnd);
const end = js.lastIndexOf('})();');
js = js.slice(0, end) + 'globalThis.__r = { ev: s => eval(s) };\n' + js.slice(end);
const ok = (name, cond, detail) => console.log((cond ? 'PASS  ' : 'FAIL  ') + name + (detail ? '  ' + detail : ''));

// Made-up photo groups: 40 of the main list (two pages of 30), one with a locked copy and a HEIC photo, and one between
// two photo sets (view only).
const member = (pid, path, extra) => Object.assign({ Pid: pid, Path: path, Name: path.split('\\').pop(), Location: path.slice(0, path.lastIndexOf('\\')), Size: 2400000, Modified: '2019-07-14 18:03', Delete: false, Keep: false, Locked: false, LockReason: null, Note: null, Unit: '', UnitPath: '' }, extra || {});
const groups = [];
let pid = 0;
groups.push({ Id: 'g1', Relation: 'IDENTICAL', Category: 'Pictures', Size: 2400000, Between: false, Members: [
  member(pid++, 'Z:\\Photos\\Trip 2019\\IMG_0001.jpg', { Keep: true }), member(pid++, 'Z:\\Backup\\Phone\\IMG_0001.jpg', { Delete: true })] });
groups.push({ Id: 'g2', Relation: 'IDENTICAL', Category: 'Pictures', Size: 1800000, Between: false, Tie: true, Members: [
  member(pid++, 'Z:\\Photos\\Sea\\Shell.heic', { Keep: true, Modified: '2021-02-03 09:00' }), member(pid++, 'Z:\\Photos\\Album Kyiv\\Shell.heic', { Locked: true, LockReason: 'inside the photo set Z:\\Photos\\Album Kyiv: only the whole photo set can be removed', Unit: 'Photos', UnitPath: 'Z:\\Photos\\Album Kyiv' }),
  member(pid++, 'Z:\\Old\\Shell.heic', { Delete: true, Note: 'a name a person may have chosen' })] });
for (let i = 3; i <= 40; i++) groups.push({ Id: 'g' + i, Relation: 'IDENTICAL', Category: 'Pictures', Size: 1000, Between: false, Members: [
  member(pid++, 'Z:\\Pics\\A\\p' + i + '.png', { Keep: true, Size: 1000 }), member(pid++, 'Z:\\Pics\\B\\p' + i + '.png', { Delete: true, Size: 1000 })] });
groups.push({ Id: 'g99', Relation: 'IDENTICAL', Category: 'Pictures', Size: 5000, Between: true, Members: [
  member(pid++, 'Z:\\Sets\\Wedding\\DSC_7.jpg', { Locked: true, LockReason: 'inside the photo set Z:\\Sets\\Wedding', Unit: 'Photos', UnitPath: 'Z:\\Sets\\Wedding' }),
  member(pid++, 'Z:\\Sets\\Family\\DSC_7.jpg', { Locked: true, LockReason: 'inside the photo set Z:\\Sets\\Family', Unit: 'Photos', UnitPath: 'Z:\\Sets\\Family' })] });
const photos = { Rv: 7, ScanId: '3', ScanFinished: '2026-12-23 21:40', Busy: null, Groups: groups };
const startKeys = [];
for (const g of groups) for (const m of g.Members) if (m.Delete && !m.Locked) startKeys.push(g.Id + '|' + m.Path);

const byId = {};
const document = {
  createElement: t => new El(t), createTextNode: t => { const e = new El('#text'); e._text = String(t); return e; },
  getElementById: id => { if (!byId[id]) { byId[id] = new El('div'); byId[id].id = id; byId[id].inPage = true; } return byId[id]; },
  body: Object.assign(new El('body'), { inPage: true }), title: '', visibilityState: 'visible',
  listeners: {}, addEventListener(t, f) { (document.listeners[t] = document.listeners[t] || []).push(f); }
};
const calls = [];
const reply = (status, body) => ({ ok: status >= 200 && status < 300, status, json: async () => { if (body === undefined) throw new Error('not JSON'); return body; } });
const sandbox = {
  document, console, Blob: class { constructor(p) { this.parts = p; } },
  window: { listeners: {}, addEventListener(t, f) { (sandbox.window.listeners[t] = sandbox.window.listeners[t] || []).push(f); }, scrollTo() {} },
  navigator: { sendBeacon(url) { (sandbox.__beacons = sandbox.__beacons || []).push(url); return true; } },
  location: { reload() { sandbox.__reloaded = (sandbox.__reloaded || 0) + 1; } },
  __intervals: [], setInterval(f, ms) { sandbox.__intervals.push({ f, ms }); return sandbox.__intervals.length; }, clearInterval() {},
  setTimeout(f) { return 0; }, clearTimeout() {},
  Node: El,
  fetch: async (url, opts) => {
    const route = url.replace(/^\/__SESSION__/, ''), method = (opts && opts.method) || 'GET';
    const call = { route, method, body: opts && opts.body ? JSON.parse(opts.body) : null };
    calls.push(call);
    if (route === '/api/photos') return sandbox.__photosReply ? sandbox.__photosReply() : reply(200, photos);
    if (/^\/api\/photo-ticks(\/\d+)?$/.test(route)) return reply(200, sandbox.__ticks(call));
    if (/^\/api\/photo-ping\//.test(route)) { if (sandbox.__pingFail) throw new TypeError('Failed to fetch'); return reply(200, { ok: true, Busy: sandbox.__busy || null, TicksSeq: sandbox.__tseq === undefined ? 1 : sandbox.__tseq }); }
    if (route === '/api/photo-open') return reply(200, sandbox.__openReply ? sandbox.__openReply(call) : { ok: true });
    if (/^\/api\/photo-info\//.test(route)) return reply(200, sandbox.__info || { Path: '', Size: 2400000, Modified: '2019-07-14 18:03', Changed: false, Width: 4032, Height: 3024, Problem: null });
    if (/^\/photo\//.test(route)) return sandbox.__photoReply ? sandbox.__photoReply(call) : reply(422, { Error: 'No preview: only Microsoft\'s picture decoders are used, and this picture needs another one.' });
    return reply(404, { Error: 'Not found' });
  }
};
let seq = 1;
sandbox.__ticks = c => c.method === 'POST'
  ? (() => { const keys = new Set(sandbox.__serverKeys); for (const ch of c.body.changes) { if (ch.on) keys.add(ch.key); else keys.delete(ch.key); } sandbox.__serverKeys = [...keys]; return { Seq: ++seq, ScanId: '3', Keys: [...keys], Refused: [] }; })()
  : { Seq: seq, ScanId: '3', Keys: sandbox.__serverKeys };
sandbox.__serverKeys = startKeys.slice();
sandbox.globalThis = sandbox;
const vm = require('vm');
vm.createContext(sandbox);
vm.runInContext(js, sandbox);
const r = sandbox.__r, ev = s => r.ev(s);
const settle = async () => { for (let k = 0; k < 8; k++) await new Promise(res => setImmediate(res)); };
const all = (el, tag) => el.querySelectorAll(tag);
const tileOf = p => all(byId.groups, 'div').concat(all(byId.betweenList, 'div')).find(d => d.className.startsWith('tile') && d.dataset.pid === String(p));
const markText = p => { const t = tileOf(p); return t ? t.children.find(c => c.className.startsWith('mark')).textContent : null; };
const imgs = () => all(byId.groups, 'img');
const posts = () => calls.filter(c => c.method === 'POST' && c.route === '/api/photo-ticks');

(async () => {
  try {
    await settle();
    // 1. Loading: the tab says it is open (its own id), reads the photos and the ticks, and shows the first page.
    const ping = calls.find(c => c.route.startsWith('/api/photo-ping/'));
    const tabId = ping ? ping.route.split('/').pop() : '';
    ok('review: the tab tells the organizer it is open, with an id of its own', /^[a-z0-9]{8,40}$/.test(tabId) && sandbox.__intervals.some(i => i.ms === 10000), tabId);
    ok('review: it reads the photos and the ticks', calls.some(c => c.route === '/api/photos') && calls.some(c => c.route === '/api/photo-ticks'), calls.map(c => c.route).join(' '));
    const sections = all(byId.groups, 'section');
    ok('review: 30 groups on the first page of two, a pager above and below', sections.length === 30 && /Page 1 of 2 · 40 groups/.test(byId.pagerTop.textContent) && /Page 1 of 2/.test(byId.pagerBottom.textContent), `${sections.length} ${byId.pagerTop.textContent}`);
    ok('review: the scan the results come from is in the header', byId.scanStamp.textContent === 'Scan of 2026-12-23 21:40', byId.scanStamp.textContent);
    // 2. One tile per copy: the mark, the date as yy-mm-dd and the folder.
    const t0 = tileOf(0), t1 = tileOf(1), t3 = tileOf(3);
    ok('tile: KEEP for the copy that stays (green), REMOVE for the ticked one (red, ticked)', markText(0) === 'KEEP' && t0.className === 'tile keep' && markText(1) === 'REMOVE' && t1.className === 'tile remove' && all(t1, 'input')[0].checked === true && all(t0, 'input')[0].checked === false, `${markText(0)} ${markText(1)}`);
    ok('tile: the date as yy-mm-dd, the size and the folder', t0.textContent.includes('19-07-14 · 2.3 MB') && t0.textContent.includes('Z:\\Photos\\Trip 2019'), t0.textContent.slice(0, 160));
    ok('tile: a locked copy shows 🔒 with its reason, and has no tick box and no Keep this one', markText(3) === '🔒 LOCKED' && t3.className === 'tile lock' && t3.textContent.includes('only the whole photo set can be removed') && all(t3, 'input').length === 0 && !t3.textContent.includes('Keep this one'), t3.textContent.slice(0, 200));
    ok('tile: a note on a copy is shown', tileOf(4).textContent.includes('⚠ a name a person may have chosen'), '');
    ok('group: a tie says so', all(byId.groups, 'section')[1].textContent.includes('TIE'), '');
    ok('summary: what is ticked and what it frees, counting the main list only; the removal is confirmed on the Duplicates tab', byId.summary.textContent.includes('40 groups of identical photos · 81 copies') && byId.summary.textContent.includes('40 ticked for removal · frees') && byId.summary.textContent.includes('Confirm the removal on the Duplicates tab.'), byId.summary.textContent);
    // 3. Pictures two at a time, by number and version, never by path.
    const started = () => imgs().filter(i => i.src);
    // The stand-in's isConnected is false until a tile is appended to the page (as in a browser): a picture asked for
    // while its tile was still being built would be dropped, and none would ever load.
    ok('pictures: asked for once their tile is in the page', started().length > 0 && started().every(i => i.isConnected), started().map(i => i.src).join(' ') || 'none asked for');
    ok('pictures: two are asked for at a time', started().length === 2 && started()[0].src === '/__SESSION__/photo/7/0/thumb' && started()[1].src === '/__SESSION__/photo/7/1/thumb', started().map(i => i.src).join(' '));
    started()[0].dispatch('load'); await settle();
    ok('pictures: one done, the next one is asked for', started().length === 3 && started()[2].src === '/__SESSION__/photo/7/2/thumb', started().map(i => i.src).join(' '));
    // 4. No preview (a HEIC Windows cannot read): the reason, and both actions still there.
    started()[2].dispatch('error'); await settle();
    const t2 = tileOf(2);
    ok('no preview: the tile says why, and Show in folder and Open in photo app are still there', t2.textContent.includes('No preview: only Microsoft\'s picture decoders are used') && t2.textContent.includes('📂 Show in folder') && t2.textContent.includes('🖼 Open in photo app'), t2.textContent.slice(0, 160));
    ok('no preview: the reason is asked for at the same address', calls.filter(c => c.route === '/photo/7/2/thumb').length === 1, '');
    // 5. Ticks: sent to the organizer with the results they belong to; the mark follows.
    calls.length = 0;
    const cb1 = all(tileOf(1), 'input')[0]; cb1.checked = false; cb1.dispatch('change'); await settle();
    ok('tick: unticking a copy sends it (key, off, these results) and its mark becomes KEEP', posts().length === 1 && posts()[0].body.scanId === '3' && JSON.stringify(posts()[0].body.changes) === JSON.stringify([{ key: 'g1|Z:\\Backup\\Phone\\IMG_0001.jpg', on: false }]) && markText(1) === 'KEEP', JSON.stringify(posts()[0] && posts()[0].body));
    ok('tick: the summary follows', byId.summary.textContent.includes('39 ticked for removal'), byId.summary.textContent);
    cb1.checked = true; cb1.dispatch('change'); await settle();
    calls.length = 0;
    const cb0 = all(tileOf(0), 'input')[0]; cb0.checked = true; cb0.dispatch('change'); await settle();
    ok('tick: one copy of every group stays: ticking the last one is refused here, nothing sent', posts().length === 0 && cb0.checked === false && markText(0) === 'KEEP' && !byId.notice.hidden && /At least one copy in every group must stay/.test(byId.notice.textContent), byId.notice.textContent);
    calls.length = 0;
    all(tileOf(1), 'button').find(b => b.textContent === 'Keep this one').click(); await settle();
    ok('Keep this one: this copy is unticked first, then every other unlocked copy ticked', posts().length === 1 && JSON.stringify(posts()[0].body.changes) === JSON.stringify([{ key: 'g1|Z:\\Backup\\Phone\\IMG_0001.jpg', on: false }, { key: 'g1|Z:\\Photos\\Trip 2019\\IMG_0001.jpg', on: true }]) && markText(0) === 'REMOVE' && markText(1) === 'KEEP', JSON.stringify(posts()[0] && posts()[0].body.changes));
    calls.length = 0;
    all(tileOf(4), 'button').find(b => b.textContent === 'Keep this one').click(); await settle();
    ok('Keep this one: a locked copy is never ticked', JSON.stringify(posts()[0].body.changes.map(c => c.key)) === JSON.stringify(['g2|Z:\\Old\\Shell.heic', 'g2|Z:\\Photos\\Sea\\Shell.heic']), JSON.stringify(posts()[0].body.changes));
    // A tick not taken (a scan running): said, and the organizer's ticks read and shown again.
    calls.length = 0; const ticksBefore = sandbox.__ticks;
    sandbox.__ticks = c => c.method === 'POST' ? { Error: 'A scan is running: ticks wait until it finishes.' } : ticksBefore(c);
    const cb6 = all(tileOf(6), 'input')[0]; cb6.checked = false; cb6.dispatch('change'); await settle();
    ok('tick not taken (a scan running): said, and the organizer\'s ticks are read and shown again', /A scan is running/.test(byId.notice.textContent) && calls.some(c => c.method === 'GET' && c.route === '/api/photo-ticks') && markText(6) === 'REMOVE', byId.notice.textContent);
    sandbox.__ticks = ticksBefore;
    // 6. The two actions, by number.
    calls.length = 0;
    all(tileOf(0), 'button').find(b => b.textContent === '📂 Show in folder').click(); await settle();
    const open1 = calls.find(c => c.route === '/api/photo-open');
    ok('Show in folder: asks by version and number only, never a path', !!open1 && JSON.stringify(open1.body) === JSON.stringify({ rv: 7, pid: 0, how: 'folder' }) && /Shown in File Explorer: IMG_0001\.jpg/.test(byId.notice.textContent), JSON.stringify(open1 && open1.body));
    sandbox.__openReply = () => ({ Error: 'Not opened: Windows has no app set for .heic files.' });
    all(tileOf(2), 'button').find(b => b.textContent === '🖼 Open in photo app').click(); await settle();
    ok('Open in photo app: the organizer\'s refusal is shown', /Windows has no app set for \.heic files/.test(byId.notice.textContent) && byId.notice.className.includes('error'), byId.notice.textContent);
    sandbox.__openReply = null;
    // 7. The large view: never changes a tick.
    calls.length = 0;
    const keysBefore = JSON.stringify([...ev('ticks.keys')].sort());
    all(tileOf(0), 'button').find(b => b.className === 'thumb').click(); await settle();
    const stageImg = () => all(byId.viewerStage, 'img')[0];
    ok('large view: opens with the view picture, the mark and the path', byId.viewer.hidden === false && stageImg() && stageImg().src === '/__SESSION__/photo/7/0/view' && byId.viewerPath.textContent === 'Z:\\Photos\\Trip 2019\\IMG_0001.jpg' && byId.viewerMark.textContent === 'REMOVE', stageImg() && stageImg().src);
    ok('large view: the photo\'s pixel size, read now', byId.viewerInfo.textContent.includes('4032 × 3024 pixels'), byId.viewerInfo.textContent);
    const key = k => document.listeners.keydown.forEach(f => f({ key: k, preventDefault() {} }));
    key('ArrowRight'); await settle();
    ok('large view: → shows the next copy', stageImg().src === '/__SESSION__/photo/7/1/view', stageImg().src);
    key('PageDown'); await settle();
    ok('large view: Page Down shows the first copy of the next group', stageImg().src === '/__SESSION__/photo/7/2/view', stageImg().src);
    key('PageUp'); await settle();
    ok('large view: Page Up goes back to the first copy of the group before', stageImg().src === '/__SESSION__/photo/7/0/view', stageImg().src);
    byId.vFull.click(); await settle();
    ok('large view: 100% asks for the full-size picture', stageImg().src === '/__SESSION__/photo/7/0/full' && byId.vFull.textContent === 'Fit', stageImg().src);
    sandbox.__info = { Path: '', Size: 2500000, Modified: '2026-12-24 10:00', Changed: true, Width: null, Height: null, Problem: null };
    key('ArrowRight'); await settle();
    ok('large view: a file changed since the scan is said', /changed since the scan/.test(byId.viewerInfo.textContent), byId.viewerInfo.textContent);
    sandbox.__info = null;
    byId.vFolder.click(); await settle();
    ok('large view: Show in folder for the copy shown', JSON.stringify(calls.filter(c => c.route === '/api/photo-open').pop().body) === JSON.stringify({ rv: 7, pid: 1, how: 'folder' }), '');
    key('Escape'); await settle();
    ok('large view: Esc closes it, and looking changed no tick', byId.viewer.hidden === true && posts().length === 0 && JSON.stringify([...ev('ticks.keys')].sort()) === keysBefore, '');
    // 8. Between different photo sets: closed, view only, not counted.
    const bb = byId.betweenBox;
    ok('between photo sets: a closed section of its own with the count, filled only when opened', bb.hidden === false && /Copies in different photo sets \(1\) — view only/.test(byId.betweenTitle.textContent) && byId.betweenList.children.length === 0, byId.betweenTitle.textContent);
    bb.open = true; bb.dispatch('toggle'); await settle();
    const tb = tileOf(81);
    ok('between photo sets: view only: locked marks with the reason, no tick box, no Keep this one, both actions there', !!tb && markText(81) === '🔒 LOCKED' && all(byId.betweenList, 'input').length === 0 && !byId.betweenList.textContent.includes('Keep this one') && tb.textContent.includes('📂 Show in folder'), tb ? tb.textContent.slice(0, 120) : 'no tile');
    const setImgs = all(byId.betweenList, 'img'), waiting = ev('queue').map(item => item.img);
    ok('between photo sets: opening it asks for its pictures, after the ones of the page above', setImgs.length === 2 && setImgs.every(i => i.isConnected && waiting.includes(i)) && waiting.indexOf(setImgs[0]) === waiting.length - 2, `${setImgs.filter(i => waiting.includes(i)).length} of ${setImgs.length} waiting, ${waiting.length} in all`);
    ok('between photo sets: not counted as copies or space to free', byId.summary.textContent.includes('40 groups of identical photos · 81 copies'), byId.summary.textContent);
    // 9. Ticks changed on the Duplicates tab: the ping says so, the review reads them.
    calls.length = 0; sandbox.__serverKeys = ['g1|Z:\\Backup\\Phone\\IMG_0001.jpg']; seq = 50; sandbox.__tseq = 50;
    await sandbox.__intervals.find(i => i.ms === 10000).f(); await settle();
    ok('ticks from the Duplicates tab: a ping with a new number reads them, and the marks follow', calls.some(c => c.method === 'GET' && /^\/api\/photo-ticks\/\d+$/.test(c.route)) && markText(1) === 'REMOVE' && markText(0) === 'KEEP' && markText(6) === 'KEEP', calls.map(c => c.route).join(' '));
    calls.length = 0; (sandbox.window.listeners.focus || []).forEach(f => f()); await settle();
    ok('ticks: back in this tab, it asks whether they changed since its number', calls.some(c => c.route === '/api/photo-ticks/50'), calls.map(c => c.route).join(' '));
    // 10. Paging: the next page, its pictures only.
    calls.length = 0;
    // A picture that fails just as the page changes, which the organizer made this time (so it would be loaded once
    // more): its tile has left the page by then, so it is not asked for again. Page 1's pictures still loading finish.
    const retried = started().find(i => i.src === '/__SESSION__/photo/7/3/thumb');
    let retriedAgain = 0;
    Object.defineProperty(retried, 'src', { get() { return '/__SESSION__/photo/7/3/thumb'; }, set() { retriedAgain++; }, configurable: true });
    sandbox.__photoReply = () => reply(200);
    retried.dispatch('error');
    const page1Loading = started().filter(i => i !== retried && i.src !== '/__SESSION__/photo/7/0/thumb'), page1Waiting = imgs().filter(i => !i.src);
    all(byId.pagerTop, 'button').find(b => b.textContent === 'Next ▶').click();
    for (const i of page1Loading) i.dispatch('load');
    await settle();
    sandbox.__photoReply = null;
    ok('pages: the next page has the last 10 groups', all(byId.groups, 'section').length === 10 && /Page 2 of 2/.test(byId.pagerTop.textContent), '');
    // Every picture of the page shown is asked for, two at a time as the ones before load; the photo sets below too.
    const page2 = imgs(), shown = page2.concat(all(byId.betweenList, 'img')), loaded = new Set();
    let most = 0;
    for (let round = 0; round < 50; round++) {
      const loading = shown.filter(i => i.src && !loaded.has(i));
      most = Math.max(most, loading.length);
      if (!loading.length) break;
      for (const i of loading) { loaded.add(i); i.dispatch('load'); }
      await settle();
    }
    ok('pages: every picture on the page shown is asked for, two at a time', page2.length === 20 && shown.length === 22 && shown.every(i => i.src) && most === 2 && page2[0].src === '/__SESSION__/photo/7/61/thumb', `${shown.filter(i => i.src).length} of ${shown.length}, at most ${most} at a time, first ${page2[0] && page2[0].src}`);
    ok('pages: a picture whose tile left the page is never asked for', page1Loading.length === 2 && page1Waiting.length > 50 && page1Waiting.every(i => !i.src) && retriedAgain === 0, `${page1Waiting.filter(i => i.src).length} of page 1's waiting ones asked for; the failed one asked for again ${retriedAgain} times`);
    // Back to page 1 for what follows.
    all(byId.pagerTop, 'button').find(b => b.textContent === '◀ Previous').click(); await settle();
    // 11. Busy: a scan, a move or a removal: the pictures wait; when it ends, the results are checked first.
    sandbox.__busy = 'Duplicates are being removed: the photo review waits until that finishes.';
    await sandbox.__intervals.find(i => i.ms === 10000).f(); await settle();
    for (const i of imgs().filter(x => x.src)) i.dispatch('load'); await settle();
    ok('busy: said, and no more pictures are asked for meanwhile', byId.busyBox.hidden === false && /being removed/.test(byId.busyBox.textContent) && imgs().filter(x => x.src).length <= 2, byId.busyBox.textContent);
    sandbox.__busy = null; sandbox.__photosReply = () => reply(200, Object.assign({}, photos, { Rv: 8 }));
    calls.length = 0; await sandbox.__intervals.find(i => i.ms === 10000).f(); await settle();
    ok('busy over and the results changed (a removal): the tab says to reload, with a button', byId.busyBox.hidden === true && calls.some(c => c.route === '/api/photos') && byId.staleBox.hidden === false && /Reload this page/.test(byId.staleBox.textContent), byId.staleBox.textContent);
    all(byId.staleBox, 'button').find(b => b.textContent === 'Reload').click();
    ok('stale: Reload loads the page again', sandbox.__reloaded === 1, '');
    // 12. Closing: the tab tells the organizer (its own id), so the organizer stops only when every tab has gone.
    (sandbox.window.listeners.pagehide || []).forEach(f => f());
    ok('closing the tab: a beacon to close-review with this tab\'s id, never /close', (sandbox.__beacons || []).length === 1 && sandbox.__beacons[0] === '/__SESSION__/close-review/' + tabId, JSON.stringify(sandbox.__beacons));
    // 13. The page's own text: nothing is written as HTML, and nothing is fetched from elsewhere.
    ok('page source: no innerHTML or outerHTML, no address outside the organizer', !/innerHTML|outerHTML|insertAdjacentHTML/.test(pageText) && !/https?:\/\//.test(pageText), '');
    // 14. Two pings without an answer: the organizer is gone.
    sandbox.__pingFail = true;
    await sandbox.__intervals.find(i => i.ms === 10000).f(); await sandbox.__intervals.find(i => i.ms === 10000).f(); await settle();
    ok('organizer gone: said after two pings without an answer', byId.goneBox.hidden === false, '');
  } catch (e) { console.log('FAIL  exception: ' + e.stack); }
})();

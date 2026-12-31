// Runs the photo review page (web\review.html, Visual compare) with the DOM stand-in (dom.js) and made-up photo groups,
// and checks what it shows and asks the organizer. Run it with run-page-tests.ps1, which sets REVIEW_FILE. The page
// script is taken from that file at run time, so no copy of it is kept here. No picture is made or read: the organizer's
// answers are stood in for.
'use strict';
const fs = require('fs');
const { El, servedPage, trackFocus } = require('./dom.js');
if (!process.env.REVIEW_FILE) { console.log('FAIL  REVIEW_FILE is not set: run run-page-tests.ps1'); process.exit(1); }
const pageText = servedPage(process.env.REVIEW_FILE);
const scriptStart = pageText.indexOf('<script>'), scriptEnd = pageText.lastIndexOf('</script>');
if (scriptStart < 0 || scriptEnd < scriptStart) { console.log('FAIL  no <script> in ' + process.env.REVIEW_FILE); process.exit(1); }
let js = pageText.slice(scriptStart + '<script>'.length, scriptEnd);
const end = js.lastIndexOf('})();');
js = js.slice(0, end) + 'globalThis.__r = { ev: s => eval(s) };\n' + js.slice(end);
const ok = (name, cond, detail) => console.log((cond ? 'PASS  ' : 'FAIL  ') + name + (detail ? '  ' + detail : ''));

// Made-up photo groups: 60 of the main list (two pages, 50 and 10, at the 50 rows a page shown first), one with a
// locked copy and a HEIC photo, and one between two photo sets (view only).
const member = (pid, path, extra) => Object.assign({ Pid: pid, Path: path, Name: path.split('\\').pop(), Location: path.slice(0, path.lastIndexOf('\\')), Size: 2400000, Modified: '2019-07-14 18:03', Delete: false, Keep: false, Locked: false, LockReason: null, Note: null, Unit: '', UnitPath: '' }, extra || {});
const groups = [];
let pid = 0;
groups.push({ Id: 'g1', Relation: 'IDENTICAL', Category: 'Pictures', Size: 2400000, Between: false, Members: [
  member(pid++, 'Z:\\Photos\\Trip 2019\\IMG_0001.jpg', { Keep: true }), member(pid++, 'Z:\\Backup\\Phone\\IMG_0001.jpg', { Delete: true })] });
groups.push({ Id: 'g2', Relation: 'IDENTICAL', Category: 'Pictures', Size: 1800000, Between: false, Tie: true, Members: [
  member(pid++, 'Z:\\Photos\\Sea\\Shell.heic', { Keep: true, Modified: '2021-02-03 09:00' }), member(pid++, 'Z:\\Photos\\Album Kyiv\\Shell.heic', { Locked: true, LockReason: 'inside the photo set Z:\\Photos\\Album Kyiv: only the whole photo set can be removed', Unit: 'Photos', UnitPath: 'Z:\\Photos\\Album Kyiv' }),
  member(pid++, 'Z:\\Old\\Shell.heic', { Delete: true, Note: 'a name a person may have chosen' })] });
for (let i = 3; i <= 60; i++) groups.push({ Id: 'g' + i, Relation: 'IDENTICAL', Category: 'Pictures', Size: 1000, Between: false, Members: [
  member(pid++, 'Z:\\Pics\\A\\p' + i + '.png', { Keep: true, Size: 1000 }), member(pid++, 'Z:\\Pics\\B\\p' + i + '.png', { Delete: true, Size: 1000 })] });
groups.push({ Id: 'g99', Relation: 'IDENTICAL', Category: 'Pictures', Size: 5000, Between: true, Members: [
  member(pid++, 'Z:\\Sets\\Wedding\\DSC_7.jpg', { Locked: true, LockReason: 'inside the photo set Z:\\Sets\\Wedding', Unit: 'Photos', UnitPath: 'Z:\\Sets\\Wedding' }),
  member(pid++, 'Z:\\Sets\\Family\\DSC_7.jpg', { Locked: true, LockReason: 'inside the photo set Z:\\Sets\\Family', Unit: 'Photos', UnitPath: 'Z:\\Sets\\Family' })] });
const photos = { Rv: 7, ScanId: '3', ScanFinished: '2026-12-23 21:40', Busy: null, Groups: groups };
const startKeys = [];
for (const g of groups) for (const m of g.Members) if (m.Delete && !m.Locked) startKeys.push(g.Id + '|' + m.Path);

// The page, run in a context of its own, with the organizer's answers stood in for. openPage() starts it again with
// other photo groups (the folder rows below): the names here then point to that page. hash: the part of its address
// after "#" (the size range the Duplicates page sends), none if left out.
let byId, document, calls, sandbox, ev, seq = 1;
const reply = (status, body) => ({ ok: status >= 200 && status < 300, status, json: async () => { if (body === undefined) throw new Error('not JSON'); return body; } });
const vm = require('vm');
function openPage(photos, startKeys, hash) {
  const ids = {}, made = [];
  const doc = {
    createElement: t => new El(t), createTextNode: t => { const e = new El('#text'); e._text = String(t); return e; },
    getElementById: id => { if (!ids[id]) { ids[id] = new El('div'); ids[id].id = id; ids[id].inPage = true; } return ids[id]; },
    body: Object.assign(new El('body'), { inPage: true }), title: '', visibilityState: 'visible',
    listeners: {}, addEventListener(t, f) { (doc.listeners[t] = doc.listeners[t] || []).push(f); }
  };
  const box = {
    document: doc, console, Blob: class { constructor(p) { this.parts = p; } },
    window: { listeners: {}, addEventListener(t, f) { (box.window.listeners[t] = box.window.listeners[t] || []).push(f); }, scrollTo() {} },
    navigator: { sendBeacon(url) { (box.__beacons = box.__beacons || []).push(url); return true; } },
    location: { hash: hash || '', reload() { box.__reloaded = (box.__reloaded || 0) + 1; } },
    __intervals: [], setInterval(f, ms) { box.__intervals.push({ f, ms }); return box.__intervals.length; }, clearInterval() {},
    // Timers are recorded, and run only by a check.
    setTimeout(f, ms) { (box.__timeouts = box.__timeouts || []).push({ f, ms }); return box.__timeouts.length; }, clearTimeout() {},
    Node: El,
    fetch: async (url, opts) => {
      const route = url.replace(/^\/__SESSION__/, ''), method = (opts && opts.method) || 'GET';
      const call = { route, method, body: opts && opts.body ? JSON.parse(opts.body) : null };
      made.push(call);
      if (route === '/api/photos') return box.__photosReply ? box.__photosReply() : reply(200, photos);
      if (/^\/api\/photo-ticks(\/\d+)?$/.test(route)) return reply(200, box.__ticks(call));
      if (/^\/api\/photo-ping\//.test(route)) { if (box.__pingFail) throw new TypeError('Failed to fetch'); return reply(200, { ok: true, Busy: box.__busy || null, TicksSeq: box.__tseq === undefined ? 1 : box.__tseq }); }
      if (route === '/api/photo-open') return reply(200, box.__openReply ? box.__openReply(call) : { ok: true });
      if (/^\/api\/photo-info\//.test(route)) return reply(200, box.__info || { Path: '', Size: 2400000, Modified: '2019-07-14 18:03', Changed: false, Width: 4032, Height: 3024, Problem: null });
      if (/^\/api\/photo-folder\//.test(route)) return box.__folderReply ? box.__folderReply(call) : reply(404, { Error: 'Not found' });
      // The removal's routes (removalChecks): answered by the check that uses them.
      if (box.__routes && box.__routes[route]) return box.__routes[route](call);
      if (/^\/photo\//.test(route)) return box.__photoReply ? box.__photoReply(call) : reply(422, { Error: 'No preview: only Microsoft\'s picture decoders are used, and this picture needs another one.' });
      return reply(404, { Error: 'Not found' });
    }
  };
  seq = 1;
  box.__ticks = c => c.method === 'POST'
    ? (() => { const keys = new Set(box.__serverKeys); for (const ch of c.body.changes) { if (ch.on) keys.add(ch.key); else keys.delete(ch.key); } box.__serverKeys = [...keys]; return { Seq: ++seq, ScanId: '3', Keys: [...keys], Refused: [] }; })()
    : { Seq: seq, ScanId: '3', Keys: box.__serverKeys };
  box.__serverKeys = startKeys.slice();
  box.globalThis = box;
  byId = ids; document = doc; calls = made; sandbox = box; ev = s => box.__r.ev(s);
  vm.createContext(box);
  vm.runInContext(js, box);
}
openPage(photos, startKeys);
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
    ok('review: 50 groups on the first page of two, a pager above and below', sections.length === 50 && /Page 1 of 2 · 60 groups/.test(byId.pagerTop.textContent) && /Page 1 of 2/.test(byId.pagerBottom.textContent), `${sections.length} ${byId.pagerTop.textContent}`);
    ok('review: the scan the results come from is in the header', byId.scanStamp.textContent === 'Scan of 2026-12-23 21:40', byId.scanStamp.textContent);
    // 2. One tile per copy: the mark, the date as yy-mm-dd and the folder.
    const t0 = tileOf(0), t1 = tileOf(1), t3 = tileOf(3);
    ok('tile: KEEP for the copy that stays (green), REMOVE for the ticked one (red, ticked)', markText(0) === 'KEEP' && t0.className === 'tile keep' && markText(1) === 'REMOVE' && t1.className === 'tile remove' && all(t1, 'input')[0].checked === true && all(t0, 'input')[0].checked === false, `${markText(0)} ${markText(1)}`);
    ok('tile: the date as yy-mm-dd, the size and the folder', t0.textContent.includes('19-07-14 · 2.3 MB') && t0.textContent.includes('Z:\\Photos\\Trip 2019'), t0.textContent.slice(0, 160));
    ok('tile: a locked copy shows 🔒 with its reason, and has no tick box and no Keep this one', markText(3) === '🔒 LOCKED' && t3.className === 'tile lock' && t3.textContent.includes('only the whole photo set can be removed') && all(t3, 'input').length === 0 && !t3.textContent.includes('Keep this one'), t3.textContent.slice(0, 200));
    ok('tile: a note on a copy is shown', tileOf(4).textContent.includes('⚠ a name a person may have chosen'), '');
    ok('group: a tie says so', all(byId.groups, 'section')[1].textContent.includes('TIE'), '');
    ok('summary: what is ticked and what it frees, counting the main list only; under it Tick all, Untick all and the red button', byId.summary.textContent.includes('60 groups of identical photos · 121 copies') && byId.summary.textContent.includes('60 ticked for removal · frees') && JSON.stringify(all(byId.summary, 'button').map(b => b.textContent)) === JSON.stringify(['Tick all', 'Untick all', '🗑 Move selected to Recycle Bin…']) && !byId.summary.textContent.includes('organizer\'s page'), byId.summary.textContent);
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
    ok('tick: the summary follows', byId.summary.textContent.includes('59 ticked for removal'), byId.summary.textContent);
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
    const tb = tileOf(121);
    ok('between photo sets: view only: locked marks with the reason, no tick box, no Keep this one, both actions there', !!tb && markText(121) === '🔒 LOCKED' && all(byId.betweenList, 'input').length === 0 && !byId.betweenList.textContent.includes('Keep this one') && tb.textContent.includes('📂 Show in folder'), tb ? tb.textContent.slice(0, 120) : 'no tile');
    const setImgs = all(byId.betweenList, 'img'), waiting = ev('queue').map(item => item.img);
    ok('between photo sets: opening it asks for its pictures, after the ones of the page above', setImgs.length === 2 && setImgs.every(i => i.isConnected && waiting.includes(i)) && waiting.indexOf(setImgs[0]) === waiting.length - 2, `${setImgs.filter(i => waiting.includes(i)).length} of ${setImgs.length} waiting, ${waiting.length} in all`);
    ok('between photo sets: not counted as copies or space to free', byId.summary.textContent.includes('60 groups of identical photos · 121 copies'), byId.summary.textContent);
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
    ok('pages: every picture on the page shown is asked for, two at a time', page2.length === 20 && shown.length === 22 && shown.every(i => i.src) && most === 2 && page2[0].src === '/__SESSION__/photo/7/101/thumb', `${shown.filter(i => i.src).length} of ${shown.length}, at most ${most} at a time, first ${page2[0] && page2[0].src}`);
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
  await folderChecks();
  await sizeChecks();
  await rangeChecks();
  await errorChecks();
  await removalChecks();
  await dialogChecks();
  // 20. No "null" text anywhere: the stand-in records each null or undefined the page gave an element as a child.
  (() => { const s = El.strayKids; ok('no "null" text: nothing in these checks gave an element null or undefined as a child (a browser shows it as text)', s.length === 0, s.length ? s.length + ' times, into: ' + [...new Set(s)].join(', ') : ''); })();
  console.log('END  review-test.js: the last check ran');
})();

// 15. Folder rows: a whole folder of photos the same as another (identical folders, here three copies with 70 photos),
// or inside another (A INSIDE B, the other with 2 more files), on a page of their own: with 50 groups of files, two
// pages (50 and 2), and one more folder row between photo sets. Each check stands on its own, so each shows on its own
// whether it holds.
async function folderChecks() {
  let fp = 0;
  const filesGroup = id => ({ Id: id, Relation: 'IDENTICAL', Category: 'Pictures', Size: 1000, Between: false, Members: [
    member(fp++, 'Y:\\Pics\\A\\' + id + '.png', { Keep: true, Size: 1000 }), member(fp++, 'Y:\\Pics\\B\\' + id + '.png', { Delete: true, Size: 1000 })] });
  const folder = (path, extra) => Object.assign({ Path: path, Name: path.split('\\').pop(), Location: path.slice(0, path.lastIndexOf('\\')), Size: 2000000, FileCount: 73, Modified: '2020-05-01 10:00', Delete: false, Keep: false, Tie: false, Locked: false, LockReason: null, Note: null, Role: null, Unit: '', UnitPath: '' }, extra || {});
  const fg = [filesGroup('g1')];
  fg.push({ Id: 'g2', Kind: 'folders', Relation: 'IDENTICAL', Category: 'Pictures', Size: 2000000, FileCount: 73, Between: false, PhotoCount: 70, OtherCount: 3, Source: 'Y:\\Photos\\Trip 2019', Members: [
    folder('Y:\\Photos\\Trip 2019', { Keep: true }), folder('Y:\\Backup\\Trip 2019 (2)', { Delete: true }), folder('Y:\\Old\\Trip', { Delete: true })] });
  fg.push({ Id: 'g3', Kind: 'contained', Relation: 'INSIDE', Category: 'Pictures', Size: 500000, FileCount: 5, Between: false, Full: true, DifferingCount: 0, DifferingBytes: 0, OnlyInBCount: 2, PhotoCount: 5, OtherCount: 0, Source: 'Y:\\Photos\\Sea', Members: [
    folder('Y:\\Phone\\Sea picks', { Role: 'inside', Delete: true, Size: 500000, FileCount: 5 }),
    folder('Y:\\Photos\\Sea', { Role: 'container', Keep: true, Locked: true, LockReason: 'keeps the files of the other folder, so it always stays', Size: 700000, FileCount: 7 })] });
  for (let i = 4; i <= 52; i++) fg.push(filesGroup('g' + i));
  fg.push({ Id: 'g90', Kind: 'folders', Relation: 'IDENTICAL', Category: 'Pictures', Size: 9000, FileCount: 2, Between: true, PhotoCount: 2, OtherCount: 0, Source: 'Y:\\Sets\\Wedding\\Day', Members: [
    folder('Y:\\Sets\\Wedding\\Day', { Locked: true, LockReason: 'inside the photo set Y:\\Sets\\Wedding: only the whole photo set can be removed', Unit: 'Photos', Size: 9000, FileCount: 2 }),
    folder('Y:\\Sets\\Family\\Day', { Locked: true, LockReason: 'inside the photo set Y:\\Sets\\Family: only the whole photo set can be removed', Unit: 'Photos', Size: 9000, FileCount: 2 })] });
  const keys = [];
  for (const g of fg) for (const m of g.Members) if (m.Delete && !m.Locked) keys.push(g.Id + '|' + m.Path);
  openPage({ Rv: 7, ScanId: '3', ScanFinished: '2026-12-23 21:40', Busy: null, Groups: fg }, keys);
  // The organizer's list of a row's photos, 60 at a time, numbered on from 100 (g2), 200 (g3) and 300 (g90).
  const sets = { g2: { first: 100, count: 70, dir: 'Y:\\Photos\\Trip 2019' }, g3: { first: 200, count: 5, dir: 'Y:\\Photos\\Sea' }, g90: { first: 300, count: 2, dir: 'Y:\\Sets\\Wedding\\Day' } };
  sandbox.__folderReply = call => {
    const m = /^\/api\/photo-folder\/7\/(g[0-9]+)\/([0-9]+)$/.exec(call.route), set = m && sets[m[1]];
    if (!set) return reply(404, { Error: 'Not found' });
    const from = Number(m[2]), to = Math.min(set.count, from + 60), list = [];
    for (let i = from; i < to; i++) { const name = 'IMG_' + String(i + 1).padStart(4, '0') + '.jpg'; list.push({ Pid: set.first + i, Name: name, Path: set.dir + '\\' + name, Location: set.dir, Size: 30000, Modified: '2020-05-01 10:00' }); }
    return reply(200, { Rv: 7, Id: m[1], From: from, Count: set.count, More: set.count - to, Photos: list });
  };
  await settle();
  const check = async (name, fn) => { let cond = false, detail = ''; try { [cond, detail] = await fn(); } catch (e) { detail = 'exception: ' + e.message; } ok(name, cond, detail); };
  const sectionOf = id => all(byId.groups, 'section').concat(all(byId.betweenList, 'section')).find(s => s.dataset.group === id);
  const rowsOf = id => all(sectionOf(id), 'div').filter(d => d.className.startsWith('folder-row'));
  const rowMark = d => d.children.find(c => c.className.startsWith('mark')).textContent;
  const foldOf = id => all(sectionOf(id), 'button').find(b => / the photos$/.test(b.textContent));
  const photoTiles = id => all(sectionOf(id), 'div').filter(d => /^tile( |$)/.test(d.className));
  const listCalls = () => calls.filter(c => c.route.startsWith('/api/photo-folder/'));
  const done = new Set(), loading = () => imgs().filter(i => i.src && !done.has(i));
  const finish = async list => { for (const i of list) { done.add(i); i.dispatch('load'); } await settle(); };
  const key = k => document.listeners.keydown.forEach(f => f({ key: k, preventDefault() {} }));

  await check('folders: a folder row comes in closed, as one line: what the folders are, its photos and other files, and nothing asked for its photos', async () => {
    const s = sectionOf('g2'), c = sectionOf('g3');
    return [s.className === 'group folder' && s.textContent.includes('📁 Identical folders: “Trip 2019” = “Trip 2019 (2)” = “Trip”') && s.textContent.includes('IDENTICAL') && s.textContent.includes('70 photos (+3 other files) · 1.9 MB each')
      && c.className === 'group folder' && c.textContent.includes('📁 “Sea picks” is fully inside “Sea”') && c.textContent.includes('A INSIDE B') && c.textContent.includes('5 photos · 488 KB')
      && all(s, 'img').length === 0 && all(c, 'img').length === 0 && listCalls().length === 0 && foldOf('g2').textContent === '▸ Show the photos' && foldOf('g2').getAttribute('aria-expanded') === 'false', s.textContent.slice(0, 160)];
  });
  await check('folders: a folder the scan did not read fully is never called whole: "as far as the scan read", and "inside" for "fully inside"; without it, the words as before', async () => {
    const m = (name, role) => ({ Name: name, Role: role, Path: 'Z:\\' + name });
    const rows = [{ Kind: 'folders', Relation: 'IDENTICAL', Members: [m('Trip', 'copy'), m('Trip (2)', 'copy')] }, { Kind: 'folders', Relation: 'SAME_CONTENT', Members: [m('Trip', 'copy'), m('Trip (2)', 'copy')] },
      { Kind: 'contained', Relation: 'INSIDE', Members: [m('Sea picks', 'inside'), m('Sea', 'container')] }, { Kind: 'contained', Relation: 'SAME_FILES', Members: [m('Sea picks', 'inside'), m('Sea', 'container')] }];
    const off = rows.map(g => ev('folderTitle')(g)).join(' / ');
    rows.forEach(g => { g.NotFullyRead = 1; });
    const on = rows.map(g => ev('folderTitle')(g)).join(' / ');
    return [off === '📁 Identical folders: “Trip” = “Trip (2)” / 📁 Same content, different inner names: “Trip” ≈ “Trip (2)” / 📁 “Sea picks” is fully inside “Sea” / 📁 “Sea picks” has the same files, arranged differently, as “Sea”'
      && on === '📁 Identical folders, as far as the scan read: “Trip” = “Trip (2)” / 📁 Same content, different inner names, as far as the scan read: “Trip” ≈ “Trip (2)” / 📁 “Sea picks” is inside “Sea”, as far as the scan read / 📁 “Sea picks” has the same files, arranged differently, as “Sea”, as far as the scan read', off + ' || ' + on];
  });
  await check('folders: each folder of the row on its line with its mark; a box for each one that can go, none for the one that keeps the files; Keep this one only for identical folders', async () => {
    const two = rowsOf('g2'), three = rowsOf('g3');
    return [two.length === 3 && two.map(rowMark).join(',') === 'KEEP,REMOVE,REMOVE' && two.map(d => all(d, 'input')[0].checked).join(',') === 'false,true,true' && two.every(d => all(d, 'button').some(b => b.textContent === 'Keep this one'))
      && three.length === 2 && three.map(rowMark).join(',') === 'REMOVE,🔒 LOCKED' && all(three[0], 'input')[0].checked === true && all(three[1], 'input').length === 0 && three[1].textContent.includes('keeps the files of the other folder')
      && !sectionOf('g3').textContent.includes('Keep this one') && sectionOf('g3').textContent.includes('“Sea” has 2 more files that “Sea picks” does not have.'), two.concat(three).map(d => d.textContent.slice(0, 50)).join(' | ')];
  });
  await check('folders: the tick on the line is the Duplicates row\'s own (row|folder): sent, the mark and the summary (the folder\'s bytes) follow, and ticks from the Duplicates tab reach it', async () => {
    const before = byId.summary.textContent;
    calls.length = 0;
    const cb = all(rowsOf('g2')[1], 'input')[0]; cb.checked = false; cb.dispatch('change'); await settle();
    const sent = posts(), after = byId.summary.textContent, mark = rowMark(rowsOf('g2')[1]) + ' ' + rowsOf('g2')[1].className;
    sandbox.__serverKeys = sandbox.__serverKeys.concat('g2|Y:\\Backup\\Trip 2019 (2)'); seq += 5; sandbox.__tseq = seq;
    await sandbox.__intervals.find(i => i.ms === 10000).f(); await settle();
    return [before.includes('50 groups of identical photos · 100 copies · 2 folder groups of photos') && before.includes('53 ticked for removal (3 folders) · frees 4.3 MB')
      && sent.length === 1 && JSON.stringify(sent[0].body.changes) === JSON.stringify([{ key: 'g2|Y:\\Backup\\Trip 2019 (2)', on: false }]) && mark === 'KEEP folder-row keep'
      && after.includes('52 ticked for removal (2 folders) · frees 2.4 MB') && rowMark(rowsOf('g2')[1]) === 'REMOVE' && all(rowsOf('g2')[1], 'input')[0].checked === true, before + ' → ' + after];
  });
  await check('folders: one copy of identical folders stays: ticking the last one is refused here; Keep this one unticks this folder and ticks the others', async () => {
    calls.length = 0;
    all(rowsOf('g2')[1], 'button').find(b => b.textContent === 'Keep this one').click(); await settle();
    const sent = posts().map(p => p.body.changes), marks = rowsOf('g2').map(rowMark).join(',');
    const last = all(rowsOf('g2')[1], 'input')[0]; last.checked = true; last.dispatch('change'); await settle();
    const refused = posts().length === 1 && last.checked === false && /At least one copy in every group must stay/.test(byId.notice.textContent);
    all(rowsOf('g2')[0], 'button').find(b => b.textContent === 'Keep this one').click(); await settle();
    return [JSON.stringify(sent[0]) === JSON.stringify([{ key: 'g2|Y:\\Backup\\Trip 2019 (2)', on: false }, { key: 'g2|Y:\\Photos\\Trip 2019', on: true }, { key: 'g2|Y:\\Old\\Trip', on: true }])
      && marks === 'REMOVE,KEEP,REMOVE' && refused && rowsOf('g2').map(rowMark).join(',') === 'KEEP,REMOVE,REMOVE', JSON.stringify(sent) + ' ' + marks];
  });
  await check('folders: opened, it asks for its photos once, 60 at a time: tiles with no tick box, each naming its folder, with that folder\'s mark', async () => {
    calls.length = 0;
    foldOf('g2').click(); await settle();
    const t = photoTiles('g2');
    return [listCalls().length === 1 && listCalls()[0].route === '/api/photo-folder/7/g2/0' && t.length === 60 && t[0].dataset.pid === '100' && t[59].dataset.pid === '159'
      && t.every(d => all(d, 'input').length === 0 && d.textContent.includes('📁 In “Trip 2019”') && !d.textContent.includes('Keep this one')) && t[0].children.find(c => c.className.startsWith('mark')).textContent === 'KEEP'
      && foldOf('g2').textContent === '▾ Hide the photos' && sectionOf('g2').textContent.includes('60 of 70 photos shown') && all(sectionOf('g2'), 'button').some(b => b.textContent === 'Show the next 10'), `${listCalls().map(c => c.route).join(' ')}; ${t.length} tiles`];
  });
  await check('folders: its pictures are asked for first, before the page\'s pictures still waiting, two at a time, by number', async () => {
    const flying = loading();
    await finish(flying);
    const now = loading().map(i => i.src);
    return [flying.length === 2 && now.join(' ') === '/__SESSION__/photo/7/100/thumb /__SESSION__/photo/7/101/thumb', flying.map(i => i.src).join(' ') + ' → ' + now.join(' ')];
  });
  await check('folders: Show the next 10 asks from the 60th and adds the last 10; nothing more to ask for then', async () => {
    calls.length = 0;
    all(sectionOf('g2'), 'button').find(b => b.textContent === 'Show the next 10').click(); await settle();
    const t = photoTiles('g2');
    return [listCalls().length === 1 && listCalls()[0].route === '/api/photo-folder/7/g2/60' && t.length === 70 && t[69].dataset.pid === '169'
      && !all(sectionOf('g2'), 'button').some(b => /^Show the next/.test(b.textContent)) && sectionOf('g2').textContent.includes('70 of 70 photos shown'), `${listCalls().map(c => c.route).join(' ')}; ${t.length} tiles`];
  });
  await check('folders: closed, its tiles leave the page and none of its pictures still waiting is asked for; opened again, the photos read before, with no new list', async () => {
    calls.length = 0;
    const waiting = all(sectionOf('g2'), 'img').filter(i => !i.src), flying = loading();
    foldOf('g2').click(); await settle();
    const gone = photoTiles('g2').length === 0 && foldOf('g2').textContent === '▸ Show the photos';
    await finish(flying);
    const next = loading().map(i => i.src);
    foldOf('g2').click(); await settle();
    return [gone && waiting.length === 68 && waiting.every(i => !i.src) && next.length === 2 && next.every(s => Number(/\/photo\/7\/([0-9]+)\//.exec(s)[1]) < 100)
      && listCalls().length === 0 && photoTiles('g2').length === 70, `${waiting.filter(i => i.src).length} of ${waiting.length} waiting asked for; then ${next.join(' ')}; ${listCalls().length} list requests`];
  });
  await check('folders: a folder row counts as one group on a page; an open one is still open on the next page and back, with no new list', async () => {
    const p1 = all(byId.groups, 'section');
    const first = p1.length === 50 && p1.filter(s => s.className === 'group folder').length === 2 && /Page 1 of 2 · 52 groups/.test(byId.pagerTop.textContent);
    calls.length = 0;
    all(byId.pagerTop, 'button').find(b => b.textContent === 'Next ▶').click(); await settle();
    const p2 = all(byId.groups, 'section').map(s => s.dataset.group).join(',');
    all(byId.pagerTop, 'button').find(b => b.textContent === '◀ Previous').click(); await settle();
    return [first && p2 === 'g51,g52' && photoTiles('g2').length === 70 && foldOf('g2').getAttribute('aria-expanded') === 'true' && listCalls().length === 0, `${p1.length} sections, ${byId.pagerTop.textContent}; page 2: ${p2}`];
  });
  await check('folders: the large view walks the photos shown of an open row, says the folder, and its mark line shows every folder of the row', async () => {
    all(photoTiles('g2')[0], 'button').find(b => b.className === 'thumb').click(); await settle();
    const stage = () => (all(byId.viewerStage, 'img')[0] || {}).src;
    const marks = byId.viewerMark.children.map(c => c.textContent).join(' | '), info = byId.viewerInfo.textContent, first = stage();
    key('ArrowRight'); await settle(); const second = stage();
    key('PageDown'); await settle(); const nextGroup = stage();
    key('PageUp'); await settle(); const back = stage();
    key('Escape'); await settle();
    return [first === '/__SESSION__/photo/7/100/view' && marks === 'KEEP 📁 Trip 2019 | REMOVE 📁 Trip 2019 (2) | REMOVE 📁 Trip' && info.includes('📁 In “Trip 2019”')
      && second === '/__SESSION__/photo/7/101/view' && nextGroup === '/__SESSION__/photo/7/2/view' && back === '/__SESSION__/photo/7/100/view' && byId.viewer.hidden === true, `${first} [${marks}] ${second} ${nextGroup} ${back}`];
  });
  await check('folders: a folder row between photo sets is view only: no box and no Keep this one on its line, not counted, and it opens to its photos', async () => {
    const bb = byId.betweenBox; bb.open = true; bb.dispatch('toggle'); await settle();
    const s = sectionOf('g90'), rows = rowsOf('g90');
    calls.length = 0;
    foldOf('g90').click(); await settle();
    return [!!s && s.className === 'group folder' && rows.length === 2 && rows.every(d => rowMark(d) === '🔒 LOCKED') && all(s, 'input').length === 0 && !s.textContent.includes('Keep this one')
      && listCalls().length === 1 && photoTiles('g90').length === 2 && byId.summary.textContent.includes('2 folder groups of photos'), s ? s.textContent.slice(0, 160) : 'no row'];
  });
}

// 16. Rows per page, as on the Duplicates page: 25 · 50 · 100 · 200 above and below the list, 50 at first, held while
// the tab is open. The first group shown stays on the page when the size changes, and the large view walks the page
// as it is shown. 120 groups of files, on a page of their own; each check stands on its own.
async function sizeChecks() {
  let sp = 0;
  const sg = [];
  for (let i = 1; i <= 120; i++) sg.push({ Id: 'g' + i, Relation: 'IDENTICAL', Category: 'Pictures', Size: 1000, Between: false, Members: [
    member(sp++, 'X:\\Pics\\A\\s' + i + '.png', { Keep: true, Size: 1000 }), member(sp++, 'X:\\Pics\\B\\s' + i + '.png', { Delete: true, Size: 1000 })] });
  const keys = sg.map(g => g.Id + '|' + g.Members[1].Path);
  const results = list => ({ Rv: 7, ScanId: '3', ScanFinished: '2026-12-23 21:40', Busy: null, Groups: list });
  openPage(results(sg), keys);
  await settle();
  const check = async (name, fn) => { let cond = false, detail = ''; try { [cond, detail] = await fn(); } catch (e) { detail = 'exception: ' + e.message; } ok(name, cond, detail); };
  const shown = () => all(byId.groups, 'section').map(s => s.dataset.group);
  const sizes = bar => all(bar, 'button').filter(b => /^[0-9]+$/.test(b.textContent));
  const choose = (bar, n) => sizes(bar).find(b => b.textContent === String(n)).click();
  const pressed = bar => sizes(bar).filter(b => b.getAttribute('aria-pressed') === 'true').map(b => b.textContent + ' ' + b.className).join(',');
  const key = k => document.listeners.keydown.forEach(f => f({ key: k, preventDefault() {} }));

  await check('rows per page: 25 · 50 · 100 · 200 above and below the list, 50 chosen at first', async () => {
    const bars = [byId.pagerTop, byId.pagerBottom], s = shown();
    return [bars.every(b => b.textContent.includes('Rows per page:') && sizes(b).map(x => x.textContent).join(' ') === '25 50 100 200' && pressed(b) === '50 primary'
      && sizes(b).filter(x => x.getAttribute('aria-pressed') === 'false').length === 3)
      && s.length === 50 && s[0] === 'g1' && s[49] === 'g50' && /Page 1 of 3 · 120 groups/.test(byId.pagerTop.textContent), `${s.length} groups; ${byId.pagerTop.textContent}`];
  });
  await check('rows per page: choosing 100 shows groups 1-100, page 1 of 2, with 100 marked above and below; no tick sent and nothing asked again', async () => {
    calls.length = 0;
    choose(byId.pagerTop, 100); await settle();
    const s = shown();
    return [s.length === 100 && s[0] === 'g1' && s[99] === 'g100' && /Page 1 of 2 · 120 groups/.test(byId.pagerTop.textContent) && pressed(byId.pagerTop) === '100 primary'
      && pressed(byId.pagerBottom) === '100 primary' && !calls.some(c => c.route === '/api/photos' || c.method === 'POST'), `${s.length} groups, ${s[0]}-${s[s.length - 1]}; ${byId.pagerTop.textContent}; ${calls.map(c => c.route).join(' ')}`];
  });
  await check('rows per page: the first group shown stays on the page when the size changes, above or below the list; one page still offers the sizes', async () => {
    choose(byId.pagerTop, 25); await settle();
    const a = shown();
    for (let k = 0; k < 3; k++) { all(byId.pagerTop, 'button').find(b => b.textContent === 'Next ▶').click(); await settle(); }
    const b = shown();
    choose(byId.pagerBottom, 50); await settle();
    const c = shown(), cText = byId.pagerTop.textContent;
    choose(byId.pagerTop, 200); await settle();
    const d = shown(), top = byId.pagerTop;
    return [a.length === 25 && a[0] === 'g1' && b.length === 25 && b[0] === 'g76' && c.length === 50 && c[0] === 'g51' && c.includes('g76') && /Page 2 of 3/.test(cText)
      && d.length === 120 && !all(top, 'button').some(x => x.textContent === 'Next ▶') && sizes(top).length === 4 && pressed(top) === '200 primary',
      `25: ${a[0]}, then ${b[0]}; 50: ${c[0]} (${cText}); 200: ${d.length} groups (${top.textContent})`];
  });
  await check('rows per page: the large view walks the page as shown, at the size chosen', async () => {
    choose(byId.pagerTop, 100); await settle();
    // The first copy of the 80th group: past the 30 a page shown before.
    const tile = all(byId.groups, 'div').find(d => d.className.startsWith('tile') && d.dataset.pid === '158');
    all(tile, 'button').find(b => b.className === 'thumb').click(); await settle();
    const stage = () => (all(byId.viewerStage, 'img')[0] || {}).src;
    const first = stage(), count = ev('viewerList.length');
    key('PageDown'); await settle(); const next = stage();
    key('Escape'); await settle();
    return [first === '/__SESSION__/photo/7/158/view' && next === '/__SESSION__/photo/7/160/view' && count === 200 && byId.viewer.hidden === true, `${first} ${next}; ${count} copies in the view`];
  });
  await check('rows per page: 25 groups or fewer show no pager at all', async () => {
    openPage(results(sg.slice(0, 25)), keys.slice(0, 25)); await settle();
    return [byId.pagerTop.children.length === 0 && byId.pagerBottom.children.length === 0 && shown().length === 25, byId.pagerTop.textContent];
  });
}

// 17. The size range (S30): the Duplicates page sends its range after "#" when 🖼 Visual compare is clicked; the tab
// fills its own boxes from it and shows only the groups in it, each by its size as on that page. Files of 500 KB,
// 3 MB and 2 GB, identical folders of 10 MB, a folder of 1.5 MB inside another, 55 files of 1,000 bytes, and one
// group between photo sets (never filtered). Each check opens the tab again, so each stands on its own.
async function rangeChecks() {
  let rp = 0;
  const KB = 1024, MB = 1048576, GB = 1073741824;
  const filesGroup = (id, size) => ({ Id: id, Relation: 'IDENTICAL', Category: 'Pictures', Size: size, Between: false, Members: [
    member(rp++, 'W:\\Pics\\A\\' + id + '.png', { Keep: true, Size: size }), member(rp++, 'W:\\Pics\\B\\' + id + '.png', { Delete: true, Size: size })] });
  const folderGroup = (id, kind, size) => ({ Id: id, Kind: kind, Relation: kind === 'contained' ? 'INSIDE' : 'IDENTICAL', Category: 'Pictures', Size: size, FileCount: 4, Between: false, Full: true, DifferingCount: 0, DifferingBytes: 0, OnlyInBCount: 0, PhotoCount: 4, OtherCount: 0, Source: 'W:\\Keep\\' + id,
    Members: [member(rp++, 'W:\\Keep\\' + id, { Keep: true, Size: size, FileCount: 4, Role: kind === 'contained' ? 'container' : null, Locked: kind === 'contained', LockReason: kind === 'contained' ? 'keeps the files of the other folder, so it always stays' : null }),
      member(rp++, 'W:\\Copy\\' + id, { Delete: true, Size: size, FileCount: 4, Role: kind === 'contained' ? 'inside' : null })] });
  const rg = [filesGroup('r1', 500 * KB), filesGroup('r2', 3 * MB), filesGroup('r3', 2 * GB), folderGroup('r4', 'folders', 10 * MB), folderGroup('r5', 'contained', 1.5 * MB)];
  for (let i = 1; i <= 55; i++) rg.push(filesGroup('t' + i, 1000));
  rg.push(Object.assign(filesGroup('r9', 5 * GB), { Between: true }));
  rg[rg.length - 1].Members.forEach(m => { m.Locked = true; m.LockReason = 'inside the photo set W:\\Sets'; m.Delete = false; });
  const keys = rg.filter(g => !g.Between).map(g => g.Id + '|' + g.Members[1].Path);
  const results = { Rv: 7, ScanId: '3', ScanFinished: '2026-12-23 21:40', Busy: null, Groups: rg };
  const open = async hash => { openPage(results, keys, hash); await settle(); };
  const check = async (name, fn) => { let cond = false, detail = ''; try { [cond, detail] = await fn(); } catch (e) { detail = 'exception: ' + e.message; } ok(name, cond, detail); };
  const shown = () => all(byId.groups, 'section').map(s => s.dataset.group).join(',');
  const input = id => all(byId.sizeBar, 'input').find(x => x.attrs.id === id);
  const unit = label => all(byId.sizeBar, 'select').find(x => x.attrs['aria-label'] === label);
  const note = () => { const n = all(byId.sizeBar, 'span').find(x => x.attrs.id === 'sizeNote'); return n ? n.textContent : ''; };
  const clear = () => all(byId.sizeBar, 'button').find(x => x.attrs.id === 'sizeClear');
  const outside = () => { const n = all(byId.summary, 'span').find(x => x.attrs.id === 'outsideText'); return n ? n.textContent : ''; };
  // A box or unit changed: the tab is drawn again by a timer of 0 ms (once the focus has moved), run here by hand.
  const runLater = () => { const due = (sandbox.__timeouts || []).filter(x => x.ms === 0); sandbox.__timeouts = (sandbox.__timeouts || []).filter(x => x.ms !== 0); due.forEach(x => x.f()); };

  await check('size range: with no range in the address every group shows; the bar has empty boxes in MB, Clear off, no note', async () => {
    await open('');
    return [/Page 1 of 2 · 60 groups/.test(byId.pagerTop.textContent) && !byId.sizeBar.hidden && input('sizeMin').value === '' && input('sizeMax').value === '' && unit('Smallest size, unit').value === 'MB' && clear().disabled === true && note() === '' && outside() === '', byId.pagerTop.textContent];
  });
  await check('size range: from the address, from 1 MB: the 3 MB and 2 GB files, the 10 MB folders and the 1.5 MB folder inside; one page', async () => {
    await open('#min=1&minUnit=MB&max=&maxUnit=MB&n=5');
    return [shown() === 'r2,r3,r4,r5' && byId.pagerTop.children.length === 0 && input('sizeMin').value === '1' && note() === 'Outside this size: 56 groups hidden.' && clear().disabled !== true, shown() + ' / ' + note()];
  });
  await check('size range: the totals count the groups shown; ticked copies outside the range get a line of their own', async () => {
    await open('#min=1&minUnit=MB&max=&maxUnit=MB&n=5');
    const s = byId.summary.textContent;
    return [s.includes('2 groups of identical photos · 4 copies · 2 folder groups of photos') && s.includes('4 ticked for removal (2 folders)') && outside() === '56 more ticked copies are in groups outside this size. They stay ticked and are not removed from here.', s];
  });
  await check('size range: "1,5" from the address, both limits in the range: only the folder of exactly 1.5 MB', async () => {
    await open('#min=1%2C5&minUnit=MB&max=1%2C5&maxUnit=MB&n=1');
    return [shown() === 'r5' && input('sizeMin').value === '1,5' && input('sizeMax').value === '1,5', shown()];
  });
  await check('size range: a unit that is not KB, MB or GB is MB; a part that cannot be read is no limit', async () => {
    await open('#min=2&minUnit=TB&max=%E0%A4%A&maxUnit=GB&n=2');
    return [unit('Smallest size, unit').value === 'MB' && input('sizeMax').value === '' && shown() === 'r2,r3,r4', shown()];
  });
  await check('size range: up to 1 KB: the 55 small groups on two pages, counted as shown', async () => {
    await open('#min=&minUnit=MB&max=1&maxUnit=KB&n=3');
    return [/Page 1 of 2 · 55 groups/.test(byId.pagerTop.textContent) && all(byId.groups, 'section').length === 50 && note() === 'Outside this size: 5 groups hidden.', byId.pagerTop.textContent];
  });
  await check('size range: the large view walks only the groups shown', async () => {
    await open('#min=1&minUnit=MB&max=&maxUnit=MB&n=5');
    return [ev('pageGroups().map(g => g.Id).join(",")') === 'r2,r3,r4,r5', ev('pageGroups().map(g => g.Id).join(",")')];
  });
  await check('size range: typing in a box applies it on change and goes back to page 1, drawn once the focus has moved, which it keeps', async () => {
    await open('');
    all(byId.pagerTop, 'button').find(b => b.textContent === 'Next ▶').click(); await settle();
    const before = ev('page');
    const focused = [], ownFocus = El.prototype.focus; El.prototype.focus = function () { focused.push(this.id || this.attrs.id); };
    const box = input('sizeMax'); box.value = ' 600 '; box.dispatch('change'); await settle();
    const notYet = ev('page');
    document.activeElement = unit('Largest size, unit'); runLater(); await settle();
    const k = unit('Largest size, unit'); k.value = 'KB'; k.dispatch('change'); runLater(); await settle();
    El.prototype.focus = ownFocus; delete document.activeElement;
    return [notYet === 1 && focused[0] === 'sizeMaxUnit' && before === 1 && ev('page') === 0 && ev('sizeSet.max') === '600' && shown().split(',').length === 50 && shown().startsWith('r1,t1,') && /Page 1 of 2 · 56 groups/.test(byId.pagerTop.textContent), `${before} ${ev('page')} ${byId.pagerTop.textContent}`];
  });
  await check('size range: a click that leaves a box lands on the button pressed (Next), and the size still applies', async () => {
    await open('');
    const press = t => (document.listeners[t] || []).forEach(f => f({}));
    // The button under the pointer is the one drawn when it is pressed.
    const box = input('sizeMax'), next = all(byId.pagerTop, 'button').find(b => b.textContent === 'Next ▶');
    box.value = '600'; press('pointerdown'); box.dispatch('change'); runLater(); await settle();
    const stillThere = next.isConnected;
    next.click(); press('pointerup'); runLater(); await settle();
    // The click landed (page 2), and the size applies to it: 600 MB leaves out the 2 GB group.
    return [stillThere === true && ev('sizeSet.max') === '600' && /Page 2 of 2 · 59 groups/.test(byId.pagerTop.textContent), `${stillThere} ${byId.pagerTop.textContent}`];
  });
  await check('size range: crossed or not a number: said in red; crossed shows no group, with a box saying so; a bad box leaves the other limit applied', async () => {
    await open('#min=1&minUnit=GB&max=500&maxUnit=MB&n=4');
    const crossedShown = shown(), crossed = note(), crossedBad = all(byId.sizeBar, 'span').find(x => x.attrs.id === 'sizeNote').className, empty = all(byId.groups, 'div').some(d => d.attrs.id === 'sizeEmpty');
    const box = input('sizeMin'); box.value = 'abc'; box.dispatch('change'); runLater(); await settle();
    return [crossedShown === '' && crossed === '⛔ The smallest size is larger than the largest: no group can match.' && /\bbad\b/.test(crossedBad) && empty && /\bbad\b/.test(input('sizeMin').className) && note() === 'Type a number, such as 1.5 or 1,5: the smallest size is not applied. Outside this size: 1 group hidden.' && /Page 1 of 2 · 59 groups/.test(byId.pagerTop.textContent), `${crossed} | ${note()}`];
  });
  await check('size range: Clear shows every group again', async () => {
    await open('#min=1&minUnit=MB&max=&maxUnit=MB&n=5');
    clear().click(); await settle();
    return [/Page 1 of 2 · 60 groups/.test(byId.pagerTop.textContent) && input('sizeMin').value === '' && clear().disabled === true && note() === '' && outside() === '', byId.pagerTop.textContent];
  });
  await check('size range: the groups between photo sets are not filtered', async () => {
    await open('#min=&minUnit=MB&max=1&maxUnit=KB&n=3');
    return [/Copies in different photo sets \(1\)/.test(byId.betweenTitle.textContent), byId.betweenTitle.textContent.slice(0, 60)];
  });
  await check('size range: a new click on Visual compare (a new "#") loads the tab again, to take the new range', async () => {
    await open('#min=1&minUnit=MB&max=&maxUnit=MB&n=5');
    const was = sandbox.__reloaded || 0;
    (sandbox.window.listeners.hashchange || []).forEach(f => f());
    return [(sandbox.__reloaded || 0) === was + 1, String(sandbox.__reloaded)];
  });
}

// A bad answer, as on the Duplicates page (the requests are common.js's): a broken settings file shows the stop box, a
// wrong path the organizer's own words, and the error carries its status. When the organizer is gone, the tab says the
// Duplicates page's words, and no notice shows after that.
async function errorChecks() {
  openPage(photos, startKeys); await settle();
  const fatalBox = document.getElementById('fatalBox'), notice = document.getElementById('notice');
  const shown = all(byId.groups, 'section').length;
  let thrown = null;
  sandbox.__folderReply = () => reply(400, { Error: 'line 2, position 25: a stray comma', Fatal: true });
  await ev("api('/api/photo-folder/7/g0/0')").catch(e => { thrown = e; });
  ok('stop box: a broken settings file shows it on the photo review too, with the organizer\'s words and what to do', fatalBox.hidden === false
    && /^⛔ line 2, position 25: a stray comma\n\nThe organizer has stopped\. Fix the settings file, then start the organizer again \(Start File Organizer\.bat\)\.$/.test(fatalBox.textContent)
    && !!thrown && thrown.status === 400, fatalBox.textContent);
  ok('stop box: the page stays as it was under it (its groups; the box right under the notice, styled as on the Duplicates page)', shown === 50 && all(byId.groups, 'section').length === shown
    && /<div id="notice" class="notice" hidden><\/div>\s*<div id="fatalBox" class="notice error fatal" hidden><\/div>/.test(pageText)
    && /\.notice\.fatal\{white-space:pre-wrap;font-weight:600;border:1px solid var\(--red\)\}/.test(pageText), String(shown));
  thrown = null;
  sandbox.__folderReply = () => reply(404, { error: 'Not found' });
  await ev("api('/api/photo-folder/7/g0/0')").catch(e => { thrown = e; });
  ok('a wrong path: the organizer\'s own words ("Not found"), not "Request failed (404)", with the status', !!thrown && thrown.message === 'Not found' && thrown.status === 404, thrown && thrown.message);
  sandbox.__pingFail = true;
  await sandbox.__intervals.find(i => i.ms === 10000).f(); await sandbox.__intervals.find(i => i.ms === 10000).f(); await settle();
  ok('organizer gone: the Duplicates page\'s words, with how to go on', byId.goneBox.hidden === false
    && byId.goneBox.textContent === 'The organizer is no longer running (its window was closed, or it stopped by itself after a while with no sign of this page). You can close this tab. To go on, start it again with Start File Organizer.', byId.goneBox.textContent);
  notice.hidden = true;
  ev("notify('a notice after the organizer went')");
  ok('organizer gone: no notice shows after that', notice.hidden === true && notice.textContent !== 'a notice after the organizer went', notice.textContent);
}
// 19. The dialogs keep the keyboard (S40): the large view and #modal, as on the Duplicates page (web\common.js). The
// stand-in has no focus of its own: here focus() sets document.activeElement and tells the document's focusin listeners,
// as a browser does; a key is a keydown the check sends. The stand-in does not read the markup, so the large view's
// eight buttons are made here, inside it, in the page's order, and #modalBox is put inside #modal.
async function dialogChecks() {
  const keys = []; for (const g of photos.Groups) for (const m of g.Members) if (m.Delete && !m.Locked) keys.push(g.Id + '|' + m.Path);
  openPage(photos, keys); await settle();
  const untrack = trackFocus(document);
  const key = (k, extra) => { const e = Object.assign({ key: k, shiftKey: false, isComposing: false, prevented: false, preventDefault() { this.prevented = true; } }, extra); for (const f of document.listeners.keydown || []) f(e); return e.prevented; };
  const byIdNow = id => document.getElementById(id), at = () => document.activeElement, viewer = byIdNow('viewer'), modal = byIdNow('modal'), modalBox = byIdNow('modalBox');
  try {
    modal.append(modalBox);
    const bar = ['vPrevGroup', 'vPrev', 'vNext', 'vNextGroup', 'vFull', 'vFolder', 'vApp', 'vClose'].map(id => { const b = new El('button'); b.id = id; viewer.append(b); return b; });
    const thumb = all(byId.groups, 'button').find(b => b.className === 'thumb');
    thumb.focus(); thumb.click(); await settle();
    ok('large view: it opens with the focus on itself, out of the Tab order', viewer.hidden === false && at() === viewer && viewer.attrs.tabindex === '-1', at() && (at().id || at().className));
    const fromView = key('Tab') && at() === bar[0];
    const lastToFirst = (bar[7].focus(), key('Tab')) && at() === bar[0];
    const firstToLast = key('Tab', { shiftKey: true }) && at() === bar[7];
    thumb.focus(); const pulled = at() === viewer;
    ok('large view: Tab goes round its own buttons (⇞ Group first, ✕ Close last) and back, never to the photos behind', fromView && lastToFirst && firstToLast && pulled, [fromView, lastToFirst, firstToLast, pulled].join(' '));
    key('Escape'); await settle();
    ok('large view: Escape closes it, as before, and the focus goes back to the photo it was opened from', viewer.hidden === true && at() === thumb, at() && (at().id || at().className));
    const red = all(byId.summary, 'button').find(b => b.id === 'recycleBtn');
    red.focus(); red.click(); await settle();
    const opened = modal.hidden === false && at() === modalBox && all(modalBox, 'h2')[0].attrs.id === 'modalTitle';
    const redNow = all(byId.summary, 'button').find(b => b.id === 'recycleBtn'); byId.recycleBtn = redNow;
    all(modalBox, 'button').find(b => b.textContent === 'Cancel').click(); await settle();
    ok('Final summary here too: it takes the focus on its box; the ticks read on the way draw the red button again (the focus falls to the body, as in a browser), and Cancel gives the focus back to it as drawn now', opened && modal.hidden === true && at() === redNow && red !== redNow && !red.isConnected && /<div id="modal" class="modal" hidden role="dialog" aria-modal="true" aria-labelledby="modalTitle">/.test(pageText), opened + ' ' + (at() && at().id));
    // Escape presses its Cancel: nothing is sent to the organizer.
    redNow.focus(); redNow.click(); await settle();
    const redThen = all(byId.summary, 'button').find(b => b.id === 'recycleBtn'); byId.recycleBtn = redThen;
    const shownAgain = modal.hidden === false && /^Final summary/.test(all(modalBox, 'h2')[0].textContent), before = calls.length;
    const pressed = key('Escape'); await settle();
    ok('Final summary: Escape presses Cancel: it closes, the focus goes back to the red button, and nothing is sent to the organizer', shownAgain && pressed && modal.hidden === true && at() === redThen && calls.length === before, [shownAgain, pressed, modal.hidden, at() && at().id, calls.length - before].join(' '));
    // A Final summary that opens over the large view (a photo clicked while the red button's sync was on its way).
    thumb.focus(); thumb.click(); await settle();
    ev('RV_PAGE.confirm()'); await settle();
    const over = viewer.hidden === false && modal.hidden === false && modal.style.zIndex === '21';
    const esc1 = key('Escape') && modal.hidden === true && viewer.hidden === false && at() === viewer;
    const esc2 = key('Escape') && viewer.hidden === true;
    ok('a Final summary over the large view: one Escape closes the summary only, the next the large view', over && esc1 && esc2, [over, esc1, esc2].join(' '));
    // The organizer gone: nothing in a dialog can act any more, and the large view keeps no hold on the keyboard.
    thumb.focus(); thumb.click(); await settle();
    ev('showGone()');
    thumb.focus(); const stays = at() === thumb;
    bar[7].focus(); const free = !key('Tab');
    ok('the gone box: once it shows, the large view keeps no hold: focus on the page behind stays, a Tab is not turned', byIdNow('goneBox').hidden === false && stays && free, stays + ' ' + free);
    const goneEscape = key('Escape') && viewer.hidden === true;
    ok('the gone box: Escape still closes the large view, as before', goneEscape, String(goneEscape));
  } catch (e) { ok('dialogs: exception', false, e.stack); }
  finally { untrack(); }
}

// 18. Removing the ticked copies from this tab: Tick all, Untick all and the red button under the totals, with the
// Duplicates page's Final summary, removal, progress and Done boxes (web\common.js), through the photo review's own
// names for them. Groups of 3 MB, 1 MB, 2 KB, 4 KB (one copy locked) and 5 KB (both copies suggested), one between photo
// sets, and two ticks in the Duplicates page's other rows, which this tab never shows.
async function removalChecks() {
  let rp = 0;
  const grp = (id, size, list, extra) => Object.assign({ Id: id, Kind: 'files', Relation: 'IDENTICAL', Category: 'Pictures', Size: size, Between: false,
    Members: list.map(([path, x]) => member(rp++, path, Object.assign({ Size: size }, x))) }, extra || {});
  const rg = [
    grp('r1', 3145728, [['Z:\\Trip\\IMG_1.jpg', { Keep: true }], ['Z:\\Backup\\IMG_1.jpg', { Delete: true }]]),
    grp('r2', 1048576, [['Z:\\Sea\\S.jpg', { Keep: true }], ['Z:\\Backup\\S.jpg', { Delete: true }], ['Z:\\Old\\S.jpg', { Delete: true }]]),
    grp('r3', 2048, [['Z:\\Icons\\a.png', { Keep: true }], ['Z:\\Backup\\a.png', { Delete: true }]]),
    grp('r4', 4096, [['Z:\\Lock\\k.png', { Keep: true }], ['Z:\\Set\\k.png', { Delete: true, Locked: true, LockReason: 'inside the photo set Z:\\Set: only the whole photo set can be removed' }], ['Z:\\Other\\k.png', {}]]),
    grp('r6', 5000, [['Z:\\Two\\t1.png', { Delete: true }], ['Z:\\Two\\t2.png', { Delete: true }]]),
    grp('r9', 9000, [['Z:\\Sets\\A\\w.jpg', { Locked: true, LockReason: 'inside the photo set Z:\\Sets\\A' }], ['Z:\\Sets\\B\\w.jpg', { Locked: true, LockReason: 'inside the photo set Z:\\Sets\\B' }]], { Between: true })];
  const rphotos = { Rv: 7, ScanId: '3', ScanFinished: '2026-12-23 21:40', Busy: null, UseToDelete: true, Groups: rg };
  const K = { r1: 'r1|Z:\\Backup\\IMG_1.jpg', r2b: 'r2|Z:\\Backup\\S.jpg', r2c: 'r2|Z:\\Old\\S.jpg', r3: 'r3|Z:\\Backup\\a.png', r6a: 'r6|Z:\\Two\\t1.png', r6b: 'r6|Z:\\Two\\t2.png', r4: 'r4|Z:\\Set\\k.png', d7: 'd7|C:\\Docs\\a.pdf', d8: 'd8|C:\\Music\\b.mp3' };
  const RANGE = '#min=1&minUnit=MB&max=&maxUnit=MB';
  const check = async (name, fn) => { let cond = false, detail = ''; try { [cond, detail] = await fn(); } catch (e) { detail = 'exception: ' + e.message; } ok(name, cond, detail); };
  const btn = id => all(byId.summary, 'button').find(b => b.id === id);
  const modalButtons = () => all(byId.modalBox, 'button').map(b => b.textContent);
  const modalButton = text => all(byId.modalBox, 'button').find(b => b.textContent === text);
  const runTimers = async () => { const due = sandbox.__timeouts || []; sandbox.__timeouts = []; for (const x of due) x.f(); await settle(); };
  const changesOf = p => JSON.stringify(p.body.changes);
  const ping = async () => { await sandbox.__intervals.find(i => i.ms === 10000).f(); await settle(); };
  // The organizer's ticks changed in the Duplicates tab: a ping with a new number, and the tab reads them.
  const serverTicks = async keys => { sandbox.__serverKeys = keys.slice(); seq += 10; sandbox.__tseq = seq; await ping(); };
  const SLEEP_ON = { Available: true, Work: 'removal', Auto: true, On: true, Active: true, Paused: false };
  // A removal from the red button to its Done box: the routes answer running, running, then the result.
  async function removeAll(result) {
    const sent = [];
    sandbox.__routes = {
      '/api/photo-dedupe': call => { sent.push(call); return reply(200, { Phase: 'running', Done: 0, Total: 2, Hashed: 0, Current: '' }); },
      '/api/photo-dedupe-status': () => { const n = sent.push({ status: true }); return reply(200, n < 3 ? { Phase: 'running', Done: 1, Total: 2, Hashed: 2, Current: 'Z:\\Backup\\IMG_1.jpg', PreventSleep: SLEEP_ON } : { Phase: 'done', Result: result, PreventSleep: Object.assign({}, SLEEP_ON, { Work: '', On: false, Active: false }) }); },
      '/api/photo-prevent-sleep': call => { sent.push(call); return reply(200, Object.assign({}, SLEEP_ON, { On: !!call.body.on })); },
      '/api/photo-remove-empty': call => { sent.push(call); return reply(200, { Removed: call.body.paths.length, LeftAlone: 0, Lines: ['Removed: ' + call.body.paths[0]], Updated: true }); }
    };
    btn('recycleBtn').click(); await settle();
    modalButton('Confirm: move to Recycle Bin').click(); await settle();
    return sent;
  }
  const RESULT = { Recycled: 2, Parked: 0, LeftAlone: 0, Updated: true, Halted: null, EmptyAfter: [], ReportPath: 'R:\\Reports\\removal.log', CsvPath: 'R:\\Reports\\removal.csv', Lines: ['Recycled: Z:\\Backup\\IMG_1.jpg', 'Recycled: Z:\\Backup\\S.jpg'] };

  openPage(rphotos, [K.r1, K.r2b, K.r3, K.d7, K.d8]); await settle();
  await check('removal: under the totals, Tick all, Untick all and the red button with the Duplicates page\'s words and look; no "confirm on the organizer\'s page" any more', async () => {
    const r = btn('recycleBtn');
    return [JSON.stringify(all(byId.summary, 'button').map(b => b.textContent)) === JSON.stringify(['Tick all', 'Untick all', '🗑 Move selected to Recycle Bin…']) && r.className === 'danger-solid' && !r.disabled
      && !byId.summary.textContent.includes('organizer\'s page') && !/Nothing is removed from this tab/.test(pageText) && /🗑 Move selected to Recycle Bin… under the totals shows the Final summary/.test(pageText), byId.summary.textContent];
  });
  await check('Untick all, no size range: every copy of this tab\'s groups, sent as one change; the Duplicates page\'s other rows stay ticked', async () => {
    calls.length = 0; btn('untickAllBtn').click(); await settle();
    return [posts().length === 1 && changesOf(posts()[0]) === JSON.stringify([{ key: K.r1, on: false }, { key: K.r2b, on: false }, { key: K.r3, on: false }])
      && JSON.stringify(sandbox.__serverKeys.slice().sort()) === JSON.stringify([K.d7, K.d8].sort()), posts().map(changesOf).join(' ')];
  });
  await check('red button: off while nothing is ticked in this tab\'s groups', async () => [btn('recycleBtn').disabled === true && /Nothing ticked for removal/.test(byId.summary.textContent), byId.summary.textContent]);
  await check('Tick all: the suggested copies of every group shown, as one change; never a locked copy or one between photo sets, and one copy of every group stays', async () => {
    calls.length = 0; btn('tickAllBtn').click(); await settle();
    return [posts().length === 1 && changesOf(posts()[0]) === JSON.stringify([{ key: K.r1, on: true }, { key: K.r2b, on: true }, { key: K.r2c, on: true }, { key: K.r3, on: true }, { key: K.r6a, on: true }])
      && !btn('recycleBtn').disabled, posts().map(changesOf).join(' ')];
  });

  openPage(rphotos, [K.r1, K.r3, K.d7, K.d8], RANGE); await settle();
  await check('Tick all with a size range: only the groups in it; one already ticked is not sent again', async () => {
    calls.length = 0; btn('tickAllBtn').click(); await settle();
    return [posts().length === 1 && changesOf(posts()[0]) === JSON.stringify([{ key: K.r2b, on: true }, { key: K.r2c, on: true }]), posts().map(changesOf).join(' ')];
  });
  await check('Untick all with a size range: only the groups shown; ticks outside the size and in the other rows stay', async () => {
    calls.length = 0; btn('untickAllBtn').click(); await settle();
    return [posts().length === 1 && changesOf(posts()[0]) === JSON.stringify([{ key: K.r1, on: false }, { key: K.r2b, on: false }, { key: K.r2c, on: false }])
      && JSON.stringify(sandbox.__serverKeys.slice().sort()) === JSON.stringify([K.r3, K.d7, K.d8].sort()) && /the ticks in groups outside this size stay/.test(btn('untickAllBtn').attrs.title), posts().map(changesOf).join(' ')];
  });
  await serverTicks([K.r1, K.r2b, K.r3, K.d7, K.d8]);
  await check('Final summary: the ticks read again first, then exactly the ticked copies of the groups shown, as files, with what they free', async () => {
    calls.length = 0; btn('recycleBtn').click(); await settle();
    const paths = all(byId.modalBox, 'div').filter(d => d.className === 'path').map(d => d.textContent);
    return [byId.modal.hidden === false && calls[0] && calls[0].route === '/api/photo-ticks' && all(byId.modalBox, 'h2')[0].textContent === 'Final summary: move 2 items to the Recycle Bin?'
      && JSON.stringify(paths) === JSON.stringify(['📄 Z:\\Backup\\IMG_1.jpg', '📄 Z:\\Backup\\S.jpg']) && byId.modalBox.textContent.includes('This frees about 4.0 MB'), JSON.stringify(paths) + ' ' + calls.map(c => c.route).join(' ')];
  });
  await check('Final summary: a line for the ticks outside the size, and one for the ticks in rows this tab does not show', async () => {
    const t = byId.modalBox.textContent;
    return [t.includes('1 more ticked copy is in groups outside this size, and is not removed now.') && t.includes('2 more ticked copies are in rows this tab does not show (the Duplicates tab), and are not removed now.'), t.slice(0, 600)];
  });
  await check('Final summary: the Recycle Bin sentence follows the organizer\'s setting (UseToDelete), and Cancel removes nothing', async () => {
    const said = byId.modalBox.textContent.includes('moved to _to_delete on its own drive instead');
    calls.length = 0; modalButton('Cancel').click(); await settle();
    return [said && byId.modal.hidden === true && !calls.some(c => c.method === 'POST'), calls.map(c => c.route).join(' ')];
  });
  await check('Confirm, the ticks changed in the Duplicates tab meanwhile: a new summary that says so, nothing removed', async () => {
    btn('recycleBtn').click(); await settle();
    sandbox.__serverKeys = [K.r1, K.r3, K.d7, K.d8]; seq += 10;
    calls.length = 0; modalButton('Confirm: move to Recycle Bin').click(); await settle();
    return [!calls.some(c => c.route === '/api/photo-dedupe') && byId.modal.hidden === false && byId.modalBox.textContent.includes('⚠ The ticks changed in the Duplicates tab since the last summary. This is the new list.')
      && all(byId.modalBox, 'h2')[0].textContent === 'Final summary: move 1 item to the Recycle Bin?', calls.map(c => c.route).join(' ')];
  });
  modalButton('Cancel').click(); await settle();
  await serverTicks([K.r1, K.r2b, K.r3, K.d7, K.d8]);
  let sent = [];
  await check('Confirm: the photo review\'s name for removing gets exactly the list shown', async () => {
    sent = await removeAll(RESULT);
    const post = sent.find(c => c.route === '/api/photo-dedupe');
    return [!!post && JSON.stringify(post.body) === JSON.stringify({ groups: [{ id: 'r1', delete: ['Z:\\Backup\\IMG_1.jpg'] }, { id: 'r2', delete: ['Z:\\Backup\\S.jpg'] }] }), JSON.stringify(post && post.body)];
  });
  await check('progress: the Duplicates page\'s box, with Prevent sleep in it; the status asked through the photo review\'s name', async () => {
    const title = all(byId.modalBox, 'h2')[0].textContent, hasSwitch = all(byId.modalBox, 'button').some(b => b.className === 'switch');
    await runTimers();
    return [title === 'Removing duplicates…' && hasSwitch && calls.some(c => c.route === '/api/photo-dedupe-status') && byId.sleepBtnModal.attrs['aria-checked'] === 'true' && byId.sleepBtnModal.disabled === false, title];
  });
  await check('Prevent sleep: the switch changes it through the photo review\'s name', async () => {
    all(byId.modalBox, 'button').find(b => b.className === 'switch').click(); await settle();
    const post = calls.find(c => c.route === '/api/photo-prevent-sleep');
    return [!!post && post.method === 'POST' && JSON.stringify(post.body) === JSON.stringify({ on: false }), JSON.stringify(post && post.body)];
  });
  await check('Done: what went, the report and CSV, and Back to Visual compare only: no Scan again (scanning is on the organizer\'s page)', async () => {
    await runTimers(); await runTimers();
    const t = byId.modalBox.textContent;
    return [all(byId.modalBox, 'h2')[0].textContent === 'Done' && t.includes('2 moved to the Recycle Bin, 0 left alone. The list is up to date') && t.includes('Report: R:\\Reports\\removal.log')
      && JSON.stringify(modalButtons()) === JSON.stringify(['Back to Visual compare']), JSON.stringify(modalButtons()) + ' ' + t.slice(0, 200)];
  });
  await check('own removal: no "results changed" box when it ends, though the results changed with it', async () => {
    sandbox.__busy = 'Duplicates are being removed: the photo review waits until that finishes.'; await ping();
    sandbox.__busy = null; sandbox.__photosReply = () => reply(200, Object.assign({}, rphotos, { Rv: 8 }));
    calls.length = 0; await ping();
    sandbox.__photosReply = null;
    return [ev('stale') === false && document.getElementById('staleBox').textContent === '' && !calls.some(c => c.route === '/api/photos'), calls.map(c => c.route).join(' ')];
  });
  await check('Back to Visual compare: loads the tab again (new photos and ticks; the size range stays in the address)', async () => {
    const before = sandbox.__reloaded || 0;
    modalButton('Back to Visual compare').click(); await settle();
    return [sandbox.__reloaded === before + 1 && byId.modal.hidden === true, String(sandbox.__reloaded)];
  });

  openPage(rphotos, [K.r1, K.r2b, K.d7], RANGE); await settle();
  await check('Done, the list not brought up to date: says to scan again on the organizer\'s page, with Back only', async () => {
    await removeAll(Object.assign({}, RESULT, { Updated: false })); await runTimers(); await runTimers(); await runTimers();
    const t = byId.modalBox.textContent;
    return [t.includes('The list could not be brought up to date (the log says why), so scan again on the organizer\'s page.') && JSON.stringify(modalButtons()) === JSON.stringify(['Back to Visual compare']), JSON.stringify(modalButtons()) + ' ' + t.slice(0, 200)];
  });
  openPage(rphotos, [K.r1, K.r2b, K.d7], RANGE); await settle();
  await check('empty folders after it: offered, and moved through the photo review\'s name; then Back only', async () => {
    const sentNow = await removeAll(Object.assign({}, RESULT, { EmptyAfter: ['Z:\\Backup'] })); await runTimers(); await runTimers(); await runTimers();
    const offered = modalButtons().includes('Move ticked empty folders to Recycle Bin');
    modalButton('Move ticked empty folders to Recycle Bin').click(); await settle();
    const post = sentNow.find(c => c.route === '/api/photo-remove-empty');
    return [offered && !!post && JSON.stringify(post.body) === JSON.stringify({ paths: ['Z:\\Backup'] }) && all(byId.modalBox, 'h2')[0].textContent === 'Empty folders'
      && JSON.stringify(modalButtons()) === JSON.stringify(['Back to Visual compare']), JSON.stringify(modalButtons())];
  });
  openPage(rphotos, [K.r1, K.r2b, K.d7], RANGE); await settle();
  await check('a removal the organizer refuses: the box closes, its words are shown, and the results are checked as after a busy time', async () => {
    sandbox.__routes = { '/api/photo-dedupe': () => reply(409, { Error: 'Wait until the current task has finished.' }) };
    sandbox.__photosReply = () => reply(200, Object.assign({}, rphotos, { Rv: 8 }));
    btn('recycleBtn').click(); await settle();
    calls.length = 0; modalButton('Confirm: move to Recycle Bin').click(); await settle();
    sandbox.__photosReply = null;
    return [byId.modal.hidden === true && /Wait until the current task has finished/.test(byId.notice.textContent) && calls.some(c => c.route === '/api/photos') && ev('stale') === true && /Reload this page to see them/.test(document.getElementById('staleBox').textContent), byId.notice.textContent];
  });
  openPage(rphotos, [K.r1, K.r2b, K.d7], RANGE); await settle();
  await check('results changed since the tab was loaded: the red button, Tick all and Untick all say to reload, and change nothing', async () => {
    ev('showStale()');
    calls.length = 0; const modal = document.getElementById('modal'), shownBefore = modal.hidden;
    for (const id of ['recycleBtn', 'tickAllBtn', 'untickAllBtn']) btn(id).click();
    await settle();
    return [!calls.some(c => c.method === 'POST' || c.route.startsWith('/api/photo-ticks')) && modal.hidden === shownBefore && byId.notice.textContent === '⟳ The results changed since this page was loaded (a new scan, or copies removed). Reload this page to see them.',
      byId.notice.textContent];
  });
}

// Runs the page script with a small DOM stand-in and the fixture state, then exercises the duplicates view.
// Run it with run-page-tests.ps1, which sets PAGE_FILE to the organizer's web\index.html. The page script is taken
// from that file at run time (between its first <script> and its last </script>), so no copy of it is kept here.
// The fixture (fixture-state.json) uses made-up names only.
const fs = require('fs');
const path = require('path');
const dir = __dirname;
if (!process.env.PAGE_FILE) { console.log('FAIL  PAGE_FILE is not set: run run-page-tests.ps1'); process.exit(1); }
const pageFileText = fs.readFileSync(process.env.PAGE_FILE, 'utf8');
const scriptStart = pageFileText.indexOf('<script>'), scriptEnd = pageFileText.lastIndexOf('</script>');
if (scriptStart < 0 || scriptEnd < scriptStart) { console.log('FAIL  no <script> in ' + process.env.PAGE_FILE); process.exit(1); }
let js = pageFileText.slice(scriptStart + '<script>'.length, scriptEnd);
const hook = 'globalThis.__t = { treeNode, renderDups, toggleDup, dupChecks, key, exportSelected, updateDupSummary, getState: () => state, setView: v => { view = v; }, setFilters: (r, d) => { dupRelation = r; dupDrive = d; }, setTierUnit: (tier, unit) => { dupTier = tier; dupUnit = unit; },renderHeader, renderSettingsBanner, stampText, api, renderNav, setState: s => { state = s; }, ev: s => eval(s) };\n';
const end = js.lastIndexOf('})();');
js = js.slice(0, end) + hook + js.slice(end);
const state = JSON.parse(fs.readFileSync(path.join(dir, 'fixture-state.json'), 'utf8'));

const { El } = require('./dom.js');
const byId = {};
const document = {
  createElement: t => new El(t), createTextNode: t => { const e = new El('#text'); e._text = String(t); return e; },
  getElementById: id => { if (!byId[id]) { byId[id] = new El('div'); byId[id].id = id; byId[id].inPage = true; } return byId[id]; },
  body: Object.assign(new El('body'), { inPage: true }), title: '', visibilityState: 'visible',
  // Document listeners are recorded too (visibilitychange), and run only by a check.
  listeners: {}, addEventListener(t, f) { (document.listeners[t] = document.listeners[t] || []).push(f); }
};
const sandbox = {
  // Window listeners are recorded (never run by themselves), so a check can raise a page error.
  document, window: { addEventListener(type, f) { const l = sandbox.__winListeners = sandbox.__winListeners || {}; (l[type] = l[type] || []).push(f); }, location: { href: '' }, scrollTo() {}, close() { sandbox.__winClosed = (sandbox.__winClosed || 0) + 1; },
    open(url, name) { (sandbox.__winOpened = sandbox.__winOpened || []).push({ url, name }); return sandbox.__popupBlocked ? null : {}; } }, navigator: { sendBeacon() {} },
  // Timers are recorded (and never run by themselves), so a check can see which are set and run one.
  __tid: 0, __intervals: new Map(), __timeouts: new Map(),
  Node: El, setInterval(f, ms) { const id = ++sandbox.__tid; sandbox.__intervals.set(id, { f, ms }); return id; }, clearInterval(id) { sandbox.__intervals.delete(id); },
  setTimeout(f, ms) { const id = ++sandbox.__tid; sandbox.__timeouts.set(id, { f, ms }); return id; }, clearTimeout(id) { sandbox.__timeouts.delete(id); },
  confirm: m => { sandbox.__confirmText = m; return sandbox.__confirmAnswer !== false; }, alert() {}, console, Blob: class { constructor(p) { this.parts = p; } },
  URL: { createObjectURL: b => { sandbox.__blobs = (sandbox.__blobs || 0) + 1; return 'blob:test'; }, revokeObjectURL() {} }, location: { href: '' },
  fetch: async (url, opts) => {
    // The ticks held by the organizer (photo review): every request recorded, answered by the check's own function.
    if (/\/api\/ticks(\/\d+)?$/.test(url)) {
      const call = { url: url.replace(/^.*?(\/api\/ticks)/, '$1'), method: (opts && opts.method) || 'GET', body: opts && opts.body ? JSON.parse(opts.body) : null };
      (sandbox.__tickCalls = sandbox.__tickCalls || []).push(call);
      const b = sandbox.__ticksReply ? sandbox.__ticksReply(call) : {};
      // A check can answer as the organizer refusing the request (a status), or as one that does not answer.
      if (b && b.__network) throw new TypeError('Failed to fetch');
      if (b && b.__status) return { ok: false, status: b.__status, json: async () => ({ error: b.error }), text: async () => '' };
      return { ok: true, status: 200, json: async () => b, text: async () => JSON.stringify(b) };
    }
    const route = url.replace(/^.*?(\/api\/[\w-]+)$/, '$1');
    let body = {};
    if (route === '/api/scan' && sandbox.__fatal) return { ok: false, status: 400, json: async () => ({ Error: 'The organizer stopped before scanning: line 2, position 25: a stray comma', Fatal: true }) };
    if (route === '/api/state') body = state;
    else if (route === '/api/export-selection') { const p = JSON.parse(opts.body); body = { Path: 'Reports\\x.csv', Name: 'x.csv', Count: p.groups.length }; sandbox.__exported = p; }
    else if (route === '/api/save-scan') { sandbox.__saved = (sandbox.__saved || 0) + 1; body = { Path: 'C:\\org\\Reports\\Baselines\\Scan-20261220-2332', Files: 12, Bytes: 15728640 }; }
    else if (route === '/api/open-folder') { sandbox.__opened = JSON.parse(opts.body).path; body = { ok: true, Path: sandbox.__opened }; }
    else if (route === '/api/browse') {
      // Every request is recorded; the drives view ("view": "drives") has the drives only, no folder open.
      const b = JSON.parse(opts.body); (sandbox.__browsed = sandbox.__browsed || []).push(b);
      const listing = p => sandbox.__browse ? sandbox.__browse(p) : { CurrentPath: p || 'C:\\', Parent: null, CanChoose: true, ListingError: null,
        Drives: [{ Root: 'C:\\', Label: '', Free: 1073741824, CanScan: !!sandbox.__cCanScan, HoldsWindows: true }, { Root: 'D:\\', Label: 'Data', Free: 1073741824, CanScan: true, HoldsWindows: false }],
        Folders: [{ Name: 'Users', Path: 'C:\\Users' }, { Name: 'Photos', Path: 'C:\\Photos' }] };
      body = b.view === 'drives' ? Object.assign(listing('C:\\'), { CurrentPath: '', Parent: null, CanChoose: false, AtDrives: true, InstallRoot: false, Folders: [] }) : listing(b.path);
    }
    else if (route === '/api/validate') { const p = JSON.parse(opts.body); (sandbox.__validated = sandbox.__validated || []).push(p); body = { Results: p.paths.map(x => ({ Input: x, Path: x, Error: null, HoldsWindows: /^C:\\$/.test(x) })) }; }
    else if (route === '/api/keep-in-place') { const p = JSON.parse(opts.body); sandbox.__keepBase = p.base; sandbox.__keepExcept = p.except; sandbox.__keepBaseExcept = p.baseExcept; if (sandbox.__keepStale || (sandbox.__serverKeep && JSON.stringify(p.base) !== JSON.stringify(sandbox.__serverKeep))) return { ok: false, status: 400, json: async () => ({ Error: 'The list changed since this page loaded. Reload the page.' }) }; sandbox.__keepPosted = p.folders; body = Object.assign({}, sandbox.__t.getState(), { KeepInPlace: p.folders, KeepExcept: p.except || [] }); }
    else if (route === '/api/live-dups') body = sandbox.__live;
    else if (route === '/api/scan') { sandbox.__scanPayload = JSON.parse(opts.body); body = sandbox.__t.getState(); }
    // "Got it" under the OneDrive warning: the organizer remembers it for this run and answers with the state.
    else if (route === '/api/onedrive-ack') { if (sandbox.__oneDriveAckFail) throw new TypeError('Failed to fetch'); sandbox.__oneDriveAcks = (sandbox.__oneDriveAcks || 0) + 1; body = sandbox.__t.getState(); body.AppOneDriveSeen = true; }
    else if (route === '/api/list' && sandbox.__listReply) body = sandbox.__listReply;
    else if (route === '/api/list') body = { Dirs: [], Files: Array.from({ length: 1234 }, (_, i) => ({ Name: 'f' + i, Path: 'Z:\\f' + i, Size: 1, Category: 'Other' })) };
    else if (route === '/api/ping') { if (sandbox.__pingFail) throw new TypeError('Failed to fetch'); sandbox.__pings = (sandbox.__pings || 0) + 1; body = { ok: true, PreventSleep: sandbox.__pingSleep || null, TestingWorth: sandbox.__pingWorth, TicksSeq: sandbox.__pingTicks }; }
    else if (route === '/api/prevent-sleep') { const p = JSON.parse(opts.body); sandbox.__sleepPosted = p; body = { On: !!p.on, Active: !!p.on, Work: 'scan', Paused: false, OnContinue: false, Auto: true, Available: true }; }
    else if (route === '/api/apply-status') body = sandbox.__applyStatus || null;
    // "Forget this move": the organizer drops the record and answers with the state, without the note.
    else if (route === '/api/forget-move') { sandbox.__forgot = (sandbox.__forgot || 0) + 1; body = sandbox.__t.getState(); body.MoveNote = null; body.MoveNoteScanId = null; body.MoveKeptDrives = []; }
    else if (route === '/api/removal-check') { const p = JSON.parse(opts.body); (sandbox.__removalChecks = sandbox.__removalChecks || []).push(p);
      body = sandbox.__offerFor ? sandbox.__offerFor(p) : { Available: false, Reasons: ['No verified copy of the testing data was saved.'], Folder: 'C:\\org', Unknown: [], NeedsNoData: true, Real: 'C:\\org' }; }
    else if (route === '/api/quit') {
      const p = opts && opts.body ? JSON.parse(opts.body) : {}; sandbox.__quitPayload = p;
      // The organizer refuses Quit with the removal (409) when it cannot start the remover: it stays open.
      if (sandbox.__quitError) return { ok: false, status: 409, json: async () => ({ Error: sandbox.__quitError }), text: async () => '' };
      sandbox.__quit = (sandbox.__quit || 0) + 1; body = { ok: true, Removing: !!p.remove };
    }
    return { ok: true, status: 200, json: async () => body, text: async () => JSON.stringify(body) };
  }
};
sandbox.globalThis = sandbox;
const vm = require('vm');
vm.createContext(sandbox);
vm.runInContext(js, sandbox);
const t = sandbox.__t;
const ok = (name, cond, detail) => console.log((cond ? 'PASS  ' : 'FAIL  ') + name + (detail ? '  ' + detail : ''));
setTimeout(async () => {
  try {
    t.setView('dups');
    t.renderDups();
    const content = byId.content;
    const rows = content.querySelectorAll('tr');
    const groupRows = rows.filter(r => r.className.includes('group-row'));
    const childRows = rows.filter(r => r.className.includes('child-row'));
    const tops = state.Duplicates.filter(g => !g.ParentId).length, kids = state.Duplicates.filter(g => g.ParentId).length;
    ok('duplicates view renders a title row per row, children under their parent', groupRows.length === tops + kids && childRows.length === kids, `title rows=${groupRows.length} (top ${tops} + under ${kids}), child rows=${childRows.length}`);
    const text = content.textContent;
    ok('badges, coverage, freed and keeper reason shown', /A INSIDE B/.test(text) && /A in B 100% · B in A 66%/.test(text) && /frees /.test(text) && /keep “/.test(text), '');
    ok('file rows say "1 of N files in <folder>, folder X% duplicated"', /1 of 5 files in “Folder [AB]”, folder 20% duplicated/.test(text), (text.match(/1 of \d+ files in “[^”]+”, folder \d+% duplicated/) || [''])[0]);
    ok('pair row title and A/B markers', /share 1 duplicate file/.test(text), '');
    ok('OVERLAP and TIE rows have the only-in-A / only-in-B expander', /only in A \/ only in B/.test(text), '');
    // Filters
    const selects = content.querySelectorAll('select');
    ok('relation and drive filters present', selects.length >= 3, `${selects.length} selects; relation options: ${selects[1] ? selects[1].children.map(o => o.attrs.value || o.value).join(',') : ''}`);
    t.setFilters('ALIAS', 'All'); t.renderDups();
    const aliasTitles = content.querySelectorAll('tr').filter(r => r.className.includes('group-row')).length;
    ok('relation filter ALIAS shows only the alias row', aliasTitles === 1, `${aliasTitles} row(s)`);
    t.setFilters('All', 'Y:'); t.renderDups();
    const yTitles = content.querySelectorAll('tr').filter(r => r.className.includes('group-row')).length;
    ok('drive filter Y: shows only rows with a copy on Y:', yTitles === 1, `${yTitles} row(s)`);
    t.setFilters('All', 'All'); t.renderDups();
    // Tick one copy of a tier A row and one of a tier B row: per-tier summary.
    const st = t.getState();
    const a = st.Duplicates.find(g => g.Members.some(m => m.Tier === 'A' && m.Delete));
    const b = st.Duplicates.find(g => g.Members.some(m => m.Tier === 'B' && m.Delete));
    content.querySelectorAll('button').find(x => x.textContent === 'Untick all').click();
    const boxes = content.querySelectorAll('input');
    const findBox = m => boxes.find(x => x.attrs['aria-label'] === 'Remove ' + m.Name && x.parent && x.parent.parent && x.parent.parent.textContent.includes(m.Location));
    for (const g of [a, b]) { const m = g.Members.find(x => x.Delete); const cb = findBox(m); cb.checked = true; cb.dispatch('change'); }
    const ts = byId.tierSummary.textContent;
    ok('selected bytes per tier', /A \(sure\) [\d.]+ KB/.test(ts) && /B \(tie\) [\d.]+ KB/.test(ts) && /R \(review\) 0 B/.test(ts), ts);
    // Tier filter: a dropdown under the toolbars; choosing a tier shows only its rows and says what it means.
    const all = content.querySelectorAll('select');
    const tierSel = all.find(x => x.attrs['aria-label'] === 'Filter by tier');
    const unitSel = all.find(x => x.attrs['aria-label'] === 'Filter by games and programs');
    const labels = tierSel ? tierSel.children.map(o => o.textContent) : [];
    ok('tier and games filters present, on a row of their own after the other toolbars', !!tierSel && !!unitSel && tierSel.children.map(o => o.attrs.value || o.value).join(',') === 'All,A,B,R' && tierSel.parent.parent === unitSel.parent.parent && all.indexOf(tierSel) > all.findIndex(x => x.attrs['aria-label'] === 'Filter by drive'), labels.join(' | '));
    ok('tier choices are a word or two, without the letters A, B, R', labels.join('|') === 'All|Sure|Tie|Review' && labels.every(l => l.split(' ').length <= 2 && !/\b[ABR]\b/.test(l)), labels.join(' | '));
    // Every filter has an eyebrow: its name and a few words on what it does, above it.
    const brows = all.map(s => { const f = s.parent; const e = f && f.className === 'field' ? f.children.find(c => c.className === 'eyebrow') : null; return e ? e.textContent : '(none)'; });
    ok('an eyebrow above every dropdown', brows.join(' / ') === 'Category · what kind of files / Match · how the copies match / Drive · rows with a copy on it / Tier · how sure the removal is / Games and programs · rows that have them or not', brows.join(' / '));
    ok('the toolbars line the eyebrowed dropdowns up with their buttons', all.every(s => /^toolbar fields( bubble)?$/.test(s.parent.parent.className)), '');
    // Tier column: right after Remove, the word for each copy that can go, a dash for the rest; sortable.
    const heads = content.querySelectorAll('th').map(x => x.textContent.replace(/[▲▼ ]+$/, ''));
    ok('Tier is a column of its own, after Remove', heads.slice(0, 3).join(',') === 'Remove,Tier,Name' && heads.length === 7, heads.join(','));
    const memberRows = content.querySelectorAll('tr').filter(r => !r.className.includes('group-row') && r.children.length === 7 && r.children[0].tagName === 'TD');
    const tierWords = memberRows.map(r => r.children[1].textContent);
    const wantWords = st.Duplicates.flatMap(g => g.Members.map(m => m.Locked || ['container', 'pairA', 'pairB'].includes(m.Role) ? '—' : ({ A: 'Sure', B: 'Tie', R: 'Review' })[m.Tier || 'A']));
    ok('each copy shows its tier as a word, a dash when it cannot be removed', tierWords.length === wantWords.length && [...new Set(tierWords)].sort().join(',') === [...new Set(wantWords)].sort().join(',') && !content.textContent.includes('tier A'), `${tierWords.length} rows: ${[...new Set(tierWords)].join(',')}`);
    ok('group title rows span all 7 columns', content.querySelectorAll('tr').filter(r => r.className.includes('group-row')).every(r => r.children[0].attrs.colspan === '7'), '');
    content.querySelectorAll('th').find(x => x.textContent.startsWith('Tier')).click();
    const firstTiers = content.querySelectorAll('tr').filter(r => r.className.includes('group-row') && !r.className.includes('child-row')).map(r => { let n = r.parent.children.indexOf(r) + 1; const words = []; while (r.parent.children[n] && !r.parent.children[n].className.includes('group-row')) { const c = r.parent.children[n].children[1]; if (c && c.textContent !== '—') words.push(c.textContent); n++; } return words.length ? Math.min(...words.map(w => ({ Sure: 1, Tie: 2, Review: 3 })[w] || 9)) : 9; });
    ok('sorting by Tier puts Sure first, then Tie, then Review', firstTiers.every((v, i) => i === 0 || firstTiers[i - 1] <= v), firstTiers.join(','));
    content.querySelectorAll('th').find(x => x.textContent.startsWith('Tier')).click();
    content.querySelectorAll('th').find(x => x.textContent.startsWith('Size')).click();
    const helpBox = () => content.querySelectorAll('div').find(x => x.attrs.id === 'tierHelp');
    const help = () => { const el = helpBox(); const on = el ? el.children.filter(c => c.className === 'on') : []; return on.length === 1 ? on[0].textContent : '(' + on.length + ' explanations shown)'; };
    const helpKept = () => { const el = helpBox(); return !!el && el.children.length === 4 && el.children.every(c => c.textContent.length > 20); };
    ok('with all rows: a short hint, every explanation kept in the same box', /^Choose Sure, Tie or Review/.test(help()) && helpKept(), help());
    const pageText = fs.readFileSync(process.env.PAGE_FILE, 'utf8');
    ok('explanations share one place, only the chosen one visible (no shift)', /\.tier-help\{display:grid;[^}]*\}\.tier-help>div\{grid-area:1\/1;visibility:hidden\}\.tier-help>div\.on\{visibility:visible\}/.test(pageText), '');
    const titlesNow = () => content.querySelectorAll('tr').filter(r => r.className.includes('group-row') && !r.className.includes('child-row')).length;
    const kidsOf = id => st.Duplicates.filter(g => g.ParentId === id);
    const hasTier = (g, tier) => g.Members.some(m => !m.Locked && !['container', 'pairA', 'pairB'].includes(m.Role) && m.Tier === tier);
    for (const tier of ['A', 'B', 'R']) {
      const sel = content.querySelectorAll('select').find(x => x.attrs['aria-label'] === 'Filter by tier');
      sel.value = tier; sel.dispatch('change');
      const want = st.Duplicates.filter(g => !g.ParentId && (hasTier(g, tier) || kidsOf(g.Id).some(c => hasTier(c, tier)))).length;
      const words = { A: /^Sure: an exact duplicate.*Tier A in the CSV/, B: /^Tie: .*either one can stay.*Tier B in the CSV/, R: /^Review: never ticked for you.*Tier R in the CSV/ }[tier];
      ok(`tier ${tier}: only its rows, and its meaning under the filter`, titlesNow() === want && words.test(help()) && helpKept(), `${titlesNow()} of ${want} rows; ${help().slice(0, 70)}`);
    }
    // What the totals count: under a chosen tier's text only, not under All, and not in a row's tooltip.
    const totals = t.ev('TIER_TOTALS'), helpEl = helpBox();
    const tierText = v => { const c = helpEl ? helpEl.children.find(x => x.attrs['data-tier'] === v) : null; return c ? c.textContent : ''; };
    ok('tier help: a chosen tier says that the totals count every ticked copy in the rows shown; All does not', /count every ticked copy in the rows shown, of any tier\.$/.test(totals) && ['A', 'B', 'R'].every(v => tierText(v).endsWith(' ' + totals)) && !tierText('All').includes(totals) && !t.ev('TIER_HELP.A').includes(totals), tierText('A').slice(-90));
    ok('tier Review names its two other cases', /personal papers \(passport, taxes…\); also a copy in a folder you keep in place, and a copy whose kept copy is in OneDrive or another synced folder\. Tier R in the CSV/.test(t.ev('TIER_HELP.R')), t.ev('TIER_HELP.R').slice(150, 330));
    const driveFilter = content.querySelectorAll('select').find(x => x.attrs['aria-label'] === 'Filter by drive');
    ok('drive filter: its tooltip says the ticked copy can be on another drive', !!driveFilter && driveFilter.attrs.title === 'Rows with a copy on this drive. The copy ticked for removal in such a row can be on another drive.', driveFilter ? String(driveFilter.attrs.title) : 'no select');
    // Games and programs: badge on the row, filter, and the list of what was found.
    t.setTierUnit('All', 'All');
    const gameGroup = st.Duplicates.find(g => !g.ParentId && g.Kind === 'folders');
    gameGroup.Members[0].Unit = 'Game'; gameGroup.Members[0].UnitPath = gameGroup.Members[0].Path;
    gameGroup.Members[1].Unit = 'Game'; gameGroup.Members[1].UnitPath = gameGroup.Members[1].Path;
    st.Units = [{ Path: 'Y:\\Games\\Dragon Age Origins', Name: 'Dragon Age Origins', Kind: 'Game', Reason: 'game (has bin_ship\\DAOrigins.exe)', Size: 4096, Files: 3 }]; st.UnitCount = 1;
    t.setTierUnit('All', 'with'); t.renderDups();
    ok('games filter: only rows with a game or program, with the whole-game badge', titlesNow() === 1 && /🎮 whole game/.test(content.textContent), `${titlesNow()} row(s)`);
    t.setTierUnit('All', 'without'); t.renderDups();
    const allTops = st.Duplicates.filter(g => !g.ParentId).length;
    ok('games filter: rows without games or programs', titlesNow() === allTops - 1, `${titlesNow()} of ${allTops - 1}`);
    t.setTierUnit('All', 'All'); t.renderDups();
    ok('games and programs found are listed under the duplicates', /🎮 Games and programs found \(1\)/.test(content.textContent) && /Y:\\Games\\Dragon Age Origins/.test(content.textContent), '');
    // Matches between different games: a section of their own under the table, filled when opened.
    ok('no section while no row is between games', !content.querySelectorAll('details').some(x => x.attrs.id === 'betweenList'), '');
    const betweenGroup = st.Duplicates.find(g => !g.ParentId && g.Kind === 'contained' && g.Relation !== 'OVERLAP' && g !== a && g !== b && !kidsOf(g.Id).length);
    betweenGroup.Between = true; st.DupSummary.Between = 1;
    for (const m of betweenGroup.Members) { m.Locked = true; m.Delete = false; m.Unit = 'Game'; m.UnitPath = 'Y:\\Games\\' + (m.Role === 'container' ? 'Black Mesa' : 'Half-Life'); }
    t.renderDups();
    const sectionOf = () => content.querySelectorAll('details').find(x => x.attrs.id === 'betweenList');
    let sec = sectionOf();
    const mainTitles = content.querySelectorAll('tr').filter(r => r.className.includes('group-row') && !r.className.includes('child-row') && !(sec && sec.querySelectorAll('tr').includes(r))).length;
    ok('a row between two games leaves the main list for its own section, closed', !!sec && mainTitles === allTops - 1 && /🔗 Matches between different games, programs, projects, photo sets and music albums \(1\)/.test(sec.textContent) && !sec.querySelectorAll('tr').length && content.children.indexOf(sec) > content.children.findIndex(x => x.className === 'table-wrap'), `${mainTitles} of ${allTops - 1} main rows`);
    sec.open = true; sec.dispatch('toggle');
    const secRows = sec.querySelectorAll('tr').filter(r => r.className.includes('group-row'));
    ok('opened: its row, each copy saying which game it is in, nothing to tick', secRows.length === 1 && /in game “Half-Life”/.test(sec.textContent) && /in game “Black Mesa”/.test(sec.textContent) && !sec.querySelectorAll('input').length, `${secRows.length} row(s)`);
    t.renderDups(); sec = sectionOf();
    ok('stays open when the list is drawn again', sec.attrs.open === '' && sec.querySelectorAll('tr').some(r => r.className.includes('group-row')), '');
    // Header time stamp, settings banner and the stop box (added with the review fixes).
    const s = t.getState();
    Object.assign(s, { Scanned: true, ScanFinished: '2026-12-20 23:32', Progress: null, Version: '2.0-beta.99' });
    t.renderHeader();
    ok('header shows when the scan finished', !byId.scanStamp.hidden && byId.scanStamp.textContent === 'Scan finished on December 20, 2026 at 23:32', byId.scanStamp.textContent);
    ok('tab title carries the short time', document.title === 'File Organizer · Dec 20, 23:32', document.title);
    ok('header: the name File Organizer, then the version from the organizer', /<h1>📂 File Organizer<\/h1><span id="appVersion"/.test(pageFileText) && byId.appVersion.textContent === '2.0-beta.99' && !/Local File Organizer/.test(pageFileText), byId.appVersion.textContent);
    Object.assign(s, { Scanned: false, ScanFinished: null }); t.renderHeader();
    ok('no time stamp before a scan', byId.scanStamp.hidden && document.title === 'File Organizer', document.title);
    Object.assign(s, { Scanned: true, ScanFinished: '2026-12-20 23:32' });
    Object.assign(s, { SettingsWarning: [{ Name: 'MaxDifferingFileShown', Closest: 'MaxDifferingFilesShown' }], SettingsAcknowledged: false });
    t.renderSettingsBanner();
    const banner = byId.settingsBanner;
    ok('unknown settings banner with an Acknowledge button', !banner.hidden && /Did you mean 'MaxDifferingFilesShown'\?/.test(banner.textContent) && banner.querySelectorAll('button').some(b => b.textContent === 'Acknowledge'), banner.textContent.slice(0, 120));
    s.SettingsAcknowledged = true; t.renderSettingsBanner();
    ok('after acknowledging: a short note, no button', !banner.hidden && !banner.querySelectorAll('button').length && /acknowledged/.test(banner.textContent), banner.textContent);
    sandbox.__fatal = true;
    let thrown = '';
    try { await t.api('/api/scan', 'POST', { paths: [] }); } catch (e) { thrown = e.message; }
    ok('a broken settings file shows the stop box', thrown.includes('stray comma') && !byId.fatalBox.hidden && /has stopped/.test(byId.fatalBox.textContent), byId.fatalBox.textContent.slice(0, 140));
    ok('the stop box names the file to start the organizer with', /start the organizer again \(Start File Organizer\.bat\)\.$/.test(byId.fatalBox.textContent), byId.fatalBox.textContent.slice(-80));
    sandbox.__fatal = false;
    // Export: saved by the organizer in Reports only; the page makes no download, says where the file is and offers Open folder.
    sandbox.__blobs = 0; sandbox.__opened = undefined; const bodyBefore = document.body.children.length;
    await t.exportSelected();
    const exportBtns = byId.notice.querySelectorAll('button');
    ok('export makes no browser download', sandbox.__blobs === 0 && document.body.children.length === bodyBefore, 'blobs ' + sandbox.__blobs);
    ok('export says where the CSV is, with an Open folder button', !byId.notice.hidden && byId.notice.textContent.startsWith('Exported 2 rows to Reports\\x.csv') && exportBtns.length === 1 && exportBtns[0].textContent === '📂 Open folder', byId.notice.textContent);
    if (exportBtns[0]) await Promise.all((exportBtns[0].listeners.click || []).map(f => f({ target: exportBtns[0] })));
    ok('its Open folder opens the Reports folder', sandbox.__opened === '', JSON.stringify(sandbox.__opened));
    t.ev("notify('plain', 'info')");
    ok('a notice without a button stays as it was', byId.notice.textContent === 'plain' && !byId.notice.querySelectorAll('button').length, byId.notice.textContent);
    // Save scan and Open folder: a row of their own under Scan report and Rescan, which stay as they were.
    Object.assign(s, { ScanReportPath: 'C:\\org\\Reports\\Scan-Report-20261220-2332.html', ReportFolder: 'C:\\org\\Reports', SavedScanPath: null });
    t.renderNav();
    const nav = byId.nav, rowsOf = () => nav.children.filter(c => /nav-actions/.test(c.className));
    const btnText = r => r.querySelectorAll('button').map(b => b.textContent).join(' | ');
    ok('Save scan and Open folder sit under Scan report and Rescan', rowsOf().length >= 2 && btnText(rowsOf()[0]) === '📄 Scan report | ↻ Rescan' && rowsOf()[0].className === 'nav-actions' && btnText(rowsOf()[1]) === '💾 Save scan | 📂 Open folder' && nav.children.indexOf(rowsOf()[1]) === nav.children.indexOf(rowsOf()[0]) + 1, rowsOf().map(btnText).join(' / '));
    const note = () => nav.children.find(c => c.attrs.id === 'savedScanNote');
    ok('before saving: where the report is, in plain text', !!note() && note().textContent === 'Report: C:\\org\\Reports\\Scan-Report-20261220-2332.html', note() && note().textContent);
    s.ScanReportPath = null; t.renderNav();
    const offBefore = rowsOf()[1].querySelectorAll('button')[0].disabled === true;
    s.ScanReportPath = 'C:\\org\\Reports\\Scan-Report-20261220-2332.html'; t.renderNav();
    ok('Save scan is off until a scan report exists', offBefore && rowsOf()[1].querySelectorAll('button')[0].disabled === false, '');
    const saveBtn = rowsOf()[1].querySelectorAll('button')[0];
    await Promise.all((saveBtn.listeners.click || []).map(f => f({ target: saveBtn, currentTarget: saveBtn })));
    ok('Save scan asks the organizer, then says where the copy is', sandbox.__saved === 1 && note().textContent === 'Saved in C:\\org\\Reports\\Baselines\\Scan-20261220-2332' && /Saved 12 files \(15\.0 MB\) in C:\\org/.test(byId.notice.textContent), note().textContent + ' · ' + byId.notice.textContent);
    const openBtn = rowsOf()[1].querySelectorAll('button')[1];
    await Promise.all((openBtn.listeners.click || []).map(f => f({ target: openBtn })));
    ok('Open folder opens the saved copy', sandbox.__opened === 'C:\\org\\Reports\\Baselines\\Scan-20261220-2332', String(sandbox.__opened));
    ok('export selected sends the ticked rows', sandbox.__exported && sandbox.__exported.groups.length === 2, JSON.stringify(sandbox.__exported).slice(0, 160));
    {
    // ---------- Paging (step 3): pages of top-level rows, ticks kept over every page, other long lists paged too ----------
    ok('paging: no page controls while everything fits on one page', (t.setView('dups'), t.renderDups(), !content.querySelectorAll('.pager').length), '');
    const big = JSON.parse(fs.readFileSync(path.join(dir, 'fixture-state.json'), 'utf8'));
    {
      const base = big.Duplicates.slice(), out = [];
      for (let k = 0; k < 13; k++) for (const g of base) {
        const c = JSON.parse(JSON.stringify(g));
        c.Id = g.Id + '-p' + k; if (g.ParentId) c.ParentId = g.ParentId + '-p' + k;
        c.Size = Number(g.Size || 0) * (k + 1) + k;
        for (const m of c.Members) { m.Path = m.Path + '~' + k; m.Size = Number(m.Size || 0) * (k + 1); }
        // Clones 10 to 12 sit between different games: their own section, nothing to tick.
        if (k >= 10) { c.Between = true; for (const m of c.Members) { m.Locked = true; m.Delete = false; m.Unit = 'Game'; m.UnitPath = 'Y:\\Games\\G' + k + (m.Role || ''); } }
        out.push(c);
      }
      big.Duplicates = out; big.ScanId = 'paging-check'; big.Scanned = true; big.Progress = null; big.Apply = null;
      big.DupSummary = Object.assign({}, big.DupSummary, { Between: 30 });
      big.EmptyFolders = Array.from({ length: 450 }, (_, i) => ({ Path: 'Y:\\empty\\e' + i }));
      big.DotItems = Array.from({ length: 120 }, (_, i) => ({ Name: '.d' + i, Path: 'Y:\\x\\.d' + i, Location: 'Y:\\x', IsFolder: i < 40, Size: i }));
      big.DotSummary = { Total: 120, Folders: 40, Files: 80, Shown: 120 };
      big.Items = big.Items.concat(Array.from({ length: 80 }, (_, i) => ({ Id: 'it' + i, Name: 'item' + i, Path: 'Y:\\o\\item' + i, Location: 'Y:\\o', IsDirectory: false, Size: i, FileCount: 1, Modified: '2026-12-01',
        Category: 'Other', AutoCategory: 'Other', Overridden: false, Score: 1, Sure: true, Reasons: [], Choices: [], UserSkipped: false, Status: 'sorted', Reason: '', Target: null })));
    }
    sandbox.__big = big;
    // Start from no sort, no filter and the section closed (the tests above leave them set).
    t.ev('dupSort.key = null; dupSort.desc = false; dupFilter = "All"; dupRelation = "All"; dupDrive = "All"; dupTier = "All"; dupUnit = "All"; betweenOpen = false');
    t.ev('state = globalThis.__big; view = null; render()');
    const pagers = () => content.querySelectorAll('.pager').filter(p => !content.querySelectorAll('details').some(d => d.querySelectorAll('.pager').includes(p)));
    const pagerText = () => (pagers()[0] || { textContent: '' }).textContent;
    const btnIn = (bar, text) => bar.querySelectorAll('button').find(b => b.textContent === text);
    const mainTitles = () => content.querySelectorAll('tr').filter(r => r.className.includes('group-row') && !r.className.includes('child-row') && !content.querySelectorAll('details').some(d => d.querySelectorAll('tr').includes(r)));
    const allTitles = () => content.querySelectorAll('tr').filter(r => r.className.includes('group-row') && !content.querySelectorAll('details').some(d => d.querySelectorAll('tr').includes(r)));
    const pageIds = () => t.ev('[...(dupPageIds || [])]');
    const mainTops = big.Duplicates.filter(g => !g.ParentId && !g.Between);
    const kidsOfBig = id => big.Duplicates.filter(g => g.ParentId === id);
    ok('paging: 50 top-level rows a page, controls above and under the table', mainTitles().length === 50 && pagers().length === 2 && /1–50 of 100 rows/.test(pagerText()) &&
      content.children.indexOf(pagers()[0]) > content.children.findIndex(x => x.attrs && x.attrs.id === 'tierHelp') && content.children.indexOf(pagers()[0]) < content.children.findIndex(x => x.className === 'table-wrap') &&
      content.children.indexOf(pagers()[1]) === content.children.findIndex(x => x.className === 'table-wrap') + 1, `${mainTitles().length} rows; ${pagerText().slice(0, 80)}`);
    const firstPage = mainTops.slice(0, 50);
    const wantRows = firstPage.reduce((a, g) => a + 1 + Math.min(20, kidsOfBig(g.Id).length), 0);
    ok('paging: rows under a pair stay on the page of their parent', allTitles().length === wantRows && pageIds().filter(id => big.Duplicates.find(g => g.Id === id).ParentId).every(id => firstPage.some(g => g.Id === big.Duplicates.find(x => x.Id === id).ParentId)), `${allTitles().length} of ${wantRows} title rows`);
    ok('paging: rows per page offered as 25, 50, 100, 200 (50 chosen)', ['25', '50', '100', '200'].every(n => btnIn(pagers()[0], n)) && btnIn(pagers()[0], '50').attrs['aria-pressed'] === 'true', '');
    ok('paging: the note says the buttons and totals cover every page', /count only the ticked copies in the rows the filters show/.test(byId.dupPageNote.textContent) && /Tick all and Untick all act on the same rows/.test(byId.dupPageNote.textContent), byId.dupPageNote.textContent.slice(0, 90));
    // Ticks over pages.
    content.querySelectorAll('button').find(x => x.textContent === 'Untick all').click();
    const tickFirst = () => { const cb = content.querySelectorAll('input').find(x => x.attrs.type === 'checkbox' && !x.checked && x.attrs['aria-label'] && x.attrs['aria-label'].startsWith('Remove ')); cb.checked = true; cb.dispatch('change'); return cb.attrs['aria-label']; };
    const tickedNow = () => t.ev('selectedDups().reduce((a, s) => a + s.members.length, 0)');
    tickFirst();
    btnIn(pagers()[0], 'Next ›').click();
    const onTwo = /51–100 of 100 rows/.test(pagerText()) && mainTitles().length === 50 && btnIn(pagers()[0], 'Next ›').disabled;
    tickFirst();
    ok('paging: Next shows rows 51–100; ticks from page 1 are kept', onTwo && tickedNow() === 2 && /^2 selected/.test(byId.dupSummary.textContent) && /2 ticked, 1 of them on this page/.test(byId.dupPageNote.textContent), byId.dupSummary.textContent + ' · ' + byId.dupPageNote.textContent.slice(-40));
    btnIn(pagers()[1], '1').click();
    const backOne = /1–50 of 100 rows/.test(pagerText()) && content.querySelectorAll('input').filter(x => x.checked && x.attrs['aria-label'] && x.attrs['aria-label'].startsWith('Remove ')).length === 1;
    sandbox.__exported = null; await t.exportSelected();
    ok('paging: back on page 1 its tick is shown; Export sends the ticks of both pages', backOne && sandbox.__exported && sandbox.__exported.groups.length === 2, '');
    btnIn(pagers()[0], 'Next ›').click();
    content.querySelectorAll('button').find(x => x.textContent === 'Untick all').click();
    const afterUntick = tickedNow();
    content.querySelectorAll('button').find(x => x.textContent === 'Tick all').click();
    const suggested = big.Duplicates.reduce((a, g) => a + g.Members.filter(m => m.Delete && !m.Locked).length, 0);
    ok('paging: Untick all and Tick suggested act on every page and keep the page shown', afterUntick === 0 && tickedNow() === suggested && /51–100 of 100 rows/.test(pagerText()), `after untick ${afterUntick}; ticked ${tickedNow()} of ${suggested} suggested`);
    // Filters and sorting apply to every row first, then the page is cut; a filter goes back to page 1.
    const tierBox = () => content.querySelectorAll('select').find(x => x.attrs['aria-label'] === 'Filter by tier');
    tierBox().value = 'A'; tierBox().dispatch('change');
    const wantA = mainTops.filter(g => g.Members.some(m => !m.Locked && !['container', 'pairA', 'pairB'].includes(m.Role) && (m.Tier || 'A') === 'A') || kidsOfBig(g.Id).some(c => c.Members.some(m => !m.Locked && !['container', 'pairA', 'pairB'].includes(m.Role) && (m.Tier || 'A') === 'A'))).length;
    ok('paging: a filter change goes back to page 1, counted over all rows', t.ev('listPages.get("dups")') === 0 && (wantA > 25 ? new RegExp('1–' + Math.min(50, wantA) + ' of ' + wantA + ' rows').test(pagerText()) : !pagers().length) && mainTitles().length === Math.min(50, wantA), `${mainTitles().length} rows of ${wantA}; ${pagerText().slice(0, 60)}`);
    tierBox().value = 'All'; tierBox().dispatch('change');
    btnIn(pagers()[0], 'Next ›').click();
    content.querySelectorAll('th').find(x => x.textContent.startsWith('Size')).click();
    const onIds = pageIds(), on = mainTops.filter(g => onIds.includes(g.Id)), off = mainTops.filter(g => !onIds.includes(g.Id));
    ok('paging: sorting orders all rows, then page 1 holds the 50 biggest', t.ev('listPages.get("dups")') === 0 && on.length === 50 && Math.min(...on.map(g => g.Size)) >= Math.max(...off.map(g => g.Size)), `smallest on page 1: ${Math.min(...on.map(g => g.Size))}, biggest after: ${Math.max(...off.map(g => g.Size))}`);
    btnIn(pagers()[0], 'Next ›').click();
    btnIn(pagers()[0], '25').click();
    const at25 = pagerText();
    btnIn(pagers()[0], '50').click();
    ok('paging: rows per page keeps the first row shown (51–75 at 25, back to 51–100 at 50)', /51–75 of 100 rows/.test(at25) && /51–100 of 100 rows/.test(pagerText()), at25.slice(0, 60));
    // Matches between games: its own pages, with the rows-per-page choice above.
    btnIn(pagers()[0], '25').click();
    const sec = () => content.querySelectorAll('details').find(x => x.attrs.id === 'betweenList');
    sec().open = true; sec().dispatch('toggle');
    const secTitles = () => sec().querySelectorAll('tr').filter(r => r.className.includes('group-row') && !r.className.includes('child-row')).length;
    const secPager = () => sec().querySelectorAll('.pager')[0];
    const first25 = secTitles();
    btnIn(secPager(), 'Next ›').click();
    ok('paging: matches between games come in pages too (25 + 5 rows)', first25 === 25 && secTitles() === 5 && /26–30 of 30 rows/.test(secPager().textContent) && sec().querySelectorAll('.pager').length === 2, `${first25} then ${secTitles()}`);
    btnIn(pagers()[0], '50').click();
    // Empty folders: 200 at a time; a page change redraws only the list.
    const empty = () => content.querySelectorAll('details').find(x => /Empty folders \(450\)/.test(x.textContent));
    const emptyList = () => empty().querySelectorAll('.modal-list')[0];
    const firstEmpty = emptyList().children.length, tableBefore = content.querySelectorAll('.table-wrap')[0];
    btnIn(empty().querySelectorAll('.pager')[0], 'Next ›').click();
    ok('paging: empty folders 200 at a time; Next redraws only that list', firstEmpty === 200 && emptyList().children.length === 200 && /201–400 of 450 empty folders/.test(empty().querySelectorAll('.pager')[0].textContent) && emptyList().children[0].textContent === 'Y:\\empty\\e200' && content.querySelectorAll('.table-wrap')[0] === tableBefore, `${firstEmpty} entries first`);
    // Names starting with a dot and a category view: pages of rows with the same controls.
    t.ev('view = "dots"; renderNav(); renderView()');
    const bodyRows = () => content.querySelectorAll('tbody')[0].children.length;
    const dots1 = bodyRows(); btnIn(pagers()[1], '3').click();
    ok('paging: names starting with a dot, 50 rows a page (third page 20)', dots1 === 50 && bodyRows() === 20 && /101–120 of 120 names/.test(pagerText()), `${dots1} then ${bodyRows()}`);
    t.ev('view = "cat:Other"; renderNav(); renderView()');
    const otherCount = big.Items.filter(i => i.Category === 'Other').length;
    ok('paging: a category view shows 50 items a page', bodyRows() === 50 && new RegExp('1–50 of ' + otherCount + ' items').test(pagerText()), `${bodyRows()} rows of ${otherCount}`);
    t.ev('view = "dups"; renderNav(); renderView()');
    ok('paging: each list keeps its own page when coming back', /51–100 of 100 rows/.test(pagerText()) && t.ev('listPages.get("dots")') === 2, pagerText().slice(0, 40));
    // A new scan starts every list on page 1 again.
    big.ScanId = 'paging-check-2'; t.ev('render()');
    ok('paging: a new scan starts every list again from page 1', t.ev('[...listPages.values()].every(p => p === 0)'), '');
    }
    {
    // ---------- Step 11: folders not to move ----------
    const settle = async () => { for (let k = 0; k < 6; k++) await new Promise(r => setTimeout(r, 0)); };
    const s11 = t.getState();
    Object.assign(s11, { KeepInPlace: [], KeepInPlaceError: null, KeepInPlacePath: 'C:\\org\\Data\\keep-in-place.json', DuplicatesOnly: false, Desktop: 'C:\\' });
    const boxOf = (host, i) => host.children[i].children[0];
    // Keep mode: C:\ can be ticked even where scan mode cannot, and becomes a "💽 C:\" chip; scan folders are not touched.
    sandbox.__cCanScan = false;
    t.ev('scanPaths = ["D:\\\\Games"]');
    t.ev('openBrowser({ kind: "keep" }, "C:\\\\")'); await settle();
    ok('keep mode: the browser says what it is for, multi-select', byId.browserTitle.textContent === 'Choose folders not to move' && !byId.addSelected.hidden && !byId.selPanel.hidden, byId.browserTitle.textContent);
    const cKeep = boxOf(byId.driveList, 0);
    ok('keep mode: the C:\\ box can be ticked even when scan mode cannot (CanScan false)', cKeep.attrs.type === 'checkbox' && cKeep.disabled === false, 'disabled=' + cKeep.disabled);
    const usersBox = boxOf(byId.folderList, 0);
    usersBox.checked = true; usersBox.dispatch('change');
    ok('keep mode: a folder under C:\\ can be ticked', usersBox.disabled === false && t.ev('browserSel.has("c:\\\\users")'), '');
    usersBox.checked = false; usersBox.dispatch('change');
    cKeep.checked = true; cKeep.dispatch('change');
    await t.ev('addSelected()'); await settle();
    const lastValidate = (sandbox.__validated || []).slice(-1)[0] || {};
    ok('keep mode: OK checks the ticked drive as a folder not to move and saves the list', lastValidate.purpose === 'keep' && JSON.stringify(sandbox.__keepPosted) === JSON.stringify(['C:\\']) && byId.folderModal.hidden === true, JSON.stringify(lastValidate) + ' ' + JSON.stringify(sandbox.__keepPosted));
    t.ev('renderSetup()');
    const chips = byId.keepSetup.querySelectorAll('.chip').map(c => c.children[0].textContent);
    ok('setup: the block under the scan list shows a "💽 C:\\" chip, a ✕ Clear button and the Choose button', chips.join('|') === '💽 C:\\' && /Folders not to move · still searched for duplicates/.test(byId.keepSetup.textContent) && byId.keepSetup.querySelectorAll('button').some(b => b.textContent === '✕ Clear' && !b.disabled) && byId.keepSetup.querySelectorAll('button').some(b => b.textContent === '📁 Choose folders not to move…'), chips.join('|'));
    ok('keep mode: picking C:\\ never adds it to the folders to scan', t.ev('JSON.stringify(scanPaths)') === JSON.stringify(['D:\\Games']), t.ev('JSON.stringify(scanPaths)'));
    // Scan mode stays as it was: C:\ only when CanScan.
    t.ev('openBrowser({ kind: "scan" }, "C:\\\\")'); await settle();
    const cScan = boxOf(byId.driveList, 0), dScan = boxOf(byId.driveList, 1);
    ok('scan mode: the C:\\ box is disabled when CanScan is false; other drives can be ticked; the list is the scan list', cScan.disabled === true && dScan.disabled === false && byId.browserTitle.textContent === 'Choose folders or drives to scan' && t.ev('browserSel.has("d:\\\\games") && !browserSel.has("c:\\\\")'), 'C disabled=' + cScan.disabled);
    sandbox.__cCanScan = true; t.ev('loadBrowser("C:\\\\")'); await settle();
    ok('scan mode: the C:\\ box can be ticked when CanScan is true', boxOf(byId.driveList, 0).disabled === false, '');
    byId.folderModal.hidden = true;
    // The × of a chip takes that folder out of the list.
    t.ev('renderSetup()');
    const x = byId.keepSetup.querySelectorAll('button').find(b => b.attrs['aria-label'] === 'Take out C:\\');
    await Promise.all((x.listeners.click || []).map(f => f({ target: x }))); await settle();
    ok('setup: × takes a folder off the list', JSON.stringify(sandbox.__keepPosted) === '[]', JSON.stringify(sandbox.__keepPosted));
    // A broken list file: a red box with its line and position, and Start scan is off.
    Object.assign(t.getState(), { KeepInPlace: ['C:\\'], KeepInPlaceError: 'The list of folders not to move (C:\\org\\Data\\keep-in-place.json) is not valid JSON at line 2, position 21: a stray comma before \']\'' });
    t.ev('renderKeepBox(); scanPaths = ["D:\\\\Games"]; renderSetup()');
    ok('a broken list file: red box with line and position, no scan starts from the page', !byId.keepBox.hidden && /<div id="keepBox" class="notice error" hidden><\/div>/.test(pageText) && /line 2, position 21/.test(byId.keepBox.textContent) && byId.startScan.disabled === true, byId.keepBox.textContent.slice(0, 90));
    Object.assign(t.getState(), { KeepInPlaceError: null }); t.ev('renderKeepBox()');
    ok('the red box goes when the file is fixed', byId.keepBox.hidden === true, '');
    // No "Only look for duplicates in this scan" any more (earlier versions offered it): a scan is sent with its
    // folders, the folders excluded from it and whether it continues, nothing else.
    sandbox.__scanPayload = null;
    await t.ev('startScan(["D:\\\\Games"])'); await settle();
    const scanPayload = sandbox.__scanPayload || {};
    ok('no duplicates-only box: the scan is sent with its folders, the excluded ones and whether it continues, nothing else', !byId.dupOnly && !/dupOnly|Only look for duplicates/.test(pageText) && JSON.stringify(scanPayload) === '{"paths":["D:\\\\Games"],"excluded":[],"resume":false}', JSON.stringify(sandbox.__scanPayload));
    {
    // ---------- S36: the folder tree of the scan chooser (excluded folders) ----------
    // A made-up tree: C:\ holds Windows, D:\Backup\PC is a copied Windows installation.
    const folders = { 'C:\\': ['Photos', 'Users'], 'C:\\Users': ['Me'], 'D:\\': ['Backup', 'Games', 'Photos', 'Steam'], 'D:\\Games': ['Saves', 'Witcher'], 'D:\\Games\\Saves': ['Old'], 'D:\\Backup': ['PC'], 'D:\\Backup\\PC': ['Users'] };
    sandbox.__browse = p => { const cur = p || 'C:\\'; const up = /^[A-Z]:\\$/.test(cur) ? null : cur.replace(/\\[^\\]+$/, '').replace(/^([A-Z]:)$/, '$1\\');
      return { CurrentPath: cur, Parent: up, CanChoose: true, ListingError: null, InstallRoot: cur === 'D:\\Backup\\PC',
        Drives: [{ Root: 'C:\\', Label: '', Free: 1073741824, CanScan: true, HoldsWindows: true }, { Root: 'D:\\', Label: 'Data', Free: 1073741824, CanScan: true, HoldsWindows: false }],
        Folders: (folders[cur] || []).map(n => ({ Name: n, Path: (cur.endsWith('\\') ? cur : cur + '\\') + n })) }; };
    const drive = l => byId.driveList.children.find(r => r.children[1].textContent.startsWith('💽 ' + l));
    const row = n => byId.folderList.children.find(r => r.children[1] && r.children[1].textContent === '📁 ' + n);
    const tick = r => { const cb = r.children[0]; cb.checked = !cb.checked; cb.dispatch('change'); };
    const st = r => (r.children[0].indeterminate ? 'partial' : r.children[0].checked ? 'on' : 'off') + (r.children[2].hidden ? '' : '+excluded');
    const sel = () => t.ev('JSON.stringify([...browserSel.values()])'), out = () => t.ev('JSON.stringify([...browserOut.values()])');
    const open = async p => { await t.ev('loadBrowser(' + JSON.stringify(p) + ')'); await settle(); };
    t.ev('scanPaths = []; scanOut = []; windowsRoots.clear(); installSeen.clear(); chipsOpen.clear()');
    t.ev('openBrowser({ kind: "scan" }, "D:\\\\")'); await settle();
    tick(row('Photos'));
    ok('tree: a ticked folder gives its drive the partial mark; the drive itself stays unticked', st(drive('D:')) === 'partial' && st(row('Photos')) === 'on' && sel() === JSON.stringify(['D:\\Photos']), st(drive('D:')) + ' ' + sel());
    tick(drive('D:'));
    ok('tree: ticking the drive ticks all of it, and the folder\'s chip merges into it', st(drive('D:')) === 'on' && sel() === JSON.stringify(['D:\\']) && ['Games', 'Photos', 'Steam'].every(n => st(row(n)) === 'on'), sel());
    ok('tree: in a ticked drive opened one level down, its folders show ticked and “Tick the open folder” is off', byId.chooseCurrent.disabled === true && byId.chooseCurrent.title === 'Already included with D:\\', byId.chooseCurrent.title);
    tick(row('Steam'));
    ok('tree: unticking a folder in a ticked drive excludes it: the tag, the drive\'s partial mark, “1 selected · 1 excluded”, the chip “· 1 excluded ▾”', st(row('Steam')) === 'off+excluded' && st(drive('D:')) === 'partial' && byId.selCount.textContent === '1 selected · 1 excluded' && /D:\\· 1 excluded ▾/.test(byId.selChips.textContent) && out() === JSON.stringify(['D:\\Steam']), byId.selCount.textContent + ' | ' + byId.selChips.textContent);
    ok('tree: the excluded row\'s box says how to include it again', /Excluded from the scan\. Click to include it again\./.test(row('Steam').children[0].title) && /Scanned with D:\\\. Click to exclude it/.test(row('Games').children[0].title), row('Steam').children[0].title);
    tick(row('Steam'));
    ok('tree: a click on an excluded row includes it again (no chip of its own), and the partial mark goes', st(row('Steam')) === 'on' && st(drive('D:')) === 'on' && out() === '[]' && sel() === JSON.stringify(['D:\\']), out());
    await open('D:\\Games');
    ok('tree: two levels down in the ticked drive, the folders still show ticked and “Tick the open folder” is off', st(row('Saves')) === 'on' && st(row('Witcher')) === 'on' && byId.chooseCurrent.disabled === true, '');
    await open('D:\\');
    tick(row('Steam')); tick(row('Games'));
    await open('D:\\Games');
    ok('tree: inside an excluded folder the rows are unticked, with no tag of their own; “Tick the open folder” is on', st(row('Saves')) === 'off' && st(row('Witcher')) === 'off' && byId.chooseCurrent.disabled === false, st(row('Saves')));
    tick(row('Saves'));
    ok('tree: a folder ticked inside an excluded one is a chosen folder of its own, with its own chip', st(row('Saves')) === 'on' && sel() === JSON.stringify(['D:\\', 'D:\\Games\\Saves']) && byId.selChips.children.length === 2, sel());
    await open('D:\\Games\\Saves');
    tick(row('Old'));
    ok('tree: an exclusion inside that folder belongs to its chip, not to the drive\'s', /D:\\Games\\Saves· 1 excluded ▾/.test(byId.selChips.textContent) && /D:\\· 2 excluded ▾/.test(byId.selChips.textContent) && byId.selCount.textContent === '2 selected · 3 excluded', byId.selChips.textContent);
    tick(row('Old'));
    await open('D:\\');
    ok('tree: the excluded folder with a ticked folder inside shows the partial mark and its tag', st(row('Games')) === 'partial+excluded', st(row('Games')));
    tick(row('Games'));
    ok('tree: a click on a partly ticked row ticks all of it again: its exclusion goes, the chip inside merges into the drive', st(row('Games')) === 'on' && sel() === JSON.stringify(['D:\\']) && out() === JSON.stringify(['D:\\Steam']), sel() + ' ' + out());
    tick(row('Games'));
    // The chip's list: ▾ opens it, × includes a folder again.
    const more = byId.selChips.querySelectorAll('button').find(b => b.className === 'chip-more');
    more.click();
    const subs = byId.selChips.querySelectorAll('.chip-sub .chip').map(c => c.children[0].textContent);
    ok('chip: “· 2 excluded ▾” opens the list of excluded folders', JSON.stringify(subs) === JSON.stringify(['🚫 D:\\Steam', '🚫 D:\\Games']) && /▴/.test(byId.selChips.textContent), JSON.stringify(subs));
    byId.selChips.querySelectorAll('button').find(b => b.attrs['aria-label'] === 'Include D:\\Steam again').click();
    ok('chip: × on an excluded folder includes it again; the tree follows', out() === JSON.stringify(['D:\\Games']) && st(row('Steam')) === 'on' && st(row('Games')) === 'off+excluded', out());
    tick(row('Steam'));
    // OK: the ticked folders and the excluded ones go to the setup screen.
    await t.ev('addSelected()'); await settle();
    ok('OK: the list and its excluded folders go to the setup screen', t.ev('JSON.stringify(scanPaths)') === JSON.stringify(['D:\\']) && t.ev('JSON.stringify(scanOut)') === JSON.stringify(['D:\\Games', 'D:\\Steam']) && byId.folderModal.hidden === true, t.ev('JSON.stringify(scanOut)'));
    t.ev('chipsOpen.clear(); renderSetup()');
    ok('setup: the chip reads “💽 D:\\ · 2 excluded ▾”', /💽 D:\\· 2 excluded ▾/.test(byId.scanList.textContent), byId.scanList.textContent);
    t.ev('openBrowser({ kind: "scan" }, "D:\\\\")'); await settle();
    ok('the chooser opens again with the same exclusions', st(row('Games')) === 'off+excluded' && st(row('Steam')) === 'off+excluded' && st(drive('D:')) === 'partial', st(row('Games')));
    byId.folderModal.hidden = true;
    sandbox.__scanPayload = null;
    byId.startScan.click(); await settle();
    ok('Start scan sends the folders and the excluded ones', JSON.stringify(sandbox.__scanPayload) === JSON.stringify({ paths: ['D:\\'], excluded: ['D:\\Games', 'D:\\Steam'], resume: false }), JSON.stringify(sandbox.__scanPayload));
    t.ev('renderSetup()');
    byId.scanList.querySelectorAll('button').find(b => b.attrs['aria-label'] === 'Take out D:\\').click();
    ok('setup: × on a folder takes its excluded folders with it', t.ev('JSON.stringify(scanPaths)') === '[]' && t.ev('JSON.stringify(scanOut)') === '[]', t.ev('JSON.stringify(scanOut)'));
    // Unticking a ticked folder drops its exclusions; Clear selection clears both lists.
    t.ev('openBrowser({ kind: "scan" }, "D:\\\\")'); await settle();
    tick(drive('D:')); tick(row('Steam')); tick(drive('D:'));
    ok('tree: a click on the partly ticked drive ticks all of it (the exclusion goes)', sel() === JSON.stringify(['D:\\']) && out() === '[]', out());
    tick(row('Steam')); byId.selChips.querySelectorAll('button').find(b => b.attrs['aria-label'] === 'Take out D:\\').click();
    ok('tree: × on the drive\'s chip unticks it, and its exclusions go with it', sel() === '[]' && out() === '[]' && st(row('Steam')) === 'off', out());
    tick(drive('D:')); tick(row('Steam')); byId.clearSelected.click();
    ok('Clear selection clears the excluded folders too', sel() === '[]' && out() === '[]', '');
    // Under a ticked Windows drive: "Sort" makes a folder a chosen folder of its own, which is sorted.
    await open('C:\\');
    ok('Windows drive: no “Sort” box while C:\\ is not ticked', row('Users').children[3].hidden === true, '');
    tick(drive('C:'));
    const sortOf = n => row(n).children[3].children[0];
    ok('Windows drive: with C:\\ ticked, each folder has a “Sort” box, off', row('Users').children[3].hidden === false && sortOf('Users').checked === false && st(row('Users')) === 'on', '');
    sortOf('Users').checked = true; sortOf('Users').dispatch('change');
    ok('Windows drive: “Sort” on keeps the folder as a chosen folder of its own (two chips, no merge)', sel() === JSON.stringify(['C:\\', 'C:\\Users']) && sortOf('Users').checked === true && st(row('Users')) === 'on', sel());
    tick(row('Photos'));
    sortOf('Photos').checked = true; sortOf('Photos').dispatch('change');
    ok('Windows drive: “Sort” on an excluded folder includes it again and sorts it', out() === '[]' && sel() === JSON.stringify(['C:\\', 'C:\\Users', 'C:\\Photos']) && st(row('Photos')) === 'on', out() + ' ' + sel());
    await open('C:\\Users');
    ok('Windows drive: inside a sorted folder, “Sort” shows on and greyed, “Sorted with C:\\Users”', sortOf('Me').checked === true && sortOf('Me').disabled === true && row('Me').children[3].title === 'Sorted with C:\\Users', row('Me').children[3].title);
    await open('C:\\');
    sortOf('Photos').checked = false; sortOf('Photos').dispatch('change');
    ok('Windows drive: “Sort” off: the folder is only searched with C:\\ again', sel() === JSON.stringify(['C:\\', 'C:\\Users']) && st(row('Photos')) === 'on', sel());
    tick(drive('C:'));
    ok('Windows drive: unticking C:\\ keeps the sorted folder; the “Sort” boxes go', sel() === JSON.stringify(['C:\\Users']) && row('Users').children[3].hidden === true, sel());
    // A copied Windows installation in a folder: the organizer says so as it is opened (InstallRoot).
    byId.clearSelected.click();
    await open('D:\\Backup'); tick(row('PC')); await open('D:\\Backup\\PC');
    ok('an installation in a folder (InstallRoot from the organizer): its folders get the “Sort” box', row('Users').children[3].hidden === false, '');
    byId.folderModal.hidden = true;
    // Scan again, Continue, the start confirm, the progress line and the Duplicates page.
    const s36 = t.getState(); const keepRoots = s36.ScanRoots, keepEx = s36.ScanExcluded, keepUn = s36.Unfinished;
    Object.assign(s36, { ScanRoots: ['D:\\'], ScanExcluded: ['D:\\Steam', 'D:\\Games'] });
    sandbox.__scanPayload = null; await t.ev('scanAgain()'); await settle();
    ok('Scan again sends the same folders and the same excluded folders', JSON.stringify(sandbox.__scanPayload) === JSON.stringify({ paths: ['D:\\'], excluded: ['D:\\Steam', 'D:\\Games'], resume: false }), JSON.stringify(sandbox.__scanPayload));
    ok('every Scan again and Rescan button goes through scanAgain()', !/startScan\(state\.ScanRoots\)/.test(pageText) && (pageText.match(/scanAgain\(\)/g) || []).length >= 7, '');
    s36.Unfinished = { Started: '2026-12-30 01:00', Roots: ['D:\\'], Excluded: ['D:\\Steam'], OlderVersion: false, SavedFiles: 0, SavedAt: null, StepOneDone: false };
    t.ev('setupMode = true; renderSetup()');
    ok('Continue: the box says how many folders are excluded', /\(started 2026-12-30 01:00: D:\\; 1 folder excluded\)/.test(byId.resumeBox.textContent), byId.resumeBox.textContent.slice(0, 120));
    sandbox.__scanPayload = null;
    byId.resumeBox.querySelectorAll('button').find(b => /Continue unfinished scan/.test(b.textContent)).click(); await settle();
    ok('Continue sends the saved excluded folders with resume', JSON.stringify(sandbox.__scanPayload) === JSON.stringify({ paths: ['D:\\'], excluded: ['D:\\Steam'], resume: true }), JSON.stringify(sandbox.__scanPayload));
    s36.Unfinished = keepUn;
    sandbox.__confirmAnswer = false; sandbox.__confirmText = undefined; sandbox.__scanPayload = null;
    await t.ev('startScan(["C:\\\\"], false, ["C:\\\\Users"])'); await settle();
    ok('the start confirm (a Windows drive) says how many folders are excluded', /1 folder is excluded from the scan: not read, so nothing in it is compared, moved or removed\./.test(sandbox.__confirmText || '') && sandbox.__scanPayload === null, sandbox.__confirmText);
    sandbox.__confirmAnswer = undefined; sandbox.__confirmText = undefined;
    document.getElementById("progressBar").firstElementChild = { style: {} };
    t.ev('renderProgress({ Phase: "enumerate", FilesFound: 3, DirsScanned: 2, BytesFound: 10, Elapsed: 5, Categories: [] })');
    ok('the progress line says how many folders are excluded', /· 2 folders excluded$/.test(byId.progressStats.textContent), byId.progressStats.textContent);
    t.setView('dups'); t.renderDups();
    const note = byId.content.querySelectorAll('p').find(p => p.className.includes('excluded-note'));
    ok('Duplicates: one line under the title says the excluded folders were not seen, with a link to Not touched', !!note && note.textContent === '2 folders were excluded from this scan: copies in them are not seen, and nothing in them is touched. See Not touched.', note && note.textContent);
    note.querySelectorAll('button')[0].click();
    ok('Duplicates: the link opens Not touched', t.ev('view') === 'skipped', t.ev('view'));
    s36.ScanExcluded = []; t.setView('dups'); t.renderDups();
    ok('Duplicates: no line when nothing was excluded', !byId.content.querySelectorAll('p').some(p => p.className.includes('excluded-note')), '');
    Object.assign(s36, { ScanRoots: keepRoots, ScanExcluded: keepEx });
    sandbox.__browse = undefined;
    t.ev('scanPaths = []; scanOut = []; windowsRoots.clear(); installSeen.clear(); chipsOpen.clear(); browserSel.clear(); browserOut.clear()');
    }
    {
    // ---------- S36: folders not to move, with exceptions (the same tree, keep words) ----------
    const folders = { 'C:\\': ['Photos', 'Users'], 'C:\\Photos': ['2019', 'To sort'], 'C:\\Photos\\To sort': ['Best', 'Junk'], 'D:\\': ['Games'] };
    sandbox.__browse = p => { const cur = p || 'C:\\'; const up = /^[A-Z]:\\$/.test(cur) ? null : cur.replace(/\\[^\\]+$/, '').replace(/^([A-Z]:)$/, '$1\\');
      return { CurrentPath: cur, Parent: up, CanChoose: true, ListingError: null, InstallRoot: false,
        Drives: [{ Root: 'C:\\', Label: '', Free: 1073741824, CanScan: false, HoldsWindows: true }, { Root: 'D:\\', Label: 'Data', Free: 1073741824, CanScan: true, HoldsWindows: false }],
        Folders: (folders[cur] || []).map(n => ({ Name: n, Path: (cur.endsWith('\\') ? cur : cur + '\\') + n })) }; };
    const drive = l => byId.driveList.children.find(r => r.children[1].textContent.startsWith('💽 ' + l));
    const row = n => byId.folderList.children.find(r => r.children[1] && r.children[1].textContent === '📁 ' + n);
    const tick = r => { const cb = r.children[0]; cb.checked = !cb.checked; cb.dispatch('change'); };
    const st = r => (r.children[0].indeterminate ? 'partial' : r.children[0].checked ? 'on' : 'off') + (r.children[2].hidden ? '' : '+excluded');
    const sel = () => t.ev('JSON.stringify([...browserSel.values()])');
    const open = async p => { await t.ev('loadBrowser(' + JSON.stringify(p) + ')'); await settle(); };
    const keepBefore = { KeepInPlace: t.getState().KeepInPlace, KeepExcept: t.getState().KeepExcept, Apply: t.getState().Apply };
    Object.assign(t.getState(), { KeepInPlace: ['C:\\Photos', 'C:\\Photos\\2019'], KeepExcept: [], KeepInPlaceError: null, Apply: null });
    t.ev('chipsOpen.clear(); installSeen.clear(); windowsRoots.clear()');
    t.ev('openBrowser({ kind: "keep" }, "C:\\\\Photos")'); await settle();
    ok('keep tree: a kept folder inside a kept one merges into it as the dialog opens', sel() === JSON.stringify(['C:\\Photos']), sel());
    ok('keep tree: in a kept folder its folders show kept, with no “Sort” box, and “Tick the open folder” is off (“Already kept with C:\\Photos”)', st(row('2019')) === 'on' && st(row('To sort')) === 'on' && row('2019').children.length === 3 && byId.chooseCurrent.disabled === true && byId.chooseCurrent.title === 'Already kept with C:\\Photos', byId.chooseCurrent.title);
    tick(row('To sort'));
    ok('keep tree: unticking a folder in a kept one makes an exception: the tag “may be moved”, “1 selected · 1 exception”, the chip “· 1 exception ▾”', st(row('To sort')) === 'off+excluded' && row('To sort').children[2].textContent === 'may be moved' && byId.selCount.textContent === '1 selected · 1 exception' && /C:\\Photos· 1 exception ▾/.test(byId.selChips.textContent), byId.selCount.textContent + ' | ' + byId.selChips.textContent);
    ok('keep tree: the tooltips use the keep words', row('To sort').children[0].title === 'May be moved: an exception in a kept folder. Click to keep it again.' && row('2019').children[0].title === 'Kept with C:\\Photos. Click to let what is in it be moved.' && /^Not kept: what is in it may be moved, and its copies aren't preferred as the one that stays\./.test(row('To sort').children[2].attrs.title), row('To sort').children[0].title);
    await open('C:\\Photos\\To sort'); tick(row('Best'));
    ok('keep tree: a folder ticked inside an exception is kept again, with its own chip', st(row('Best')) === 'on' && st(row('Junk')) === 'off' && sel() === JSON.stringify(['C:\\Photos', 'C:\\Photos\\To sort\\Best']), sel());
    await open('C:\\');
    ok('keep tree: the kept folder with an exception shows the partial mark, and so does the unticked drive above it', st(row('Photos')) === 'partial' && st(drive('C:')) === 'partial' && drive('C:').children[0].disabled === false, st(row('Photos')) + ' ' + st(drive('C:')));
    sandbox.__keepPosted = undefined;
    await t.ev('addSelected()'); await settle();
    ok('keep OK: the list, the exceptions, and both as the dialog opened are sent', JSON.stringify(sandbox.__keepPosted) === JSON.stringify(['C:\\Photos', 'C:\\Photos\\To sort\\Best']) && JSON.stringify(sandbox.__keepBase) === JSON.stringify(['C:\\Photos', 'C:\\Photos\\2019']) && JSON.stringify(sandbox.__keepExcept) === JSON.stringify(['C:\\Photos\\To sort']) && JSON.stringify(sandbox.__keepBaseExcept) === '[]' && byId.folderModal.hidden === true, JSON.stringify([sandbox.__keepPosted, sandbox.__keepBase, sandbox.__keepExcept, sandbox.__keepBaseExcept]));
    t.ev('setupMode = true; renderSetup()');
    let block = byId.keepSetup;
    ok('keep block: the chip reads “📁 C:\\Photos · 1 exception ▾”, and the text says how to make an exception', /📁 C:\\Photos· 1 exception ▾/.test(block.textContent) && /Untick a folder inside a kept one to let what is in it be moved\./.test(block.textContent), block.textContent.slice(0, 160));
    ok('keep text: “Kept in place” names the exception after its folder', t.ev('keptText()') === 'Kept in place: C:\\Photos (except C:\\Photos\\To sort), C:\\Photos\\To sort\\Best.', t.ev('keptText()'));
    block.querySelectorAll('button').find(b => b.className === 'chip-more').click();
    block = byId.keepSetup;
    const kx = block.querySelectorAll('button').find(b => b.attrs['aria-label'] === 'Keep C:\\Photos\\To sort again');
    ok('keep block: ▾ lists the exception (↪), with × to keep it again', !!kx && /↪ C:\\Photos\\To sort/.test(block.textContent), block.textContent.slice(0, 240));
    sandbox.__keepPosted = undefined;
    await Promise.all((kx.listeners.click || []).map(f => f({ target: kx }))); await settle();
    ok('keep block: × on an exception keeps it again; the folder kept inside it merges into its folder', JSON.stringify(sandbox.__keepExcept) === '[]' && JSON.stringify(sandbox.__keepBaseExcept) === JSON.stringify(['C:\\Photos\\To sort']) && JSON.stringify(sandbox.__keepPosted) === JSON.stringify(['C:\\Photos']), JSON.stringify([sandbox.__keepPosted, sandbox.__keepExcept]));
    Object.assign(t.getState(), { KeepInPlace: ['C:\\Photos', 'D:\\Games'], KeepExcept: ['C:\\Photos\\To sort'] });
    t.ev('renderSetup()');
    const kt = byId.keepSetup.querySelectorAll('button').find(b => b.attrs['aria-label'] === 'Take out C:\\Photos');
    await Promise.all((kt.listeners.click || []).map(f => f({ target: kt }))); await settle();
    ok('keep block: × on a kept folder takes its exceptions with it', JSON.stringify(sandbox.__keepPosted) === JSON.stringify(['D:\\Games']) && JSON.stringify(sandbox.__keepExcept) === '[]' && JSON.stringify(sandbox.__keepBaseExcept) === JSON.stringify(['C:\\Photos\\To sort']), JSON.stringify([sandbox.__keepPosted, sandbox.__keepExcept]));
    Object.assign(t.getState(), keepBefore);
    sandbox.__browse = undefined;
    t.ev('setupMode = false; chipsOpen.clear(); browserSel.clear(); browserOut.clear()'); byId.folderModal.hidden = true;
    }
    {
    // ---------- S36: the chooser opens on the drives, and its button names the open folder ----------
    const folders = { 'C:\\': ['Users'], 'D:\\': ['Games', 'Photos', 'Steam'], 'D:\\Games': ['Holiday pictures from the summer of 2019'], 'D:\\Photos': ['2019'] };
    sandbox.__browse = p => { const cur = p || 'C:\\'; const up = /^[A-Z]:\\$/.test(cur) ? null : cur.replace(/\\[^\\]+$/, '').replace(/^([A-Z]:)$/, '$1\\');
      return { CurrentPath: cur, Parent: up, CanChoose: true, ListingError: null, InstallRoot: false, AtDrives: false,
        Drives: [{ Root: 'C:\\', Label: '', Free: 1073741824, CanScan: true, HoldsWindows: true }, { Root: 'D:\\', Label: 'Data', Free: 1073741824, CanScan: true, HoldsWindows: false }],
        Folders: (folders[cur] || []).map(n => ({ Name: n, Path: (cur.endsWith('\\') ? cur : cur + '\\') + n })) }; };
    const drive = l => byId.driveList.children.find(r => r.children[1].textContent.startsWith('💽 ' + l));
    const row = n => byId.folderList.children.find(r => r.children[1] && r.children[1].textContent === '📁 ' + n);
    const tick = r => { const cb = r.children[0]; cb.checked = !cb.checked; cb.dispatch('change'); };
    const st = r => (r.children[0].indeterminate ? 'partial' : r.children[0].checked ? 'on' : 'off') + (r.children[2].hidden ? '' : '+excluded');
    const lastBrowse = () => JSON.stringify((sandbox.__browsed || []).slice(-1)[0]);
    const focusWas = El.prototype.focus; El.prototype.focus = function () { sandbox.__focused = this; };
    const button = byId.chooseCurrent;
    t.ev('scanPaths = []; scanOut = []; windowsRoots.clear(); installSeen.clear(); chipsOpen.clear()');
    sandbox.__browsed = []; sandbox.__focused = null;
    byId.browseScan.click(); await settle();
    ok('chooser: “Choose folders or drives…” opens on the drives: no folder is asked for, “This PC”, Up off', lastBrowse() === '{"view":"drives"}' && sandbox.__browsed.length === 1 && byId.browserPath.textContent === 'This PC' && byId.browseUp.disabled === true, lastBrowse());
    ok('chooser: in the drives view the list says what to do', byId.folderList.textContent === 'Open a drive to see its folders, or tick a whole drive.', byId.folderList.textContent);
    ok('chooser: in the drives view the button reads “Tick the open folder”, off, “Open a folder first”', button.textContent === 'Tick the open folder' && button.disabled === true && button.title === 'Open a folder first', button.textContent + ' | ' + button.title);
    ok('focus: as the chooser opens, on the first drive\'s name', sandbox.__focused === drive('C:').children[1], sandbox.__focused && sandbox.__focused.textContent);
    drive('D:').children[1].click(); await settle();
    ok('focus: after a drive opens, on its first folder', sandbox.__focused === row('Games').children[1] && lastBrowse() === '{"path":"D:\\\\"}', sandbox.__focused && sandbox.__focused.textContent);
    ok('button: names the open drive, “Tick “D:\\””, with the path in its tooltip; Up is on at a drive', button.textContent === 'Tick “D:\\”' && button.disabled === false && button.title === 'D:\\' && byId.browseUp.disabled === false, button.textContent);
    tick(row('Photos'));
    byId.browseUp.click(); await settle();
    ok('Up from a drive goes back to the drives; focus on the drive just left', lastBrowse() === '{"view":"drives"}' && byId.browserPath.textContent === 'This PC' && sandbox.__focused === drive('D:').children[1], lastBrowse());
    ok('drives view: a drive with a ticked folder inside shows the partial mark', st(drive('D:')) === 'partial' && st(drive('C:')) === 'off', st(drive('D:')));
    drive('D:').children[1].click(); await settle();
    row('Games').children[1].click(); await settle();
    ok('button: names the open folder by its last name, “Tick “Games””', button.textContent === 'Tick “Games”', button.textContent);
    row('Holiday pictures from the summer of 2019').children[1].click(); await settle();
    ok('button: a long name is cut to 21 letters and “…”, “Tick “Holiday pictures from…””, the tooltip the full path', button.textContent === 'Tick “Holiday pictures from…”' && button.title === 'D:\\Games\\Holiday pictures from the summer of 2019' && button.disabled === false, button.textContent);
    ok('focus: a folder with no folders in it puts the focus on Up', sandbox.__focused === byId.browseUp && byId.folderList.textContent === 'No subfolders here.', sandbox.__focused && sandbox.__focused.textContent);
    byId.browseUp.click(); await settle();
    ok('Up from a folder goes to the folder above; focus on the row just left', byId.browserPath.textContent === 'D:\\Games' && sandbox.__focused === row('Holiday pictures from the summer of 2019').children[1], byId.browserPath.textContent);
    // On an excluded folder the button ticks it again.
    byId.browseUp.click(); await settle();
    tick(drive('D:')); tick(row('Steam'));
    row('Steam').children[1].click(); await settle();
    ok('button: on an excluded folder it is on, “Tick “Steam””', button.textContent === 'Tick “Steam”' && button.disabled === false && button.title === 'D:\\Steam', button.textContent + ' ' + button.disabled);
    button.click(); await settle();
    ok('button: a click includes the excluded folder again; then it is off, “Already included with D:\\”', t.ev('browserOut.size') === 0 && button.disabled === true && button.title === 'Already included with D:\\', t.ev('JSON.stringify([...browserOut.values()])') + ' ' + button.title);
    byId.folderModal.hidden = true;
    // Keep mode opens on the drives too; the destination choice opens at its destination, and its drives view chooses
    // nothing.
    Object.assign(t.getState(), { KeepInPlaceError: null, Apply: null });
    t.ev('setupMode = true; renderSetup()');
    byId.keepSetup.querySelectorAll('button').find(b => b.textContent === '📁 Choose folders not to move…').click(); await settle();
    ok('keep mode: the chooser opens on the drives too', lastBrowse() === '{"view":"drives"}' && byId.browserTitle.textContent === 'Choose folders not to move' && button.disabled === true, lastBrowse());
    byId.folderModal.hidden = true;
    t.ev('openBrowser({ kind: "dest", name: "Pictures" }, "D:\\\\Photos")'); await settle();
    ok('destination: the chooser opens at the destination, “Choose this folder”', lastBrowse() === '{"path":"D:\\\\Photos"}' && button.textContent === 'Choose this folder' && button.disabled === false, lastBrowse());
    byId.browseUp.click(); await settle(); byId.browseUp.click(); await settle();
    ok('destination: Up from a drive goes to the drives too, where nothing can be chosen', byId.browserPath.textContent === 'This PC' && button.textContent === 'Choose this folder' && button.disabled === true && button.title === 'Open a folder first' && byId.folderList.textContent === 'Open a drive to see its folders.', byId.folderList.textContent);
    byId.folderModal.hidden = true;
    El.prototype.focus = focusWas; sandbox.__browse = undefined;
    t.ev('setupMode = false; scanPaths = []; scanOut = []; chipsOpen.clear(); browserSel.clear(); browserOut.clear()');
    }
    // The category view, Not touched and the nav count.
    const s2 = t.getState();
    s2.KeepInPlace = ['C:\\Photos'];
    s2.Items = s2.Items.concat([{ Id: 'k1', Name: 'Photos', Path: 'C:\\Photos', Location: 'C:\\', IsDirectory: true, Size: 10, FileCount: 2, Modified: '2026-12-01', Category: 'Pictures', AutoCategory: 'Pictures', Overridden: false, Score: 80, Sure: true, Reasons: [], Choices: [], UserSkipped: false, Status: 'stay', Reason: 'You chose not to move C:\\Photos', Target: null },
      { Id: 'k2', Name: 'Outer', Path: 'C:\\Outer', Location: 'C:\\', IsDirectory: true, Size: 10, FileCount: 2, Modified: '2026-12-01', Category: 'Pictures', AutoCategory: 'Pictures', Overridden: false, Score: 80, Sure: true, Reasons: [], Choices: [], UserSkipped: false, Status: 'stay', Reason: 'Holds C:\\Outer\\Inner, which you chose not to move', Target: null }]);
    t.ev('view = "cat:Pictures"; listPages.clear(); renderNav(); renderView()');
    const catRows = byId.content.querySelectorAll('tr').filter(r => r.children.length === 7 && r.children[0].tagName === 'TD');
    const photosRow = catRows.find(r => r.textContent.includes('📁 Photos')), outerRow = catRows.find(r => r.textContent.includes('📁 Outer'));
    ok('category view: "📌 Stays: you chose not to move it", box off, with the reason', !!photosRow && photosRow.children[6].textContent.startsWith('📌 Stays: you chose not to move it') && photosRow.children[0].children[0].disabled === true && photosRow.children[0].children[0].checked === false && /Holds C:\\Outer\\Inner, which you chose not to move/.test(outerRow.children[6].textContent), photosRow && photosRow.children[6].textContent);
    const navNot = byId.nav.querySelectorAll('button').find(b => b.textContent.includes('Not touched'));
    const wantNot = s2.Skipped.length + s2.Items.filter(i => i.Status === 'blocked' || i.Status === 'stay').length;
    ok('nav: Not touched counts the items that stay', navNot && navNot.textContent.includes(String(wantNot)), navNot && navNot.textContent);
    t.ev('view = "skipped"; listPages.clear(); renderView()');
    ok('Not touched lists them with 📌 and the reason', /📌 You chose not to move C:\\Photos/.test(byId.content.textContent) && /📌 Holds C:\\Outer\\Inner/.test(byId.content.textContent), '');
    // Duplicates: the badge on a copy in a folder kept in place that is not the keeper, and the line under the intro.
    const dg = s2.Duplicates.find(g => !g.Between && g.Kind === 'files' && g.Members.length >= 2);
    const km = dg.Members.find(m => !m.Keep && !m.Locked) || dg.Members[1];
    km.KeptIn = 'C:\\Photos'; km.Tier = 'R'; km.Delete = false;
    t.ev('dupFilter = "All"; dupRelation = "All"; dupDrive = "All"; dupTier = "All"; dupUnit = "All"; view = "dups"; listPages.clear(); dupSort.key = null; renderView()');
    const badgeRow = byId.content.querySelectorAll('tr').find(r => r.textContent.includes('📌 in a folder you keep in place'));
    ok('duplicates: a copy in a kept folder has the 📌 badge and tier Review', !!badgeRow && badgeRow.children[1].textContent === 'Review', badgeRow ? badgeRow.children[1].textContent : 'no badge');
    const noteD = byId.content.querySelectorAll('p').find(p => p.attrs.id === 'jobsNoteDups');
    ok('duplicates: one line under the intro says the jobs are separate and which folders are kept', !!noteD && /separate jobs/.test(noteD.textContent) && /Kept in place: C:\\Photos\./.test(noteD.textContent) && noteD.parent.className === 'view-head', noteD && noteD.textContent);
    // Tick all / Untick all act on the rows the filters show (design change of the tick step).
    {
      const saveDups = s2.Duplicates;
      const base = JSON.parse(JSON.stringify(dg));
      const mk = (id, cat, tier, tie, rel, drive, extra) => {
        const g = JSON.parse(JSON.stringify(base)); g.Id = id; g.ParentId = ''; g.Between = false; g.Category = cat; g.Tie = tie; g.Relation = rel; g.Badges = []; g.Kind = 'files'; g.Size = 1000;
        g.Members = [0, 1].map(i => Object.assign({}, g.Members[i], { Path: drive + '\\' + id + '\\f' + i + '.dat', Name: 'f' + i + '.dat', Size: 1000, Keep: i === 0, Delete: i === 1, Locked: false, Tier: tier, Role: 'file', Note: '', KeptIn: '', Unit: '', LockReason: '' }));
        if (extra) extra(g); return g;
      };
      const gs = [
        mk('tA1', 'Pictures', 'A', false, 'IDENTICAL', 'D:'), mk('tA2', 'Music', 'A', false, 'IDENTICAL', 'D:'), mk('tA3', 'Music', 'A', false, 'IDENTICAL', 'E:'),
        mk('tB1', 'Pictures', 'B', true, 'IDENTICAL', 'D:'), mk('tR1', 'Books', 'R', false, 'SAME_CONTENT', 'D:'),
        mk('tG1', 'Other', 'A', false, 'IDENTICAL', 'D:', g => { g.Members[1].Unit = 'Game'; }),
        mk('tL1', 'Pictures', 'A', false, 'IDENTICAL', 'D:', g => { g.Members[1].Locked = true; g.Members[1].LockReason = 'a protected place'; }),
        mk('tX1', 'Pictures', 'A', false, 'IDENTICAL', 'D:', g => { g.Members[0].Delete = true; }),
      ];
      const pair = mk('tP', 'Pictures', 'A', false, 'SAME_FILES', 'D:', g => { g.Kind = 'pair'; g.Members.forEach((m, i) => { m.Role = i ? 'pairB' : 'pairA'; m.Delete = false; m.Keep = false; m.Tier = ''; }); });
      const kid = mk('tP1', 'Pictures', 'A', false, 'IDENTICAL', 'D:', g => { g.ParentId = 'tP'; });
      const kid2 = mk('tP2', 'Pictures', 'B', true, 'IDENTICAL', 'D:', g => { g.ParentId = 'tP'; });
      const ov = mk('tO1', 'Pictures', 'R', false, 'OVERLAP', 'D:', g => { g.Members[1].Delete = false; });
      s2.Duplicates = [...gs, ov, pair, kid, kid2];
      const ev = x => t.ev(x);
      const ticked = id => ev(`(() => { const g = state.Duplicates.find(x => x.Id === '${id}'); return g.Members.filter(m => dupChecks.get(key(g, m))).map(m => m.Name).join('+'); })()`);
      const allTicked = () => ev(`state.Duplicates.filter(g => g.Members.some(m => dupChecks.get(key(g, m)))).map(g => g.Id).sort().join(',')`);
      const press = name => { t.renderDups(); content.querySelectorAll('button').filter(x => x.textContent === name).slice(-1)[0].click(); };
      const reset = () => { ev('dupFilter = "All"; dupRelation = "All"; dupDrive = "All"; dupTier = "All"; dupUnit = "All"; dupChecks.clear(); view = "dups"; listPages.clear(); dupSort.key = null; renderView()'); };
      const total = () => ev('selectedDups().reduce((a, s) => a + s.members.length, 0)');
      const note = () => ev('(() => { const n = $("dupHiddenNote"); return n ? (n.hidden ? "" : n.textContent) : "no note"; })()');
      reset();
      // The buttons sit under the last filter, before the table, with a label.
      const kids = content.children.map(c => c.textContent || '');
      const iLabel = content.children.findIndex(c => c.querySelectorAll && c.querySelectorAll('button').some(b => b.textContent === 'Tick all')), iGames = kids.findIndex(x => /Games and programs/.test(x)), iTable = content.children.findIndex(c => c.querySelectorAll && c.querySelectorAll('table').length);
      ok('tick buttons: under the Tier / Games row and before the table, with no field label', iLabel > iGames && iGames >= 0 && iLabel < iTable && !/Selection|rows the filters show/.test(content.children[iLabel].textContent.replace(/\d[\d,]* selected.*$/, '')), `${iGames} ${iLabel} ${iTable}`);
      ok('tick buttons: no "Tick suggested" any more', !content.querySelectorAll('button').some(b => b.textContent === 'Tick suggested'), '');
      // One flow under the filters: Tick all, Untick all, the total, Export, the red button; the filter rows keep only filters.
      const rowOf = txt => content.children.find(c => c.querySelectorAll && c.querySelectorAll('button').some(b => b.textContent.startsWith(txt)));
      const selRow = rowOf('Tick all');
      const btnTexts = selRow ? selRow.querySelectorAll('button').map(b => b.textContent) : [];
      ok('layout: the Selection row holds Tick all, Untick all, the total, Export and the red button, in that order', !!selRow && btnTexts[0] === 'Tick all' && btnTexts[1] === 'Untick all' && /Export selected/.test(btnTexts[2]) && /Recycle Bin/.test(btnTexts[3]) && !!selRow.querySelectorAll('span').find(x => x.attrs.id === 'dupSummary'), btnTexts.join(' | '));
      const bubblesEl = content.children.find(c => c.className === 'filter-bubbles');
      const bubbleList = bubblesEl ? bubblesEl.children : [];
      const labelsOf = b => b.querySelectorAll('span').filter(x => x.className === 'eyebrow').map(x => x.textContent.split(' · ')[0]).join('+');
      ok('bubbles: the three filter groups sit side by side in one wrapping container, each its own bubble with its labels inside', !!bubblesEl && bubbleList.length === 3 && bubbleList.every(b => /\bbubble\b/.test(b.className)) && labelsOf(bubbleList[0]) === 'Category' && labelsOf(bubbleList[1]) === 'Match+Drive' && labelsOf(bubbleList[2]) === 'Tier+Games and programs', bubbleList.map(labelsOf).join(' | '));
      ok('bubbles: the bubbles hold only filters (no total, no Export, no red button, no Tick buttons)', bubbleList.every(b => !b.querySelectorAll('button').length && !b.querySelectorAll('span').some(x => x.attrs.id === 'dupSummary')), '');
      const pageSrc = fs.readFileSync(process.env.PAGE_FILE, 'utf8');
      ok('bubbles: styled as light bordered cards in the page colors, wrapping on a narrow window', /\.filter-bubbles\{display:flex;flex-wrap:wrap;gap:10px/.test(pageSrc) && /\.filter-bubbles>\.bubble\{background:var\(--panel\);border:1px solid var\(--line\);border-radius:10px/.test(pageSrc), '');
      ok('bubbles: the tier help and the Tick row stay under the bubbles, before the table', content.children.indexOf(bubblesEl) < content.children.findIndex(c => c.attrs && c.attrs.id === 'tierHelp') && content.children.findIndex(c => c.attrs && c.attrs.id === 'tierHelp') < content.children.indexOf(selRow) && content.children.indexOf(selRow) < content.children.findIndex(c => c.querySelectorAll && c.querySelectorAll('table').length), '');
      ok('clear buttons: both the scan list and the keep list say just "✕ Clear"', /id="clearScan"[^>]*>✕ Clear<\/button>/.test(pageSrc) && /text: '✕ Clear', disabled: !list\.length/.test(pageSrc) && !/✕ Clear list/.test(pageSrc), '');
      ok('layout: the per-tier sums and the hidden line come right under the Selection row, before the table', content.children.indexOf(selRow) < content.children.findIndex(c => c.attrs && c.attrs.id === 'tierSummary') && content.children.findIndex(c => c.attrs && c.attrs.id === 'dupHiddenNote') < content.children.findIndex(c => c.querySelectorAll && c.querySelectorAll('table').length), '');
      // 1. Everything on All: Untick all, then Tier Sure, then Tick all: only the Sure copies.
      press('Tick all'); const everything = allTicked();
      press('Untick all'); const afterUntick1 = total();
      ev('dupTier = "A"'); press('Tick all');
      ok('tick all: Tier "Sure" ticks only the Sure copies (not Tie, not Review; not the keeper, a locked or the last copy)', allTicked() === 'tA1,tA2,tA3,tG1,tP1,tX1' && ticked('tX1').split('+').length === 1 && ticked('tL1') === '' && afterUntick1 === 0, allTicked() + ' / ' + ticked('tX1'));
      ok('tick all: the selected total is the Sure copies only', total() === 6 && /6 selected/.test(ev('$("dupSummary").textContent')), ev('$("dupSummary").textContent'));
      ok('tick all: with no filter, everything suggested is ticked, still leaving a copy in every group', everything.split(',').includes('tB1') && everything.split(',').includes('tR1') && ticked('tX1').split('+').length === 1 && ticked('tL1') === '', everything);
      // 2. Category Music: only Music is added.
      reset(); ev('dupTier = "A"'); press('Tick all'); const sure = allTicked();
      ev('dupTier = "All"; dupFilter = "Music"'); press('Untick all'); const afterMusicUntick = allTicked();
      press('Tick all');
      ok('tick all: category Music unticks and ticks only Music rows; the others stay as they were', afterMusicUntick === sure.split(',').filter(x => x !== 'tA2' && x !== 'tA3').join(',') && allTicked() === sure, `${afterMusicUntick} | ${allTicked()}`);
      reset(); ev('dupFilter = "Music"'); press('Tick all');
      ok('tick all: category Music alone ticks the two Music rows', allTicked() === 'tA2,tA3', allTicked());
      // 3. Match, drive, games.
      reset(); ev('dupRelation = "TIE"'); press('Tick all'); const tie = allTicked();
      reset(); ev('dupDrive = "E:"'); press('Tick all'); const drive = allTicked();
      reset(); ev('dupUnit = "with"'); press('Tick all'); const unit = allTicked();
      ok('tick all: the Match, Drive and Games filters each limit it to their rows', tie === 'tB1,tP2' && drive === 'tA3' && unit === 'tG1', `${tie} | ${drive} | ${unit}`);
      // 4. Rows under a pair follow the table: the Tier B filter shows only the Tie row under the pair.
      reset(); ev('dupTier = "B"'); press('Tick all');
      ok('tick all: rows under a pair follow the table (Tier Tie ticks the Tie row under the pair, not the Sure one)', allTicked() === 'tB1,tP2' && ticked('tP1') === '', allTicked());
      // 5. Tier Tie, then Untick all: the Sure ticks stay.
      reset(); ev('dupTier = "A"'); press('Tick all'); const sureSet = allTicked();
      ev('dupTier = "B"'); press('Tick all');
      ok('hidden ticks: the Sure copies stay ticked when Tier Tie ticks its own, and the line says how many are hidden', allTicked().split(',').length === sureSet.split(',').length + 2 && total() === 2 && /^6 more ticked copies are in rows the filters hide\. They are not counted and won't be removed while hidden\.$/.test(note()), `${total()} ${note()}`);
      press('Untick all');
      ok('untick all: with Tier Tie it unticks only the Tie rows; the Sure ticks stay, remembered but not counted', allTicked() === sureSet && total() === 0 && /^6 more ticked copies/.test(note()) && /Nothing selected/.test(ev('$("dupSummary").textContent')) && ev('$("recycleBtn").disabled') === true, `${allTicked()} | ${total()} | ${note()}`);
      press('Tick all'); sandbox.__exported = null; await t.exportSelected();
      ok('export: only the ticked copies of the rows the filters show (2 of the 8 ticked rows)', sandbox.__exported && sandbox.__exported.groups.length === 2 && sandbox.__exported.groups.map(g => g.id).sort().join(',') === 'tB1,tP2', sandbox.__exported ? sandbox.__exported.groups.map(g => g.id).join(',') : 'none');
      // What the user saw: Match OVERLAP + Tier Sure, with no ticked row shown.
      reset(); press('Tick all'); const fullTotal = total(); const fullText = ev('$("dupSummary").textContent'); const fullTiers = ev('$("tierSummary").textContent');
      ev('dupTier = "A"; renderView()'); const sureOnly = total();
      ok('totals follow the filters without pressing anything: Tier Sure counts the Sure copies only', sureOnly === 6 && fullTotal > sureOnly && /^6 selected/.test(ev('$("dupSummary").textContent')) && /more ticked copies are in rows the filters hide/.test(note()) && /A \(sure\)/.test(ev('$("tierSummary").textContent')) && /B \(tie\) 0 B/.test(ev('$("tierSummary").textContent')), `${fullTotal} -> ${sureOnly}: ${ev('$("dupSummary").textContent')}`);
      ev('dupRelation = "OVERLAP"; dupTier = "A"; renderView()');
      ok('Match OVERLAP + Tier Sure with no ticked row shown: Nothing selected, red button disabled, the hidden line has the full count', ev('$("dupSummary").textContent') === 'Nothing selected' && ev('$("recycleBtn").disabled') === true && ev('$("tierSummary").textContent') === '' && new RegExp('^' + fullTotal + ' more ticked copies are in rows the filters hide').test(note()), ev('$("dupSummary").textContent') + ' | ' + note());
      ev('dupRelation = "All"; dupTier = "All"; renderView()');
      ok('back to All: the full total again, no hidden line', total() === fullTotal && ev('$("dupSummary").textContent') === fullText && ev('$("tierSummary").textContent') === fullTiers && note() === '', ev('$("dupSummary").textContent'));
      ev('dupTier = "B"; renderView()'); await ev('confirmRecycle()');
      const modalB = byId.modalBox.textContent; const listed = (modalB.match(/f\d\.dat/g) || []).length;
      ok('the confirm list holds only the ticked copies of the shown rows (Tier Tie: 2), and its title says 2', listed === 2 && /move 2 items to the Recycle Bin/.test(modalB), `${listed} ${modalB.slice(0, 60)}`);
      sandbox.__exported = null; await t.exportSelected();
      ok('the CSV request holds only the shown ticked copies (Tier Tie: 2 rows)', sandbox.__exported && sandbox.__exported.groups.length === 2, sandbox.__exported ? String(sandbox.__exported.groups.length) : 'none');
      ev('dupTier = "All"; renderView()');
      ev('dupTier = "All"'); press('Untick all');
      ok('untick all: with every filter on All it unticks everything, and the hidden line goes', total() === 0 && allTicked() === '' && note() === '', note());
      // 6. A ticked keeper: Tick all never ticks the last copy.
      reset(); ev('(() => { const g = state.Duplicates.find(x => x.Id === "tA1"); dupChecks.set(key(g, g.Members[0]), true); })()'); press('Tick all');
      ok('tick all: when the keeper was ticked by hand, the other copy stays unticked', ticked('tA1') === 'f0.dat', ticked('tA1'));
      // Same book (step 22b): the sentence under the row, in the tip, and in the final summary of the removal.
      reset(); const sb = s2.Duplicates.find(x => x.Id === 'tA1'); sb.Relation = 'SAME_BOOK'; sb.Badges = ['SAME BOOK', 'ZIPPED']; sb.Members[0].Path = 'D:\\tA1\\Book.zip'; sb.Members[0].Name = 'Book.zip'; sb.Members[1].Path = 'D:\\tA1\\Book.fb2'; sb.Members[1].Name = 'Book.fb2';
      ev('dupRelation = "SAME BOOK"'); t.renderDups(); press('Tick all');
      const sbRow = content.querySelectorAll('tr').filter(r => r.className.includes('group-row') && r.textContent.includes('SAME BOOK')).slice(-1)[0];
      ok('same book: the row says that removing the unzipped copy leaves the book only as a zip', !!sbRow && sbRow.textContent.includes('Removing the unzipped copy leaves the book only as a zip.'), '');
      ok('same book: the plain copy is ticked as Sure, the zip stays', ticked('tA1') === 'Book.fb2', ticked('tA1'));
      await ev('confirmRecycle()');
      const modalText = byId.modalBox ? byId.modalBox.textContent : 'no modalBox';
      ok('same book: the final summary says the book stays only as a zip', /Book\.fb2[^\n]*\(the book stays only as a zip\)/.test(modalText), modalText.slice(-200));
      // Two zips and no unzipped copy: nothing is left only as a zip by a removal, so no sentence.
      sb.Members[1].Path = 'D:\\\\tA1\\\\Book2.zip'; sb.Members[1].Name = 'Book2.zip';
      ev('dupRelation = "SAME BOOK"; listPages.clear(); renderView()');
      const twoZip = content.querySelectorAll('tr').filter(r => r.className.includes('group-row') && r.textContent.includes('SAME BOOK'));
      const lastZip = twoZip[twoZip.length - 1];
      const tipOf = lastZip.querySelectorAll('span').filter(x => x.textContent === 'SAME BOOK').map(x => x.attrs.title || '')[0] || '';
      ok('same book: a group of two zips has no sentence under it and none in the tip', !!lastZip && !lastZip.textContent.includes('leaves the book only as a zip') && !tipOf.includes('leaves the book only as a zip') && tipOf.includes('checked byte for byte'), tipOf.slice(0, 80));
      ev('dupTier = "All"'); reset(); press('Tick all'); await ev('confirmRecycle()');
      ok('same book: two zips in the final summary: no note', !/the book stays only as a zip/.test(byId.modalBox.textContent), '');
      s2.Duplicates = saveDups; reset();
    }
    // Duplicates table columns, read from the page's own source: vertical lines, and each header over its values.
    {
      const src = pageFileText;
      ok('columns: thin vertical borders in the page line colour on the shared table style', /th\+th,td\+td\{border-left:1px solid var\(--line\)\}/.test(src), '');
      ok('columns: Tier header and cells are both centred', /td\.tier-cell,th\.tier-cell\{text-align:center\}/.test(src), '');
      ok('columns: Size header and cells are both right-aligned (th.num and td.num share .num)', /\.num\{text-align:right/.test(src) && /sortHeader\('Size', 'size', dupSort, refilter, 'num'\)/.test(src) && /h\('td', \{ class: 'num', text: bytes\(m\.Size\)/.test(src), '');
      ok('columns: Name header is indented to the file icon, like the names', /th\.name-head\{padding-left:31px\}/.test(src) && /sortHeader\('Name', 'name', dupSort, refilter, 'name-head'\)/.test(src), '');
      // That group rows stay one cell over all the columns is checked above ("group title rows span all 7 columns").
    }
    // A destination in a folder excluded from the scan (S36): allowed, with a note under its chooser and in the Review &
    // move table; none for a destination elsewhere, nor for a category left where it is.
    {
      const pics = s2.Categories.find(c => c.Name === 'Pictures');
      const kept = { Destination: pics.Destination, DestinationExcluded: pics.DestinationExcluded, Skipped: pics.Skipped, Finished: s2.Finished, Apply: s2.Apply };
      const noteRe = /In a folder excluded from this scan: the next scan with this list won't see what is moved there\./;
      const destText = () => { t.ev('view = "cat:Pictures"; listPages.clear(); renderNav(); renderView()'); return byId.content.querySelectorAll('div.dest')[0].textContent; };
      const rowText = () => { t.ev('view = "organize"; renderView()'); const row = byId.content.querySelectorAll('tr').find(r => /Pictures/.test(r.textContent)); return row ? row.textContent : ''; };
      s2.Finished = false; s2.Apply = null; pics.Destination = 'D:\\Sorted\\Pictures'; pics.Skipped = false; pics.DestinationExcluded = true;
      const inDest = destText(), inRow = rowText();
      ok('destination in an excluded folder: a note under its chooser and in the Review & move table', noteRe.test(inDest) && noteRe.test(inRow) && /D:\\Sorted\\Pictures/.test(inRow), inRow.slice(0, 160));
      pics.Skipped = true; const skippedRow = rowText();
      pics.Skipped = false; pics.DestinationExcluded = false; const elseDest = destText(), elseRow = rowText();
      ok('destination elsewhere, or a category left where it is: no such note', !noteRe.test(skippedRow) && !noteRe.test(elseDest) && !noteRe.test(elseRow), elseRow.slice(0, 160));
      pics.Destination = kept.Destination; pics.Skipped = kept.Skipped; s2.Finished = kept.Finished; s2.Apply = kept.Apply;
      if (kept.DestinationExcluded === undefined) delete pics.DestinationExcluded; else pics.DestinationExcluded = kept.DestinationExcluded;
    }
    // Review & move: the line under the intro, and the block under everything else.
    s2.Roots = [{ Path: 'C:\\', Role: 'container', AutoRole: 'container', Overridden: false, Reason: 'a whole drive', CanSwitch: false, Fixed: 'always sorted item by item', Items: 3, GroupBlocked: null, ProfileSet: null }];
    s2.MoveNote = 'A move was cut off.'; s2.Finished = false; s2.Apply = null; s2.DuplicatesOnly = true;
    t.ev('view = "organize"; renderView()');
    const kids = byId.content.children;
    const iKeep = kids.findIndex(c => c.attrs.id === 'keepOrganize'), iRoles = kids.findIndex(c => c.attrs.id === 'rootRoles'), iNote = kids.findIndex(c => c.attrs.id === 'moveNote');
    ok('review & move: the block sits under the chosen folders, the cut-off move note stays last', iKeep > iRoles && iRoles >= 0 && iNote === kids.length - 1 && iKeep === iNote - 1 && /📁 Choose folders not to move…/.test(kids[iKeep].textContent) && /✕ Clear/.test(kids[iKeep].textContent), iRoles + ' < ' + iKeep + ' < ' + iNote);
    const noteO = byId.content.querySelectorAll('p').find(p => p.attrs.id === 'jobsNoteOrganize');
    ok('review & move: one line under the intro, with a scan for duplicates only said too', !!noteO && /separate jobs/.test(noteO.textContent) && /Kept in place: C:\\Photos\./.test(noteO.textContent) && /for duplicates only/.test(noteO.textContent), noteO && noteO.textContent);
    // The DRY RUN badge on Review & move: only while nothing has been moved, so not after a cut-off move, nor once a
    // move has started (running, paused or done).
    const dryShown = () => byId.content.querySelectorAll('span.dry').length === 1;
    ok('review & move: no DRY RUN badge with a cut-off note that has no stamp (a state from before the stamp)', !dryShown(), '');
    // The note carries the ScanId of the results it was found on: no badge on those; on a new scan's results the badge
    // is back, while the note still shows below.
    s2.MoveNoteScanId = s2.ScanId; t.ev('renderView()');
    ok('review & move: no DRY RUN badge on the results a move was cut off on', !dryShown(), String(s2.ScanId));
    s2.MoveNoteScanId = 'an earlier scan'; t.ev('renderView()');
    ok('review & move: the DRY RUN badge again on a new scan\'s results, the cut-off note still below', dryShown() && byId.content.children.some(c => c.attrs.id === 'moveNote'), '');
    delete s2.MoveNoteScanId;
    s2.MoveNote = null; t.ev('renderView()');
    ok('review & move: the DRY RUN badge before any move', dryShown(), '');
    const moveAt = phase => ({ Phase: phase, Done: 1, Total: 3, Current: 'C:\\Photos', Moved: 1, Copied: 0, LeftAlone: 0, Copy: null, Pause: phase === 'paused' ? { ByUser: true } : null });
    for (const phase of ['moving', 'paused', 'done']) { s2.Apply = moveAt(phase); t.ev('renderView()'); ok('review & move: no DRY RUN badge with a move ' + phase, !dryShown(), ''); }
    s2.Apply = null; s2.Finished = true; t.ev('renderView()');
    ok('review & move: no DRY RUN badge after moving finished', !dryShown(), '');
    // A cut-off move whose record waits for a drive that is not connected: "Forget this move" by its note, only then. Its
    // confirmation names the drive and says no file is touched; declined, the organizer is asked nothing; confirmed, the
    // record goes and so does the note.
    {
      const settleForget = async () => { for (let k = 0; k < 6; k++) await new Promise(r => setTimeout(r, 0)); };
      const noteBox = () => byId.content.children.find(c => c.attrs.id === 'moveNote');
      const forgetBtn = () => { const box = noteBox(); return box ? box.querySelectorAll('button').find(b => b.textContent === 'Forget this move') : undefined; };
      s2.Finished = false; s2.MoveNote = 'A move to another drive was cut off, and the drive E:\\ is not connected now.'; s2.MoveKeptDrives = []; t.ev('renderView()');
      ok('review & move: no "Forget this move" by a note whose record waits for no drive', !!noteBox() && !forgetBtn(), '');
      s2.MoveKeptDrives = ['E:\\']; t.ev('renderView()');
      ok('review & move: "Forget this move" by the note of a record that waits for a drive', !!forgetBtn(), '');
      sandbox.__forgot = 0; sandbox.__confirmAnswer = false;
      forgetBtn().click(); await settleForget();
      ok('forget this move: the confirmation names the drive as it was when the record was read, says no file is touched, and that a drive back means the record is read instead', /Its drive E:\\ was not connected when the organizer read its record/.test(sandbox.__confirmText || '') && /If it is connected now, the record is read instead, and nothing is forgotten\./.test(sandbox.__confirmText || '') && /no file is touched, on any drive/.test(sandbox.__confirmText || ''), sandbox.__confirmText);
      ok('forget this move, declined: the organizer is asked nothing and the note stays', sandbox.__forgot === 0 && !!forgetBtn(), '');
      s2.MoveKeptDrives = ['E:\\', 'F:\\']; t.ev('renderView()');
      forgetBtn().click(); await settleForget();
      ok('forget this move: two drives are named, and neither is called not connected now', /Its drives E:\\ and F:\\ were not connected when the organizer read its record/.test(sandbox.__confirmText || '') && /If they are all connected now/.test(sandbox.__confirmText || '') && !/are not connected/.test(sandbox.__confirmText || ''), sandbox.__confirmText);
      sandbox.__confirmAnswer = true;
      forgetBtn().click(); await settleForget();
      ok('forget this move, confirmed: asked once, and the note and the button go', sandbox.__forgot === 1 && !noteBox() && /was forgotten\. No file was touched\./.test(byId.notice.textContent), byId.notice.textContent);
      delete sandbox.__confirmAnswer; delete s2.MoveKeptDrives;
    }
    s2.Finished = false; s2.MoveNote = 'A move was cut off.'; t.ev('renderView()');
    ok('the Duplicates found so far button names the step it comes with, step 4', /id="liveBtn"[^>]*title="Available shortly after step 4 \(Compare folders\) begins"/.test(pageFileText) && !/step 3 has begun comparing folders/.test(pageFileText), '');
    ok('no per-item "Never move this folder" button anywhere', !/Never move this folder/.test(js), '');
    // Fix round: a save carries the list the page loaded; a stale page is refused and nothing changes on it.
    Object.assign(t.getState(), { KeepInPlace: ['C:\\Photos'], KeepInPlaceError: null });
    sandbox.__keepPosted = undefined;
    await t.ev('saveKeep(["C:\\\\Photos", "D:\\\\Games"], state.KeepInPlace)'); await settle();
    ok('a save sends the list the page loaded with it ("base")', JSON.stringify(sandbox.__keepBase) === JSON.stringify(['C:\\Photos']) && JSON.stringify(sandbox.__keepPosted) === JSON.stringify(['C:\\Photos', 'D:\\Games']), JSON.stringify(sandbox.__keepBase));
    Object.assign(t.getState(), { KeepInPlace: ['C:\\Photos'] });
    sandbox.__keepStale = true; sandbox.__keepPosted = undefined; byId.notice.hidden = true;
    t.ev('openBrowser({ kind: "keep" }, "C:\\\\")'); await settle();
    const dKeep = boxOf(byId.driveList, 1); dKeep.checked = true; dKeep.dispatch('change');
    await t.ev('addSelected()'); await settle();
    ok('a page that loaded an older list is refused: the error shows, its list and the dialog stay', sandbox.__keepPosted === undefined && byId.notice.hidden === false && /The list changed since this page loaded\. Reload the page\./.test(byId.notice.textContent) && JSON.stringify(t.getState().KeepInPlace) === JSON.stringify(['C:\\Photos']) && byId.folderModal.hidden === false, byId.notice.textContent);
    sandbox.__keepStale = false; byId.folderModal.hidden = true;
    // The dialog keeps the list it opened with: changed elsewhere while it is open, OK is refused, nothing is dropped.
    Object.assign(t.getState(), { KeepInPlace: ['C:\\Photos'], KeepInPlaceError: null, Apply: null });
    sandbox.__keepPosted = undefined; byId.notice.hidden = true;
    t.ev('openBrowser({ kind: "keep" }, "C:\\\\")'); await settle();
    sandbox.__serverKeep = ['C:\\Photos', 'E:\\Other tab'];
    t.setState(Object.assign({}, t.getState(), { KeepInPlace: ['C:\\Photos', 'E:\\Other tab'] }));
    const dKeep2 = boxOf(byId.driveList, 1); dKeep2.checked = true; dKeep2.dispatch('change');
    await t.ev('addSelected()'); await settle();
    ok('the dialog sends the list it opened with: changed elsewhere meanwhile, OK is refused and the other change is kept', JSON.stringify(sandbox.__keepBase) === JSON.stringify(['C:\\Photos']) && sandbox.__keepPosted === undefined && /The list changed since this page loaded/.test(byId.notice.textContent) && byId.folderModal.hidden === false, JSON.stringify(sandbox.__keepBase));
    sandbox.__serverKeep = undefined; byId.folderModal.hidden = true;
    // While moving (running or paused) the list cannot change: every button off, one line, on setup and on Review & move.
    const keepOff = host => { const bs = host.querySelectorAll('button'); return bs.length >= 3 && bs.every(b => b.disabled === true); };
    const sM = t.getState(); sM.KeepInPlace = ['C:\\Photos']; sM.KeepInPlaceError = null;
    for (const phase of ['moving', 'paused']) {
      sM.Apply = { Phase: phase, Done: 0, Total: 2, Current: 'D:\\x', Moved: 0, Copied: 0, LeftAlone: 0, Pause: phase === 'paused' ? { ByUser: true, Name: 'x', Path: 'D:\\x' } : null, Copy: null, ReportPath: null, CsvPath: null };
      t.ev('renderSetup()');
      const setupOff = keepOff(byId.keepSetup) && /Finish or stop the move to change this list/.test(byId.keepSetup.textContent);
      t.ev('view = "organize"; renderView()');
      const kOrg = byId.content.querySelectorAll('div').find(d => d.attrs.id === 'keepOrganize');
      ok('while ' + phase + ': the list cannot change (setup and Review & move: ×, ✕ Clear and Choose off, with the line)', setupOff && !!kOrg && keepOff(kOrg) && /Finish or stop the move to change this list/.test(kOrg.textContent), 'setup ' + setupOff + ', organize ' + !!kOrg);
    }
    sM.Apply = null; t.ev('renderSetup()');
    ok('after the move the list can change again', !/Finish or stop the move/.test(byId.keepSetup.textContent) && byId.keepSetup.querySelectorAll('button').every(b => !b.disabled), '');
    // "Continue unfinished scan" is off while the list file is broken.
    const sU = t.getState(); const savedU = sU.Unfinished;
    sU.Unfinished = { Started: '2026-12-20 10:00', Roots: ['D:\\Games'], SavedFiles: 10, SavedAt: '2026-12-20 10:05', StepOneDone: false, OlderVersion: false };
    sU.KeepInPlaceError = 'The list of folders not to move is not valid JSON at line 1, position 2: x';
    t.ev('renderSetup()');
    const contBtn = () => byId.resumeBox.querySelectorAll('button').find(b => b.textContent === '▶ Continue unfinished scan');
    const offWhenBroken = contBtn() && contBtn().disabled === true;
    sU.KeepInPlaceError = null; t.ev('renderSetup()');
    ok('"Continue unfinished scan" is off while the list file is broken, on again once fixed', offWhenBroken && contBtn().disabled === false, 'broken: ' + offWhenBroken);
    sU.Unfinished = savedU;
    // Live duplicates while step 4 runs, for reading only: no tick box, no remove button, nothing "removed so far"; a
    // copy in a kept folder has the badge.
    sandbox.__live = { Total: 1, ExtraBytes: 8192, Groups: [{ Id: 'H1', Category: 'Pictures', Size: 4096, Members: [
      { Path: 'C:\\Photos\\a.jpg', Name: 'a.jpg', Location: 'C:\\Photos', Size: 4096, Modified: '2026-01-01 10:00', Keep: true, LockReason: null, KeptIn: 'C:\\Photos', Note: null },
      { Path: 'C:\\Photos\\b\\a.jpg', Name: 'a.jpg', Location: 'C:\\Photos\\b', Size: 4096, Modified: '2026-01-01 10:00', Keep: false, LockReason: null, KeptIn: 'C:\\Photos', Note: null },
      { Path: 'D:\\Loose\\a.jpg', Name: 'a.jpg', Location: 'D:\\Loose', Size: 4096, Modified: '2026-02-01 10:00', Keep: false, LockReason: null, KeptIn: '', Note: null }] }] };
    byId.liveCat = byId.liveCat || document.getElementById('liveCat'); Object.defineProperty(byId.liveCat, 'options', { get() { return this.children; }, configurable: true });
    await t.ev('loadLive(true)'); await settle();
    const liveRows = byId.liveBody.querySelectorAll('tr').filter(r => !r.className.includes('group-row'));
    const badges = liveRows.map(r => r.textContent.includes('📌 in a folder you keep in place'));
    const liveHeads = byId.liveHead.querySelectorAll('th').map(x => x.textContent.replace(/[▲▼ ]+$/, ''));
    ok('live duplicates: for reading only, with no tick box and no Remove column', liveRows.length === 3 && byId.liveBody.querySelectorAll('input').length === 0 && liveHeads.join(',') === 'Name,Location,Size,Modified', liveHeads.join(','));
    ok('live duplicates: no remove button, no "removed so far" and no live removal request in the page', !/id="liveRemove"|id="liveSel"|\/api\/live-remove|removed so far|Move ticked to Recycle Bin/.test(pageFileText) && /^1 group · /.test(byId.liveInfo.textContent), byId.liveInfo.textContent);
    ok('live duplicates: copies in a kept folder have the 📌 badge, the other not', JSON.stringify(badges) === '[true,true,false]', JSON.stringify(badges));
    s2.MoveNote = null; s2.DuplicatesOnly = false;
    }
    const box = t.treeNode('Z:\\big');
    await new Promise(r => setTimeout(r, 0)); await null; await null; await null;
    setImmediate(() => {
      const count = () => box.children.filter(c => c.className === 'tree-item').length;
      const more = () => box.children.find(c => c.tagName === 'BUTTON');
      const first = count(); more().dispatch('click', { target: more() });
      const second = count(); more().dispatch('click', { target: more() });
      const third = count();
      ok('folder listing: every entry, 500 at a time', first === 500 && second === 1000 && third === 1234 && !more(), `${first} -> ${second} -> ${third}`);
      testersBar().then(excludedTree).then(notFullyReadRows).then(syncedRows).then(oneDriveAndIcon).then(ticksShared).then(sleepAndQuit).catch(e => console.log('FAIL  exception: ' + e.stack));
    });
  } catch (e) { console.log('FAIL  exception: ' + e.stack); }
}, 50);

// ---------- The testers' bar (2.0-beta.5): on the first and the scanning screen only when there is something to send ----------
async function testersBar() {
  const st = t.getState(), bar = document.getElementById('testingBar'), nav = document.getElementById('nav');
  const ids = ['setup', 'scanning', 'results', 'newScanBtn', 'testingBar'];
  const keep = { worth: st.TestingWorth, zip: st.TestingZip, hidden: ids.map(id => document.getElementById(id).hidden) };
  const what = 'Packs the logs of this and earlier runs, the settings and any scan results into one zip for you to send. Folder and file names become codes; nothing is sent by itself.';
  const tip = 'For testers: packs the logs, the settings, the scan report and results, and facts about this computer into one zip to send us. The names of your folders and files are replaced by codes.';
  const button = el => el.querySelectorAll('button').find(b => /Collect testing data/.test(b.textContent));
  const lines = el => el.querySelectorAll('.testing-what').map(x => x.textContent);
  st.TestingZip = null;
  // A very first start: nothing to send, so neither screen has the bar: no button, no "For testers:".
  st.TestingWorth = false; t.ev("showScreen('setup')");
  ok('first screen, nothing to send yet: no testers bar at all', bar.hidden === true && bar.children.length === 0 && !/For testers/.test(bar.textContent), bar.textContent);
  t.ev("showScreen('scanning')");
  ok('scanning screen, nothing to send: no bar either', bar.hidden === true && bar.children.length === 0, '');
  // Something to send: the bar with its words, the button as before, and one line under the buttons.
  st.TestingWorth = true; t.ev("showScreen('setup')");
  const b1 = button(bar);
  ok('something to send: "For testers:", the button and the line under it', bar.hidden === false && /^For testers:/.test(bar.textContent) && !!b1 && !b1.disabled && JSON.stringify(lines(bar)) === JSON.stringify([what]), JSON.stringify(lines(bar)));
  ok('the button keeps its tooltip', !!b1 && b1.attrs.title === tip, b1 ? b1.attrs.title : '');
  const order = bar.children.map(c => c.className || c.tagName);
  ok('the line comes right under the buttons, as a muted small note', order.indexOf('nav-note testing-what') === order.indexOf('testing-actions') + 1, order.join(' | '));
  t.ev("showScreen('scanning')");
  ok('scanning screen with something to send: the bar too', bar.hidden === false && !!button(bar), '');
  // Results: no bar; the button stays in the list under Save scan, with the line, whatever there is to send.
  st.TestingWorth = false; t.ev("showScreen('results'); renderNav()");
  const navOrder = nav.children.map(c => c.className);
  const testingRow = nav.children.findIndex(c => !!button(c));
  ok('results: no bar; the button and the line in the list, as before plus the line', bar.hidden === true && !!button(nav) && JSON.stringify(lines(nav)) === JSON.stringify([what]) && navOrder.indexOf('nav-note testing-what') === testingRow + 1,
    `bar hidden ${bar.hidden}, button ${!!button(nav)}, lines ${lines(nav).length}, row ${testingRow}, line at ${navOrder.indexOf('nav-note testing-what')}; ` + navOrder.slice(-3).join(' | '));
  // After collecting: the line, then where the zip is.
  st.TestingZip = { Path: 'C:\\org\\Reports\\Testing data\\Testing-data-20261226-120000.zip', Folder: 'C:\\org\\Reports\\Testing data', KeyPath: 'C:\\org\\Reports\\Testing data\\Testing-data-20261226-120000 - KEY, keep it, do not send.txt', Bytes: 2048 };
  st.TestingWorth = true; t.ev("showScreen('setup')");
  const notes = bar.children.filter(c => /nav-note/.test(c.className)).map(c => c.className);
  ok('after collecting: the line, then where the zip is', JSON.stringify(notes) === JSON.stringify(['nav-note testing-what', 'nav-note testing-note']), JSON.stringify(notes));
  st.TestingZip = null;
  // Kept current: a ping that says there is something to send now (a warning was logged) shows the bar.
  st.TestingWorth = false; t.ev("showScreen('setup')");
  const ping = [...sandbox.__intervals.values()].find(x => x.ms === 10000);
  sandbox.__pingWorth = true; await ping.f();
  ok('a ping that says there is something to send shows the bar', bar.hidden === false && !!button(bar) && st.TestingWorth === true, '');
  sandbox.__pingWorth = undefined; await ping.f();
  ok('a ping without the flag changes nothing', bar.hidden === false && st.TestingWorth === true, '');
  // An error of the page itself: the bar shows, after the error; the error goes with the testing data as before.
  st.TestingWorth = false; t.ev("showScreen('setup')");
  const hiddenBefore = bar.hidden;
  const before = new Set(sandbox.__timeouts.keys());
  for (const f of ((sandbox.__winListeners || {}).error || [])) f({ message: 'stand-in: x is undefined', lineno: 12 });
  const later = [...sandbox.__timeouts.entries()].filter(([id, x]) => !before.has(id) && x.ms === 0);
  ok('a page error does not show the bar inside the error, only after it', hiddenBefore === true && bar.hidden === true && later.length === 1, String(later.length));
  for (const [id, x] of later) { sandbox.__timeouts.delete(id); x.f(); }
  ok('then the bar shows', bar.hidden === false && !!button(bar), '');
  ok('the page error still goes with the testing data', /stand-in: x is undefined \(line 12\)$/.test(t.ev('browserFacts().PageErrors[0]')), t.ev('browserFacts().PageErrors[0]'));
  t.ev('pageErrors.length = 0');
  st.TestingWorth = keep.worth; st.TestingZip = keep.zip;
  ids.forEach((id, i) => { document.getElementById(id).hidden = keep.hidden[i]; });
  if (keep.hidden[4]) bar.replaceChildren();
}

// ---------- Notices with a button, Prevent sleep, Quit and a closed console window (last: Quit ends the page) ----------
async function sleepAndQuit() {
  const settle = async () => { for (let k = 0; k < 6; k++) await new Promise(r => setTimeout(r, 0)); };
  const pageText = fs.readFileSync(process.env.PAGE_FILE, 'utf8');
  const notice = byId.notice, hideTimers = () => [...sandbox.__timeouts.values()].filter(x => x.ms === 7000);
  // Notices: one with a button stays until the next notice or a click; one without goes after 7 s, as before.
  t.ev("notify('Exported 2 rows to C:\\\\a\\\\long\\\\path.csv', 'info', { text: '📂 Open folder', onclick: () => {} })");
  ok('a notice with a button does not hide by itself', !notice.hidden && hideTimers().length === 0 && notice.querySelectorAll('button').length === 1, String(hideTimers().length));
  notice.click();
  ok('clicking it (or its button) hides it', notice.hidden === true, '');
  t.ev("notify('plain')");
  const plainTimers = hideTimers();
  ok('a notice without a button still hides after 7 s', !notice.hidden && plainTimers.length === 1 && !notice.querySelectorAll('button').length, String(plainTimers.length));
  notice.click();
  ok('clicking a notice without a button leaves it, as before', notice.hidden === false, '');
  plainTimers[0].f();
  ok('its timer hides it', notice.hidden === true, '');
  // The switch: in the top bar before Quit, a switch for screen readers too.
  ok('Prevent sleep sits in the top bar before New scan and Quit, as a switch', /<span class="spacer"><\/span><span id="sleepNote" hidden>keeping the PC awake<\/span><button id="sleepBtn" type="button" class="switch" role="switch" aria-checked="false" disabled><span class="knob" aria-hidden="true"><\/span>Prevent sleep<\/button><button id="newScanBtn" type="button" hidden>New scan<\/button><button id="quitBtn"/.test(pageText), '');
  const sb = document.getElementById('sleepBtn'), note = document.getElementById('sleepNote');
  const S = o => Object.assign({ On: false, Active: false, Work: '', Paused: false, OnContinue: false, Auto: true, Available: true }, o);
  t.ev('renderSleep(' + JSON.stringify(S({})) + ')');
  ok('nothing running: off, cannot be clicked, says it turns on by itself', sb.getAttribute('aria-checked') === 'false' && sb.disabled === true && note.hidden === true
    && sb.title.startsWith('Stops the PC from going to sleep by itself while the organizer works. You can still put it to sleep from Start.\n') && /turns on by itself when a scan, a move or a removal starts/.test(sb.title), sb.title);
  t.ev('renderSleep(' + JSON.stringify(S({ Auto: false })) + ')');
  ok('with KeepAwakeWhileScanning false it says each run starts off', /starts off for each scan, move or removal \(KeepAwakeWhileScanning is false/.test(sb.title), sb.title);
  t.ev('renderSleep(' + JSON.stringify(S({ On: true, Active: true, Work: 'scan' })) + ')');
  ok('a scan running: on, can be clicked, "keeping the PC awake" shows', sb.getAttribute('aria-checked') === 'true' && sb.disabled === false && note.hidden === false && /On: the PC stays awake until this scan ends or pauses/.test(sb.title), sb.title);
  sandbox.__sleepPosted = null; sb.click(); await settle();
  ok('a click turns it off: the organizer is asked, and the switch and the note follow its answer', sandbox.__sleepPosted && sandbox.__sleepPosted.on === false && sb.getAttribute('aria-checked') === 'false' && note.hidden === true, JSON.stringify(sandbox.__sleepPosted));
  t.ev('renderSleep(' + JSON.stringify(S({ Work: 'move', Paused: true, OnContinue: true })) + ')');
  ok('a move paused: off, cannot be clicked, says it comes on again', sb.getAttribute('aria-checked') === 'false' && sb.disabled === true && /The move is paused, so the PC may go to sleep\. It comes on again when you continue\./.test(sb.title), sb.title);
  t.ev('renderSleep(' + JSON.stringify(S({ Work: 'removal', Paused: false, Available: false })) + ')');
  ok('not available on this PC: cannot be clicked, says why', sb.disabled === true && /Not available/.test(sb.title), sb.title);
  // The status the page polls carries the switch.
  sandbox.__applyStatus = { Phase: 'moving', Done: 0, Total: 3, PreventSleep: S({ On: true, Active: true, Work: 'move' }) };
  await t.ev('pollApply()');
  ok('the status of a move the page polls updates the switch', sb.getAttribute('aria-checked') === 'true' && note.hidden === false, '');
  sandbox.__applyStatus = null;
  // The dialog shown while duplicates are removed covers the top bar: it has its own switch.
  // Read before its first await: the stand-in organizer answers the removal with nothing, so the dialog closes again.
  const removing = t.ev('doRecycle([])');
  const modalSwitch = byId.modalBox.querySelectorAll('button').find(b => b.attrs.id === 'sleepBtnModal');
  await removing; await settle();
  ok('the removing dialog has its own Prevent sleep switch', !!modalSwitch && modalSwitch.attrs.role === 'switch' && /Prevent sleep/.test(modalSwitch.textContent), byId.modalBox.textContent.slice(0, 120));
  if (modalSwitch) { byId.sleepBtnModal = modalSwitch; t.ev('renderSleep(' + JSON.stringify(S({ On: true, Active: true, Work: 'removal' })) + ')'); }
  ok('both switches show the same', modalSwitch && modalSwitch.getAttribute('aria-checked') === 'true' && modalSwitch.disabled === false && sb.getAttribute('aria-checked') === 'true', '');
  // Pings: the answer updates the switch; one without an answer changes nothing; two in a row show "no longer running".
  const ping = [...sandbox.__intervals.values()].find(x => x.ms === 10000);
  ok('the page pings every 10 s', !!ping, '');
  sandbox.__pingSleep = S({}); await ping.f();
  ok('a ping answer updates the switch', sb.getAttribute('aria-checked') === 'false' && note.hidden === true, '');
  // Quit (2.0-beta.7): a dialog of the page, no browser confirm. Its question says what happens to the work under way;
  // the box "Also remove the organizer from this PC" is off, and unavailable until /api/removal-check says it may be offered.
  const box = byId.modalBox;
  const inDialog = id => box.querySelectorAll('input').find(x => x.attrs.id === id);
  const dialogButton = label => box.querySelectorAll('button').find(b => b.textContent === label);
  const primary = () => box.querySelector('.modal-actions button.primary');
  const shown = el => !!el && (el.hidden === undefined ? !('hidden' in el.attrs) : !el.hidden);
  const muted = () => box.children.filter(c => c.className === 'muted small').map(c => c.textContent).filter(Boolean);
  const what = () => box.children.find(c => c.className === 'amber-box small');
  const folder = 'C:\\Test\\File-Organizer-v2-main\\File-Organizer-v2-main';
  const offer = o => Object.assign({ Available: false, Reasons: [], Folder: folder, Unknown: [], NeedsNoData: false, Real: folder }, o);
  sandbox.__offerFor = p => p.noData ? offer({ Available: true, Unknown: ['notes.txt'] }) : offer({ Reasons: ['No verified copy of the testing data was saved.'], NeedsNoData: true });
  sandbox.__confirmText = undefined;
  const quitTexts = {};
  for (const w of ['scan', 'move', 'removal', '']) {
    t.ev('renderSleep(' + JSON.stringify(S({ Work: w, On: !!w, Active: !!w })) + ')'); byId.quitBtn.click(); await settle();
    quitTexts[w || 'none'] = (box.querySelectorAll('p')[0] || { textContent: '' }).textContent;
    if (w === '') ok('Quit opens the page\'s own dialog "Quit", with Cancel and Quit (no browser confirm)', byId.modal.hidden === false && box.querySelectorAll('h2')[0].textContent === 'Quit' && !!dialogButton('Cancel') && !!primary() && sandbox.__confirmText === undefined, '');
    dialogButton('Cancel').click(); await settle();
  }
  ok('Quit during a scan says it stops and is saved for Continue', /^Close the organizer\? The scan stops here\. What it has checked is saved, and “▶ Continue unfinished scan” goes on from there next time\.$/.test(quitTexts.scan), quitTexts.scan);
  ok('Quit during a move says what stays where', /^Close the organizer\? Moving stops: the item under way stays where it was/.test(quitTexts.move) && /its original is not touched/.test(quitTexts.move), quitTexts.move);
  ok('Quit during a removal says nothing more goes', /^Close the organizer\? Removing duplicates stops: nothing more goes to the Recycle Bin/.test(quitTexts.removal), quitTexts.removal);
  ok('Quit with nothing running asks as before', quitTexts.none === 'Close the organizer? Nothing else will be changed.', quitTexts.none);
  ok('Quit not confirmed: nothing is closed', !sandbox.__quit && byId.modal.hidden === true && document.body.textContent !== 'The organizer is closed. You can close this tab.', '');
  // The box and the tick "I don't need the testing data": the page asks the organizer when the dialog opens and when the tick changes.
  sandbox.__removalChecks = [];
  byId.quitBtn.click(); await settle();
  const removeBox = inDialog('removeBox'), noDataBox = inDialog('noDataBox');
  const noDataRow = noDataBox && noDataBox.parent;
  ok('Quit dialog: /api/removal-check is asked once when it opens, without "I don\'t need the testing data"', sandbox.__removalChecks.length === 1 && sandbox.__removalChecks[0].noData === false, JSON.stringify(sandbox.__removalChecks));
  ok('Quit dialog: the box "Also remove the organizer from this PC" is there, off and unavailable while the organizer says no', !!removeBox && removeBox.disabled === true && !removeBox.checked && /Also remove the organizer from this PC$/.test(removeBox.parent.textContent), '');
  ok('Quit dialog: it says why removing is not offered', muted().includes('Removing the organizer is not offered now: No verified copy of the testing data was saved.'), JSON.stringify(muted()));
  ok('Quit dialog: the tick "I don\'t need the testing data" shows when the testing data is what is missing', shown(noDataRow) && /I don’t need the testing data$/.test(noDataRow.textContent) && !noDataBox.checked, noDataRow ? noDataRow.textContent : 'none');
  ok('Quit dialog: the button says Quit, and nothing says what would be deleted', primary().textContent === 'Quit' && !shown(what()), primary().textContent);
  noDataBox.checked = true; noDataBox.dispatch('change'); await settle();
  ok('ticking "I don\'t need the testing data" asks again, with noData', sandbox.__removalChecks.length === 2 && sandbox.__removalChecks[1].noData === true, JSON.stringify(sandbox.__removalChecks));
  ok('then the box can be ticked, and the reason is gone', removeBox.disabled === false && !muted().some(x => /not offered now/.test(x)) && shown(noDataRow), JSON.stringify(muted()));
  ok('items that are not the organizer\'s own are named: they stay, and so does the folder', muted().includes('These items are not the organizer’s own and stay, so the folder stays too: notes.txt'), JSON.stringify(muted()));
  removeBox.checked = true; removeBox.dispatch('change'); await settle();
  ok('box ticked: the dialog says the folder goes for good, not to the Recycle Bin, and what stays', shown(what()) && what().textContent === 'Permanently deletes this folder from this PC: ' + folder + ' (not to the Recycle Bin, so it cannot be undone). Only the organizer’s own files are deleted; anything of yours in it stays. You said you do not need the testing data. The ZIP you downloaded is not touched.', what() ? what().textContent : 'none');
  ok('box ticked: the button says "Quit and remove"', primary().textContent === 'Quit and remove', primary().textContent);
  noDataBox.checked = false; noDataBox.dispatch('change'); await settle();
  ok('when the organizer says no again, the box is unticked and unavailable, and the button says Quit', sandbox.__removalChecks.length === 3 && removeBox.disabled === true && removeBox.checked === false && !shown(what()) && primary().textContent === 'Quit', primary().textContent);
  sandbox.__offerFor = () => offer({ Folder: 'C:\\Test\\OneDrive\\File-Organizer-v2-main', Reasons: ['This folder is in OneDrive. The organizer does not remove folders that OneDrive keeps; delete it by hand.'] });
  noDataBox.dispatch('change'); await settle();
  ok('a folder in OneDrive: not offered, with the reason, and no "I don\'t need the testing data" tick', removeBox.disabled === true && muted().includes('Removing the organizer is not offered now: This folder is in OneDrive. The organizer does not remove folders that OneDrive keeps; delete it by hand.') && !shown(noDataRow), JSON.stringify(muted()));
  // Quit and remove, refused by the organizer (it could not start the remover): the page stays open and says why.
  sandbox.__offerFor = () => offer({ Available: true });
  noDataBox.checked = true; noDataBox.dispatch('change'); await settle();
  removeBox.checked = true; removeBox.dispatch('change'); await settle();
  sandbox.__quitError = 'The organizer was not removed and is still open: the remover could not be started (stand-in)';
  primary().click(); await settle();
  ok('Quit and remove refused: the page stays open and says why', t.ev('closed') === false && !sandbox.__quit && document.body.textContent !== 'The organizer is closed. You can close this tab.' && byId.notice.textContent === sandbox.__quitError && sandbox.__quitPayload.remove === true && sandbox.__quitPayload.noData === true, byId.notice.textContent);
  sandbox.__quitError = null;
  // Quit confirmed, the box off: the organizer is told, every timer stops, the page is replaced by a message, and closing the tab is tried.
  const pingF = ping.f;
  t.ev("notify('pending')"); t.ev('ensurePolling(); ensureApplyPolling()');
  byId.quitBtn.click(); await settle();
  primary().click(); await settle();
  ok('Quit with the box off: the organizer is told to quit, not to remove', !!sandbox.__quitPayload && sandbox.__quitPayload.remove === false, JSON.stringify(sandbox.__quitPayload));
  const live = [...sandbox.__intervals.values()].map(x => x.ms);
  ok('after Quit: the page says it is closed and nothing on it can be clicked', sandbox.__quit === 1 && document.body.textContent === 'The organizer is closed. You can close this tab.' && document.body.querySelectorAll('button').length === 0, document.body.textContent);
  ok('after Quit: every timer is stopped (poll, move status, ping, notice)', !live.includes(500) && !live.includes(700) && !live.includes(10000) && hideTimers().length === 0, JSON.stringify(live));
  ok('after Quit: closing the tab is tried', sandbox.__winClosed === 1, '');
  ok('after Quit: the page asks the organizer nothing more', (await t.api('/api/state').then(() => 'asked', e => e.message)) === 'The organizer is closed.', '');
  // A closed console window (the same page, opened again for this check): two pings in a row without an answer.
  t.ev('closed = false; pingFailures = 0');
  byId.fatalBox.hidden = true;
  sandbox.__pingFail = true; await pingF();
  sandbox.__pingFail = false; sandbox.__pingSleep = S({}); await pingF();
  sandbox.__pingFail = true; await pingF();
  ok('one ping without an answer, or two apart, changes nothing', document.body.textContent === 'The organizer is closed. You can close this tab.', document.body.textContent);
  await pingF();
  ok('two pings in a row without an answer: "no longer running", nothing to click', /^The organizer is no longer running \(its window was closed, or it stopped by itself after a while with no sign of this page\)\. You can close this tab\. To go on, start it again with Start File Organizer\.$/.test(document.body.textContent)
    && document.body.querySelectorAll('button').length === 0 && t.ev('closed') === true, document.body.textContent);
  // With the settings error box shown, its text stays under the message.
  t.ev('closed = false; pingFailures = 0'); byId.fatalBox.hidden = false; byId.fatalBox.textContent = '⛔ line 2, position 25: a stray comma';
  await pingF(); await pingF();
  ok('a settings error stays readable under "no longer running"', /no longer running/.test(document.body.textContent) && /a stray comma$/.test(document.body.textContent), document.body.textContent.slice(-60));
  // Quit and remove, accepted (the same page, opened again for this check): the organizer is told to remove, and the page says so.
  t.ev('closed = false; pingFailures = 0'); byId.fatalBox.hidden = true;
  sandbox.__offerFor = () => offer({ Available: true });
  byId.quitBtn.click(); await settle();
  const lastBox = inDialog('removeBox'); lastBox.checked = true; lastBox.dispatch('change'); await settle();
  const whatText = what() ? what().textContent : '';
  primary().click(); await settle();
  ok('box ticked without "I don\'t need the testing data": the dialog says the copy of the testing data stays', /The verified copy of the testing data stays where it was saved\. The ZIP you downloaded is not touched\.$/.test(whatText), whatText.slice(-120));
  ok('Quit and remove: the organizer is told to remove, and the page says it is being removed', sandbox.__quitPayload.remove === true && sandbox.__quitPayload.noData === false && document.body.textContent === 'The organizer is closed and is being removed from this PC. You can close this tab.' && t.ev('closed') === true, document.body.textContent);
}

// ---------- Rows whose copies are all in cloud sync roots (2.0-beta.7): a line under the total, and one under the row ----------
// The results tree: a folder excluded from the scan is shown as such, with nothing to open (S36, Q75).
async function excludedTree() {
  sandbox.__listReply = { Dirs: [{ Name: 'Steam', Path: 'Z:\\big\\Steam', Size: null, Count: null, Excluded: true }, { Name: 'Photos', Path: 'Z:\\big\\Photos', Size: 10, Count: 1, Excluded: false }], Files: [] };
  const box = t.treeNode('Z:\\big');
  for (let k = 0; k < 6; k++) await new Promise(r => setTimeout(r, 0));
  sandbox.__listReply = null;
  const items = box.children.filter(c => c.className === 'tree-item');
  const steam = items.find(r => /Steam/.test(r.textContent)), photos = items.find(r => /Photos/.test(r.textContent));
  const buttons = r => r ? r.querySelectorAll('button').length : -1;
  ok('results tree: an excluded folder says so and cannot be opened; the others can', !!steam && /excluded from this scan: not listed/.test(steam.textContent) && buttons(steam) === 0 && buttons(photos) === 1 && !/excluded/.test(photos.textContent), steam ? steam.textContent : 'none');
}
// A folder the scan did not read fully (NotFullyRead): its row's words say "as far as the scan read", never "fully
// inside" or "either can stay"; without the flag (and in results saved before, which have none) the words as before.
async function notFullyReadRows() {
  const text = nodes => [].concat(nodes).map(n => (n && n.textContent) || '').join('');
  const title = g => text(t.ev('groupTitle')(g));
  const both = g => t.ev('onlyBothList')(g, g.Members[0], g.Members[1]).textContent;
  // Rows of their own (the checks before change the state's rows), shaped as the organizer sends them.
  const m = (name, role) => ({ Name: name, Role: role, Path: 'Z:\\' + name, Location: 'Z:\\' });
  const ident = { Id: 'nf1', Kind: 'folders', Relation: 'IDENTICAL', FileCount: 3, Size: 150000, Tie: false, Members: [m('Wedding photos 2019', 'copy'), m('New folder (2)', 'copy')] };
  const same = { Id: 'nf2', Kind: 'folders', Relation: 'SAME_CONTENT', FileCount: 3, Size: 150000, Tie: false, Members: [m('Album renamed', 'copy'), m('Album', 'copy')] };
  const inside = { Id: 'nf3', Kind: 'contained', Relation: 'INSIDE', Full: true, Pct: 100, PctB: 66, OnlyInBCount: 2, FileCount: 4, Size: 200000, Tie: false, Members: [m('Lecture notes', 'inside'), m('Lecture notes full', 'container')] };
  const words = () => [title(ident), title(same), title(inside), (inside.Relation = 'SAME_FILES', title(inside)), (inside.Relation = 'INSIDE', both(ident)), both(same)];
  const off = words();
  ident.NotFullyRead = 1; same.NotFullyRead = 2; inside.NotFullyRead = 1;
  const on = words();
  delete ident.NotFullyRead; delete same.NotFullyRead; delete inside.NotFullyRead;
  ok('not fully read: without the flag, the row words as before',
    off[0].startsWith('📁 Identical folders: “Wedding photos 2019” = “New folder (2)” · ') && off[1].startsWith('📁 Same content, different inner names: “Album renamed” ≈ “Album” · ')
      && off[2].startsWith('📁 “Lecture notes” is fully inside “Lecture notes full” · ') && off[3].startsWith('📁 “Lecture notes” has the same files, arranged differently, as “Lecture notes full” · ')
      && off[4] === 'Nothing is only in one of them: the copies hold the same files, so either can stay.' && off[5] === 'Nothing is only in one of them: the same files are in both, some under other names.', off.join(' / '));
  ok('not fully read: with it, "as far as the scan read", "inside" for "fully inside", and the folder not read fully stays (one, or two)',
    on[0].startsWith('📁 Identical folders, as far as the scan read: “Wedding photos 2019” = “New folder (2)” · ') && on[1].startsWith('📁 Same content, different inner names, as far as the scan read: “Album renamed” ≈ “Album” · ')
      && on[2].startsWith('📁 “Lecture notes” is inside “Lecture notes full”, as far as the scan read · ') && on[3].startsWith('📁 “Lecture notes” has the same files, arranged differently, as “Lecture notes full”, as far as the scan read · ')
      && on[4] === 'Nothing the scan read is only in one of them; the folder it didn’t read fully stays (🔒)' && on[5] === 'Nothing the scan read is only in one of them: the same files are in both, some under other names; the folders it didn’t read fully stay (🔒)'
      && !on.some(s => /fully inside|either can stay/.test(s)), on.join(' / '));
}
async function syncedRows() {
  const st = t.getState(), nav = byId.nav, content = byId.content;
  const keep = { summary: st.DupSummary, view: t.ev('view') };
  const dupsItem = () => nav.children.find(c => /Duplicates/.test(c.textContent) && /to free|none found/.test(c.textContent));
  const line = () => nav.children.find(c => c.attrs.id === 'syncedNote');
  const gib = 3 * 1073741824;
  st.DupSummary = Object.assign({}, keep.summary, { SyncedRows: 2, SyncedBytes: gib });
  t.ev('view = "dups"; renderNav()');
  const want = '☁ Not counted above: ' + t.ev('bytes(' + gib + ')') + ' in 2 rows whose copies are all in OneDrive or another synced folder. Delete those extra copies in the provider.';
  ok('synced rows: a line right under the Duplicates total, with their space and how many rows', !!line() && nav.children.indexOf(line()) === nav.children.indexOf(dupsItem()) + 1 && line().textContent === want && line().className === 'nav-note', line() ? line().textContent : 'no line');
  ok('synced rows: "up to … to free" stays the space the organizer can free', !!dupsItem() && dupsItem().textContent.includes('up to ' + t.ev('bytes(' + Number(st.DupSummary.WastedBytes) + ')') + ' to free'), dupsItem() ? dupsItem().textContent : 'none');
  st.DupSummary = Object.assign({}, keep.summary, { SyncedRows: 1, SyncedBytes: 4096 }); t.ev('renderNav()');
  ok('synced rows: one row is "1 row"', !!line() && / in 1 row whose copies /.test(line().textContent), line() ? line().textContent : 'no line');
  st.DupSummary = Object.assign({}, keep.summary, { SyncedRows: 0, SyncedBytes: 0 }); t.ev('renderNav()');
  const noneZero = !line();
  st.DupSummary = Object.assign({}, keep.summary); delete st.DupSummary.SyncedRows; delete st.DupSummary.SyncedBytes; t.ev('renderNav()');
  ok('synced rows: no line when there are none, or in results saved before', noneZero && !line(), '');
  // The left list: Duplicates and Needs review under a heading of their own, then Categories as before.
  const heads = () => nav.children.filter(c => c.className === 'nav-heading').map(c => c.textContent);
  const askItem = () => nav.children.find(c => /Needs review/.test(c.textContent));
  const keepAsk = st.AskCount;
  st.AskCount = 2; t.ev('renderNav()');
  const iHead = nav.children.findIndex(c => c.className === 'nav-heading' && c.textContent === 'Needs your attention');
  const iCats = nav.children.findIndex(c => c.className === 'nav-heading' && c.textContent === 'Categories');
  ok('left list: "Needs your attention" heads Duplicates and Needs review, before Categories', iHead === 0 && nav.children.indexOf(dupsItem()) === 1 && nav.children.indexOf(askItem()) > 1 && nav.children.indexOf(askItem()) < iCats && JSON.stringify(heads()) === JSON.stringify(['Needs your attention', 'Categories', 'Finish']), JSON.stringify(heads()));
  // "Needs review" (named "Needs your choice" before): the item, its view, its empty text and the reminder before moving.
  ok('Needs review: the item says "folders to review" under it, and no "Needs your choice" is left on the page', /Needs review/.test(askItem().textContent) && /folders to review/.test(askItem().textContent) && !/your choice before|Needs your choice|Decide now|folders to decide|unclear folders/.test(fs.readFileSync(process.env.PAGE_FILE, 'utf8')), askItem().textContent);
  const keepItems = st.Items, viewBefore = t.ev('view');
  st.Items = keepItems.filter(i => i.Status !== 'ask').concat([{ Id: 'nr1', Name: 'Old stuff', Path: 'D:\\Old stuff', Location: 'D:\\', IsDirectory: true, Size: 10, FileCount: 2, Modified: '2026-12-01', Category: 'Documents', AutoCategory: 'Documents', Overridden: false, Score: 40, Sure: false, Reasons: [], Choices: [], Status: 'ask' }]);
  t.ev("view = 'ask'; renderView()");
  const askHead = () => (content.querySelectorAll('h2')[0] || {}).textContent;
  const withOne = askHead();
  st.Items = keepItems.filter(i => i.Status !== 'ask'); t.ev('renderView()');
  const emptyText = (content.querySelectorAll('div').find(d => d.className === 'empty') || {}).textContent;
  ok('Needs review: its heading, and "Nothing left to review" when none is left', withOne === '❓ Needs review' && askHead() === '❓ Needs review' && emptyText === 'Nothing left to review. ✔', `${withOne} | ${emptyText}`);
  st.Items = keepItems;
  t.ev("view = 'organize'; renderView()");
  const reminder = content.querySelectorAll('div').find(d => d.className === 'amber-box' && /before moving/.test(d.textContent));
  const reviewNow = reminder ? reminder.querySelectorAll('button').find(b => b.textContent === 'Review now') : null;
  if (reviewNow) reviewNow.click();
  ok('Review & move: "2 folders still need review before moving." and "Review now" opens Needs review', !!reminder && reminder.textContent.startsWith('❓ 2 folders still need review before moving. ') && !!reviewNow && t.ev('view') === 'ask', reminder ? reminder.textContent : 'no reminder');
  t.ev('view = ' + JSON.stringify(viewBefore) + '; renderNav(); renderView()');
  st.AskCount = 0; t.ev('renderNav()');
  ok('left list: the heading stays over Duplicates when nothing needs a choice', nav.children[0].textContent === 'Needs your attention' && !askItem() && nav.children.indexOf(dupsItem()) === 1, JSON.stringify(heads()));
  st.AskCount = keepAsk; t.ev('renderNav()');
  // The line under a row whose copies are all synced.
  const g = st.Duplicates.find(x => !x.ParentId && x.Kind === 'folders' && !x.Between);
  const sync = 'Every copy is in the OneDrive sync root, so the organizer removes none of them: delete the extra copies in OneDrive itself, and OneDrive syncs the deletion to your other devices.';
  g.SyncNote = sync;
  t.setFilters('All', 'All'); t.setTierUnit('All', 'All'); t.ev('listPages.clear(); renderView()');
  const rows = content.querySelectorAll('tr').filter(r => r.className.includes('group-row') && r.textContent.includes('☁ '));
  ok('synced row: the line under its title says where to delete the extra copies, and only that row has one', rows.length === 1 && rows[0].textContent.includes('☁ ' + sync), String(rows.length));
  delete g.SyncNote;
  st.DupSummary = keep.summary; t.ev('view = ' + JSON.stringify(keep.view) + '; listPages.clear(); renderNav(); renderView()');
}

// ---------- The organizer's folder in OneDrive: an amber box until "Got it"; and no favicon request ----------
async function oneDriveAndIcon() {
  const st = t.getState(), box = byId.oneDriveBox;
  const pageText = fs.readFileSync(process.env.PAGE_FILE, 'utf8'), reviewText = fs.readFileSync(process.env.REVIEW_FILE, 'utf8');
  const settle = async () => { for (let k = 0; k < 6; k++) await new Promise(r => setTimeout(r, 0)); };
  const keep = { one: st.AppOneDrive, folder: st.AppFolder, seen: st.AppOneDriveSeen };
  try {
    st.AppOneDrive = null; st.AppFolder = 'D:\\File Organizer'; st.AppOneDriveSeen = false; t.ev('oneDriveHidden = false; renderOneDriveBox()');
    ok('OneDrive: no box when the organizer\'s folder is not in OneDrive', box.hidden === true && /<div id="physicalBox" class="notice warn" hidden><\/div>\n<div id="oneDriveBox" class="notice warn" hidden><\/div>/.test(pageText), '');
    st.AppOneDrive = 'D:\\OneDrive'; st.AppFolder = 'D:\\OneDrive\\Desktop\\File-Organizer-v2-main';
    t.ev('renderOneDriveBox()');
    const text = box.textContent;
    ok('OneDrive: an amber box names the folder, what OneDrive uploads from it, and how to keep it on this PC', box.hidden === false && text.startsWith('☁ This organizer\'s folder is in OneDrive: D:\\OneDrive\\Desktop\\File-Organizer-v2-main.')
      && text.includes('the list of every scanned file with its hash (Data\\hash-cache.tsv), the logs, and the testing data with its key') && text.includes('“Quit and remove” isn\'t offered here')
      && text.includes('Quit, move the folder out of OneDrive (for example to C:\\File Organizer), and start it from there.'), text.slice(0, 120));
    const gotIt = box.querySelectorAll('button').find(b => b.textContent === 'Got it');
    const acksBefore = sandbox.__oneDriveAcks || 0;
    gotIt.click();
    const afterClick = box.hidden;
    await settle();
    const told = (sandbox.__oneDriveAcks || 0) === acksBefore + 1 && t.getState().AppOneDriveSeen === true;
    // A reload: the page starts with nothing of its own, and the organizer's state says "Got it" was pressed.
    t.ev('oneDriveHidden = false; renderOneDriveBox()');
    const afterReload = box.hidden;
    // The next start: a new organizer, which was never told.
    t.getState().AppOneDriveSeen = false; t.ev('oneDriveHidden = false; renderOneDriveBox()');
    ok('OneDrive: "Got it" hides it at once and tells the organizer, so a reload keeps it hidden; the next start shows it again', !!gotIt && afterClick === true && told && afterReload === true && box.hidden === false, `${afterClick} ${told} ${afterReload} ${box.hidden}`);
    // The organizer cannot be reached: hidden on this page all the same.
    sandbox.__oneDriveAckFail = true;
    box.querySelectorAll('button').find(b => b.textContent === 'Got it').click(); await settle();
    ok('OneDrive: "Got it" hides it on the page also when the organizer cannot be reached', box.hidden === true && t.getState().AppOneDriveSeen === false, '');
    // Nothing of it is kept in the browser: neither page uses the browser's storage.
    const storage = /localStorage|sessionStorage|document\.cookie|indexedDB/;
    ok('the pages keep nothing in the browser: no localStorage, sessionStorage, cookie or IndexedDB', !storage.test(pageText) && !storage.test(reviewText), '');
  } finally {
    delete sandbox.__oneDriveAckFail;
    const now = t.getState();
    now.AppOneDrive = keep.one; now.AppFolder = keep.folder; now.AppOneDriveSeen = keep.seen; t.ev('oneDriveHidden = false; renderOneDriveBox()');
  }
  // The browser asks for no favicon, so the organizer's log has no failed request for one.
  const icon = /<head>[\s\S]*<link rel="icon" href="data:,">[\s\S]*<\/head>/;
  ok('no favicon request: an empty icon in the head of both pages', icon.test(pageText) && icon.test(reviewText), '');
}

// ---------- Ticks held by the organizer, shared with the photo review tab (Visual compare) ----------
async function ticksShared() {
  const settle = async () => { for (let k = 0; k < 6; k++) await new Promise(r => setTimeout(r, 0)); };
  const st = t.getState(), content = byId.content, ev = s => t.ev(s);
  const keep = { view: ev('view'), filter: ev('dupFilter') };
  const scanId = String(st.ScanId);
  ok('ticks: the page knows the results its ticks belong to, and asked the organizer for its ticks when they loaded', ev('tickSync.scanId') === scanId && ev('tickSync.send') === true && (sandbox.__tickCalls || []).some(c => c.method === 'GET' && c.url === '/api/ticks/0'), JSON.stringify((sandbox.__tickCalls || [])[0]));
  // A tick on this page is sent: the key and whether it is on, with the results it belongs to.
  const g = st.Duplicates.find(x => !x.ParentId && !x.Between && ['files', 'folders'].includes(x.Kind) && x.Members.length >= 2 && x.Members.every(m => !m.Locked));
  const k0 = g.Id + '|' + g.Members[0].Path, k1 = g.Id + '|' + g.Members[1].Path;
  ev('tickSync.queue.length = 0; dupChecks.clear()');
  for (const x of st.Duplicates) for (const m of x.Members) ev('tickSync.send = false; dupChecks.set(' + JSON.stringify(x.Id + '|' + m.Path) + ', false); tickSync.send = true');
  sandbox.__tickCalls = []; let seq = 40;
  sandbox.__ticksReply = c => c.method === 'POST' ? { Seq: ++seq, ScanId: scanId, Keys: c.body.changes.filter(x => x.on).map(x => x.key), Refused: [] } : { Seq: seq, ScanId: scanId, Same: true };
  ev('dupChecks.set(' + JSON.stringify(k1) + ', true)');
  const queued = ev('tickSync.queue.length');
  await ev('syncTicks(false)'); await settle();
  const post = sandbox.__tickCalls.find(c => c.method === 'POST');
  ok('ticks: a tick here is sent to the organizer with the results it belongs to', queued === 1 && !!post && post.url === '/api/ticks' && post.body.scanId === scanId && JSON.stringify(post.body.changes) === JSON.stringify([{ key: k1, on: true }]) && ev('tickSync.seq') === 41, JSON.stringify(post));
  // Setting a tick to what it already is sends nothing.
  sandbox.__tickCalls = []; ev('dupChecks.set(' + JSON.stringify(k1) + ', true)');
  ok('ticks: a tick set to what it already was is not sent', ev('tickSync.queue.length') === 0, '');
  // Ticks changed in the photo review: read when this tab comes back, and the list shows them.
  ev('view = "dups"; dupFilter = "All"; listPages.clear(); renderView()');
  sandbox.__ticksReply = c => ({ Seq: 50, ScanId: scanId, Keys: [k0] });
  (sandbox.__winListeners.focus || []).forEach(f => f()); await settle();
  const boxFor = m => content.querySelectorAll('input').find(x => x.attrs['aria-label'] === 'Remove ' + m.Name && x.parent && x.parent.parent && x.parent.parent.textContent.includes(m.Location));
  ok('ticks: back in this tab, the ticks of the photo review replace this page\'s, and the list shows them', ev('dupChecks.get(' + JSON.stringify(k0) + ')') === true && ev('dupChecks.get(' + JSON.stringify(k1) + ')') === false && ev('tickSync.seq') === 50 && boxFor(g.Members[0]) && boxFor(g.Members[0]).checked === true, String(sandbox.__tickCalls.map(c => c.url)));
  sandbox.__tickCalls = [];
  (document.listeners.visibilitychange || []).forEach(f => f()); await settle();
  ok('ticks: the tab coming into view asks whether they changed since (its number)', sandbox.__tickCalls.length === 1 && sandbox.__tickCalls[0].url === '/api/ticks/50', JSON.stringify(sandbox.__tickCalls));
  // Ticks for other results (a scan since) are never taken.
  sandbox.__ticksReply = c => ({ Seq: 60, ScanId: 'other', Keys: [k1] }); await ev('syncTicks(true)'); await settle();
  ok('ticks: ticks of other results are not taken', ev('dupChecks.get(' + JSON.stringify(k1) + ')') === false && ev('tickSync.seq') === 50, '');
  // A change of this page waiting to be sent is sent before anything is read, and a read never undoes it.
  sandbox.__tickCalls = []; ev('dupChecks.set(' + JSON.stringify(k1) + ', true)');
  sandbox.__ticksReply = c => c.method === 'POST' ? { Seq: 70, ScanId: scanId, Keys: [k0, k1], Refused: [] } : { Seq: 70, ScanId: scanId, Keys: [] };
  await ev('syncTicks(true)'); await settle();
  ok('ticks: a change waiting is sent first; the read waits for it', sandbox.__tickCalls.length === 1 && sandbox.__tickCalls[0].method === 'POST' && ev('dupChecks.get(' + JSON.stringify(k1) + ')') === true, JSON.stringify(sandbox.__tickCalls.map(c => c.method)));
  // A tick the organizer refused (the review ticked the other copies meanwhile): this page shows its ticks, and says so.
  sandbox.__tickCalls = []; byId.notice.hidden = true;
  sandbox.__ticksReply = c => ({ Seq: 71, ScanId: scanId, Keys: [k1], Refused: [k0] });
  ev('dupChecks.set(' + JSON.stringify(k0) + ', false)'); await ev('syncTicks(false)'); await settle();
  ok('ticks: a refused change: the organizer\'s ticks are shown, with a warning', ev('dupChecks.get(' + JSON.stringify(k1) + ')') === true && !byId.notice.hidden && /could not be kept/.test(byId.notice.textContent), byId.notice.textContent);
  // Not taken while a scan runs: said, and this page keeps its tick until the results come.
  sandbox.__tickCalls = []; byId.notice.hidden = true;
  sandbox.__ticksReply = c => c.method === 'POST' ? { Error: 'A scan is running: ticks wait until it finishes.' } : { Seq: 71, ScanId: scanId, Same: true };
  ev('dupChecks.set(' + JSON.stringify(k0) + ', true)'); await ev('syncTicks(false)'); await settle();
  ok('ticks: not taken while a scan runs: said, and this page keeps its tick', !byId.notice.hidden && /A scan is running/.test(byId.notice.textContent) && ev('dupChecks.get(' + JSON.stringify(k0) + ')') === true, byId.notice.textContent);
  ev('tickSync.send = false; dupChecks.set(' + JSON.stringify(k0) + ', false); tickSync.send = true');
  // The ping says the ticks changed: they are read again.
  sandbox.__tickCalls = []; sandbox.__ticksReply = c => ({ Seq: 71, ScanId: scanId, Same: true });
  const ping = [...sandbox.__intervals.values()].find(x => x.ms === 10000);
  sandbox.__pingTicks = 72; await ping.f(); await settle();
  ok('ticks: a ping with another number for the ticks reads them again', sandbox.__tickCalls.some(c => c.method === 'GET' && c.url === '/api/ticks/71'), JSON.stringify(sandbox.__tickCalls));
  sandbox.__tickCalls = []; sandbox.__pingTicks = 71; await ping.f(); await settle();
  ok('ticks: a ping with the same number reads nothing', sandbox.__tickCalls.length === 0, JSON.stringify(sandbox.__tickCalls));
  sandbox.__pingTicks = undefined;
  // The final summary of a removal lists exactly what is ticked now, read from the organizer first.
  sandbox.__tickCalls = []; sandbox.__ticksReply = c => ({ Seq: 80, ScanId: scanId, Keys: [k0] });
  ev('view = "dups"; dupFilter = "All"; dupRelation = "All"; dupDrive = "All"; dupTier = "All"; dupUnit = "All"; listPages.clear(); renderView()');
  await ev('confirmRecycle()'); await settle();
  const modal = byId.modalBox.textContent;
  ok('ticks: the final summary reads the ticks first and lists exactly those (1 item, the copy ticked in the review)', sandbox.__tickCalls[0] && sandbox.__tickCalls[0].method === 'GET' && /move 1 item to the Recycle Bin/.test(modal) && modal.includes(g.Members[0].Path) && !modal.includes(g.Members[1].Path), modal.slice(0, 120));
  // On Confirm they are read once more: changed in the photo review while the summary was open, a new summary is shown
  // and nothing is removed; unchanged, exactly the list shown is removed.
  ev('globalThis.__realDoRecycle = doRecycle; doRecycle = function (sel) { globalThis.__recycled = sel.map(s => s.members.map(m => m.Path).join(",")).join(";"); }; globalThis.__recycled = null');
  const confirmButton = () => byId.modalBox.querySelectorAll('button').find(b => /^Confirm: move to Recycle Bin/.test(b.textContent));
  sandbox.__ticksReply = c => ({ Seq: 81, ScanId: scanId, Keys: [k1] });
  confirmButton().click(); await settle(); await settle();
  const again = byId.modalBox.textContent;
  ok('ticks: on Confirm the ticks are read once more; changed in the photo review meanwhile, a new summary is shown and nothing is removed', ev('globalThis.__recycled') === null && /The ticks changed in the photo review/.test(again) && /move 1 item to the Recycle Bin/.test(again) && again.includes(g.Members[1].Path) && !again.includes(g.Members[0].Path), again.slice(0, 160));
  confirmButton().click(); await settle(); await settle();
  ok('ticks: unchanged on Confirm, exactly the list shown is removed', ev('globalThis.__recycled') === g.Members[1].Path, String(ev('globalThis.__recycled')));
  // Ticked copies in rows the filters hide are not removed: the summary says how many.
  const g2 = st.Duplicates.find(x => !x.ParentId && !x.Between && x.Category !== g.Category && x.Members.length >= 2 && x.Members.every(m => !m.Locked));
  if (!g2) ok('the final summary: a row of another category to hide', false, 'no such row in the made-up results');
  else {
    sandbox.__ticksReply = c => ({ Seq: 82, ScanId: scanId, Keys: [k0, g2.Id + '|' + g2.Members[0].Path] });
    ev('dupFilter = ' + JSON.stringify(g.Category) + '; listPages.clear(); renderView()');
    await ev('confirmRecycle()'); await settle();
    const hiddenModal = byId.modalBox.textContent;
    ok('the final summary says how many ticked copies are in rows the filters hide, and that they are not removed now', /move 1 item to the Recycle Bin/.test(hiddenModal) && hiddenModal.includes('1 more ticked copy is in rows the filters hide, and is not removed now.') && !hiddenModal.includes(g2.Members[0].Path), hiddenModal.slice(0, 200));
  }
  ev('closeModal(); doRecycle = globalThis.__realDoRecycle; dupFilter = "All"; listPages.clear(); renderView()');
  // A large change (Untick all over many rows) goes in chunks of at most 2,000, in order, each far under the organizer's
  // 8 MB limit for a request; only the last answer is taken.
  sandbox.__tickCalls = []; let chunkSeq = 90;
  sandbox.__ticksReply = c => c.method === 'POST' ? { Seq: ++chunkSeq, ScanId: scanId, Keys: [k0], Refused: [] } : { Seq: chunkSeq, ScanId: scanId, Same: true };
  ev('for (let i = 0; i < 4500; i++) queueTick("chunk|" + i, true)');
  await ev('syncTicks(false)'); await settle();
  const chunks = sandbox.__tickCalls.filter(c => c.method === 'POST');
  ok('ticks: a large change goes in chunks of at most 2,000, in order, and the last answer is taken', chunks.length === 3 && chunks.map(c => c.body.changes.length).join() === '2000,2000,500' && chunks[0].body.changes[0].key === 'chunk|0' && chunks[2].body.changes[499].key === 'chunk|4499' && ev('tickSync.seq') === 93 && ev('tickSync.queue.length') === 0, chunks.map(c => c.body.changes.length).join());
  // Refused by the organizer (a request too large, say): never sent again; the page says so and shows the organizer's ticks.
  sandbox.__tickCalls = []; byId.notice.hidden = true;
  sandbox.__ticksReply = c => c.method === 'POST' ? { __status: 400, error: 'Bad request' } : { Seq: 94, ScanId: scanId, Keys: [k1] };
  ev('for (let i = 0; i < 2500; i++) queueTick("refused|" + i, true)');
  await ev('syncTicks(false)'); await settle();
  const afterRefused = sandbox.__tickCalls.map(c => c.method + ' ' + c.url).join(', ');
  await ev('syncTicks(false)'); await settle();
  ok('ticks: a change the organizer refused is not sent again; the page says so and shows the organizer\'s ticks', afterRefused === 'POST /api/ticks, GET /api/ticks' && sandbox.__tickCalls.length === 2 && ev('tickSync.queue.length') === 0 && !byId.notice.hidden && byId.notice.textContent.includes(ev('plural(2500, "change")') + ' of the ticks could not be shared with the photo review (Bad request)') && ev('tickSync.seq') === 94 && ev('dupChecks.get(' + JSON.stringify(k1) + ')') === true, afterRefused + ' | ' + byId.notice.textContent);
  // Not answered (the organizer busy or gone for a moment): put back in front and sent again; given up after three times running.
  sandbox.__tickCalls = []; byId.notice.hidden = true;
  sandbox.__ticksReply = c => c.method === 'POST' ? { __network: true } : { Seq: 95, ScanId: scanId, Keys: [k0] };
  ev('queueTick("later|1", true)'); await ev('syncTicks(false)'); await settle();
  const keptFirst = ev('tickSync.queue.map(c => c.key).join()');
  ev('queueTick("later|2", true)'); await ev('syncTicks(false)'); await settle();
  const keptBoth = ev('tickSync.queue.map(c => c.key).join()');
  await ev('syncTicks(false)'); await settle();
  ok('ticks: not answered, a change is put back in front and sent again; after three times running it is given up, said, and the organizer\'s ticks are read', keptFirst === 'later|1' && keptBoth === 'later|1,later|2' && ev('tickSync.queue.length') === 0 && sandbox.__tickCalls.filter(c => c.method === 'POST').length === 3 && sandbox.__tickCalls.filter(c => c.method === 'GET').length === 1 && /could not be shared with the photo review/.test(byId.notice.textContent) && ev('tickSync.seq') === 95, keptFirst + ' | ' + keptBoth + ' | ' + byId.notice.textContent);
  sandbox.__ticksReply = c => ({ Seq: 95, ScanId: scanId, Same: true });
  // Visual compare: shown with the Category filter on Pictures only; it opens the review in a tab of its own.
  ev('dupFilter = "All"; renderView()');
  const noButton = !content.querySelectorAll('button').some(b => b.attrs.id === 'visualBtn');
  ev('dupFilter = "Pictures"; renderView()');
  const vb = content.querySelectorAll('button').find(b => b.attrs.id === 'visualBtn');
  sandbox.__winOpened = []; if (vb) vb.click();
  ok('Visual compare: a button with the Category filter on Pictures only, opening the review in a new tab under the same key', noButton && !!vb && vb.textContent === '🖼 Visual compare' && sandbox.__winOpened.length === 1 && sandbox.__winOpened[0].url === '/__SESSION__/photos' && sandbox.__winOpened[0].name === 'organizer-photo-review', JSON.stringify(sandbox.__winOpened));
  sandbox.__popupBlocked = true; byId.notice.hidden = true; vb.click(); sandbox.__popupBlocked = false;
  ok('Visual compare: a blocked new tab is said, with what to do', !byId.notice.hidden && /blocked the new tab/.test(byId.notice.textContent), byId.notice.textContent);
  // New results: the ticks start from the suggested copies, then the organizer's ticks for them are read.
  sandbox.__tickCalls = []; sandbox.__ticksReply = c => ({ Seq: 3, ScanId: '2', Keys: [] });
  st.ScanId = 2; ev('render()'); await settle();
  ok('ticks: new results: the suggested ticks first, then the organizer\'s are read for those results', ev('tickSync.scanId') === '2' && sandbox.__tickCalls.length === 1 && sandbox.__tickCalls[0].url === '/api/ticks/0' && ev('tickSync.seq') === 3, JSON.stringify(sandbox.__tickCalls));
  sandbox.__ticksReply = null;
  ev('dupFilter = ' + JSON.stringify(keep.filter) + '; view = ' + JSON.stringify(keep.view) + '; listPages.clear(); renderNav(); renderView()');
}

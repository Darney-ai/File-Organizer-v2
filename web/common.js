// The page helpers both pages share (web\index.html and web\review.html). The server puts this text into each page's
// script at its marker as it reads the pages (Read-PageText, src\Server.ps1), so each page stays one file and its
// security policy (scripts inside the page only) stays as it is. The first helpers need nothing of a page; the requests,
// the notices and the stop box use what both pages have: base, closed, $, noticeTimer, #notice and #fatalBox; the
// waiting line, a page's #waitBox where it has one. The Prevent sleep switch uses lastSleep and the page's route,
// SLEEP_ROUTE. The dialogs keep the keyboard inside the one on top (openDialog, closeDialog; openModal for #modal),
// Escape presses its Cancel, Back or Close, and they stand down while #fatalBox or #goneBox shows. The last section,
// removing ticked copies (the red button's Final summary, the removal, its progress and Done boxes), works for the page
// it is given as a removal page object and uses #modal and #modalBox: the Duplicates page's is DUP_PAGE, the photo
// review's RV_PAGE.
function h(tag, props, ...kids) {
  const el = document.createElement(tag);
  if (props) for (const [k, v] of Object.entries(props)) {
    if (v === undefined || v === null || v === false) continue;
    if (k === 'class') el.className = v;
    else if (k === 'text') el.textContent = v;
    else if (k.startsWith('on')) el.addEventListener(k.slice(2), v);
    else if (k === 'checked' || k === 'disabled' || k === 'value') el[k] = v;
    else el.setAttribute(k, v === true ? '' : v);
  }
  for (const kid of kids.flat()) {
    if (kid === null || kid === undefined || kid === false) continue;
    el.append(kid instanceof Node ? kid : document.createTextNode(String(kid)));
  }
  return el;
}
// Puts kids into el in place of what it held, leaving out null, undefined and false as h() does: replaceChildren itself
// shows null as the text "null".
function setKids(el, ...kids) { el.replaceChildren(...kids.filter(k => k !== null && k !== undefined && k !== false)); }
function bytes(v) { let n = Number(v || 0), u = ['B','KB','MB','GB','TB'], i = 0; while (n >= 1024 && i < u.length - 1) { n /= 1024; i++; } return (i ? n.toFixed(n >= 100 ? 0 : 1) : n.toFixed(0)) + ' ' + u[i]; }
function num(v) { return Number(v || 0).toLocaleString(); }
function hms(s) { s = Math.max(0, Math.floor(Number(s || 0))); const p = n => String(n).padStart(2, '0'); return p(Math.floor(s / 3600)) + ':' + p(Math.floor(s / 60) % 60) + ':' + p(s % 60); }
function plural(n, word) { return num(n) + ' ' + word + (Number(n) === 1 ? '' : 's'); }
function leaf(p) { const parts = String(p).replace(/\\+$/, '').split('\\'); return parts[parts.length - 1] || p; }
// A request the organizer has not answered within a second may be waiting for Windows (its management service, WMI,
// can be busy): a page with the waiting line (#waitBox, the Duplicates page) then asks /api/waiting every second, never
// two of them at once, and shows its line until every request has its answer. The organizer answers that, and its
// ping, during such a wait; other requests are answered once it ends. A page without the line asks nothing more.
let waitingCount = 0, waitingTimer = null, waitingOpen = false;
function showWaiting(text) { const box = $('waitBox'); if (box) { box.textContent = text || ''; box.hidden = !text; } }
function requestStarted() { if (!$('waitBox')) return; waitingCount++; if (!waitingTimer && !waitingOpen) waitingTimer = setTimeout(askWaiting, 1000); }
function requestEnded() {
  if (!$('waitBox')) return;
  waitingCount = Math.max(0, waitingCount - 1);
  if (waitingCount) return;
  if (waitingTimer) { clearTimeout(waitingTimer); waitingTimer = null; }
  showWaiting(null);
}
async function askWaiting() {
  waitingTimer = null;
  if (!waitingCount || waitingOpen || closed) return;
  waitingOpen = true;
  let text = null;
  try { const response = await fetch(base + '/api/waiting'); const data = await response.json(); text = data && data.Waiting; } catch (_) {}
  waitingOpen = false;
  if (!waitingCount) return;
  showWaiting(text);
  if (!waitingTimer) waitingTimer = setTimeout(askWaiting, 1000);
}
async function api(route, method = 'GET', payload = null) {
  // After Quit, or once the organizer is gone, the page asks nothing more (a removal still waiting for its status stops too).
  if (closed && route !== '/api/quit') throw new Error('The organizer is closed.');
  const opts = { method, headers: {}, cache: 'no-store' };
  if (payload !== null) { opts.headers['Content-Type'] = 'application/json'; opts.body = JSON.stringify(payload); }
  requestStarted();
  let response;
  try { response = await fetch(base + route, opts); } finally { requestEnded(); }
  let data = null; try { data = await response.json(); } catch (_) {}
  // The results changed since the page was loaded (the photo review's routes): a page that shows such a list says so.
  if (response.status === 409 && data && data.Stale && typeof showStale === 'function') showStale();
  if (!response.ok) {
    const message = (data && (data.Error || data.error)) || ('Request failed (' + response.status + ').');
    if (data && data.Fatal) showFatal(message);
    // The status goes with it, so a caller can tell a request the organizer refused from one it could not answer now.
    const error = new Error(message); error.status = response.status;
    throw error;
  }
  return data;
}
// A notice with a button stays until the next notice, or until its button or the notice itself is clicked; any other
// notice but an error goes after 7 seconds. Once the organizer is closed or gone, no notice shows.
function notify(text, kind = 'info', action = null) {
  if (closed) return;
  const el = $('notice'); el.textContent = text; el.className = 'notice ' + (kind === 'info' ? '' : kind); el.hidden = false;
  if (action) el.append(' ', h('button', { type: 'button', text: action.text, onclick: action.onclick }));
  el.dataset.sticky = action ? '1' : '';
  clearTimeout(noticeTimer); if (kind !== 'error' && !action) noticeTimer = setTimeout(() => { el.hidden = true; }, 7000);
}
// The stop box: the settings file is broken and the organizer has stopped (its words, and what to do).
function showFatal(text) {
  const box = $('fatalBox');
  box.textContent = '⛔ ' + text + '\n\nThe organizer has stopped. Fix the settings file, then start the organizer again (Start File Organizer.bat).';
  box.hidden = false; window.scrollTo(0, 0);
}
// What both pages say when the organizer no longer answers.
const GONE_TEXT = 'The organizer is no longer running (its window was closed, or it stopped by itself after a while with no sign of this page). You can close this tab. To go on, start it again with Start File Organizer.';

/* ---------- Prevent sleep ---------- */
// "Prevent sleep": on by itself when a scan, a move or a removal starts (KeepAwakeWhileScanning gives where it starts),
// off when it pauses or ends. The organizer keeps the state; the page shows it from every status it gets (lastSleep: the
// last one) and changes it through its own route (SLEEP_ROUTE).
const SLEEP_TIP = 'Stops the PC from going to sleep by itself while the organizer works. You can still put it to sleep from Start.';
function sleepHint(s) {
  if (!s.Available) return 'Not available: Windows did not let the organizer ask for this on this PC.';
  if (!s.Work) return s.Auto ? 'It turns on by itself when a scan, a move or a removal starts, and off when it ends.'
    : 'It starts off for each scan, move or removal (KeepAwakeWhileScanning is false in the settings file); turn it on while one runs.';
  if (s.Paused) return 'The ' + s.Work + ' is paused, so the PC may go to sleep. ' + (s.OnContinue ? 'It comes on again when you continue.' : 'It stays off when you continue.');
  return s.On ? 'On: the PC stays awake until this ' + s.Work + ' ends or pauses.' : 'Off: the PC may go to sleep by itself during this ' + s.Work + '.';
}
// The switch in the organizer's top bar, and its copy in the dialog shown while duplicates are removed (which covers the
// top bar). The photo review has only the dialog's.
function renderSleep(s) {
  if (!s || closed) return;
  lastSleep = s;
  const can = !!(s.Available && s.Work && !s.Paused);
  for (const b of [$('sleepBtn'), $('sleepBtnModal')]) {
    if (!b) continue;
    b.setAttribute('aria-checked', s.On ? 'true' : 'false'); b.disabled = !can; b.title = SLEEP_TIP + '\n' + sleepHint(s);
  }
  for (const n of [$('sleepNote'), $('sleepNoteModal')]) if (n) n.hidden = !s.Active;
}
async function toggleSleep() {
  if (!lastSleep) return;
  try { renderSleep(await api(SLEEP_ROUTE, 'POST', { on: !lastSleep.On })); }
  catch (e) { notify(e.message, 'error'); }
}
function sleepSwitch() {
  return h('p', { class: 'small' }, h('button', { type: 'button', id: 'sleepBtnModal', class: 'switch', role: 'switch', 'aria-checked': 'false', onclick: toggleSleep },
    h('span', { class: 'knob', 'aria-hidden': 'true' }), 'Prevent sleep'), ' ', h('span', { id: 'sleepNoteModal', class: 'muted', text: 'keeping the PC awake', hidden: true }));
}

/* ---------- Dialogs: the keyboard stays in the one on top ---------- */
// The open dialogs (#modal, the Duplicates page's folder chooser, the photo review's large view), the newest last, each
// with what had the focus when it opened: its opener, and the opener's id. A dialog takes the focus on its own box
// (tabindex -1, so a stray Enter or Space presses nothing); Tab and Shift+Tab go round its own controls; focus that lands
// outside it is brought back; and when it closes, the focus goes back to its opener, or to the control with the same id
// when the page drew that again. A dialog opened over another shows on top of it, and each goes back in turn. While the
// stop box or the gone box shows (the organizer stopped, or no longer runs), nothing in a dialog can act any more, and
// the dialogs keep no hold on the keyboard. Escape presses the Cancel, Back or Close of the one on top (its cancel).
// A dialog that opens only after a reply may be given what had the focus when it was asked for (from): if the page drew
// that control again on the way, the focus fell to the body, and that control is the opener then (its id finds it).
const dialogs = [];
function openDialog(el, box, cancel, from) {
  let d = dialogs.find(x => x.el === el);
  // Hidden, but not by its own button for its next step (stepDialog): it starts afresh, from what has the focus now.
  if (d && el.hidden && !d.step) { dialogs.splice(dialogs.indexOf(d), 1); d = null; }
  if (!d) {
    const now = document.activeElement, opener = now && now !== document.body ? now : from || now || null;
    d = { el, opener, openerId: (opener && opener.id) || '' }; dialogs.push(d);
  }
  else if (el.hidden) { dialogs.splice(dialogs.indexOf(d), 1); dialogs.push(d); }
  d.step = false;
  if (el.hidden) { const under = dialogs.filter(x => x !== d && !x.el.hidden && x.el.isConnected).length; el.style.zIndex = under ? String(20 + under) : ''; }
  d.box = box; d.cancel = cancel || null; box.setAttribute('tabindex', '-1');
  el.hidden = false; box.focus();
}
// A dialog's button hides it while its action runs: the action may show its next step (openDialog again, with the
// same opener), or not (closeDialog then).
function stepDialog(el) { const d = dialogs.find(x => x.el === el); if (d) d.step = true; el.hidden = true; }
function closeDialog(el) {
  el.hidden = true; el.style.zIndex = '';
  const i = dialogs.findIndex(x => x.el === el);
  if (i < 0) return;
  const d = dialogs.splice(i, 1)[0];
  // A dialog opened from inside this one goes back, when it closes, to where this one came from.
  for (const x of dialogs.slice(i)) if (x.opener && el.contains(x.opener)) { x.opener = d.opener; x.openerId = d.openerId; }
  if (i < dialogs.length) return;
  const usable = e => { if (!e || !e.isConnected || e.disabled) return false; for (let x = e; x; x = x.parentElement) if (x.hidden) return false; return true; };
  const back = usable(d.opener) ? d.opener : d.openerId && usable($(d.openerId)) ? $(d.openerId) : null;
  if (back) back.focus();
}
// The newest dialog that shows; topDialog: the same, unless the stop box or the gone box shows.
function shownDialog() {
  for (let i = dialogs.length - 1; i >= 0; i--) if (!dialogs[i].el.hidden && dialogs[i].el.isConnected) return dialogs[i];
  return null;
}
function topDialog() {
  if (['fatalBox', 'goneBox'].some(id => { const b = $(id); return b && !b.hidden && b.textContent; })) return null;
  return shownDialog();
}
// The controls of a dialog that Tab reaches, in order: shown, not disabled, not taken out of the order (tabindex -1).
function tabStops(root) {
  const out = [];
  const walk = el => {
    for (const c of el.children) {
      if (c.hidden || (c.getClientRects && !c.getClientRects().length)) continue;
      const t = c.getAttribute ? c.getAttribute('tabindex') : null;
      const own = ['BUTTON', 'INPUT', 'SELECT', 'TEXTAREA'].includes(c.tagName) ? !c.disabled && c.type !== 'hidden' : c.tagName === 'A' ? c.getAttribute('href') != null : t != null;
      if (own && t !== '-1') out.push(c);
      walk(c);
    }
  };
  walk(root);
  return out;
}
document.addEventListener('keydown', e => {
  if (e.key !== 'Tab' || e.isComposing || e.keyCode === 229) return;
  const d = topDialog(); if (!d) return;
  const stops = tabStops(d.el), at = document.activeElement;
  if (!stops.length) { e.preventDefault(); d.box.focus(); return; }
  const first = stops[0], last = stops[stops.length - 1];
  if (!d.el.contains(at) || at === d.box) { e.preventDefault(); (e.shiftKey ? last : first).focus(); }
  else if (e.shiftKey && at === first) { e.preventDefault(); last.focus(); }
  else if (!e.shiftKey && at === last) { e.preventDefault(); first.focus(); }
});
document.addEventListener('focusin', e => { const d = topDialog(); if (d && !d.el.contains(e.target)) d.box.focus(); });
// Escape: the same as a click on the Cancel, Back or Close of the dialog on top, so that one closes and nothing else
// happens. One with none (the progress, Done) stays. It works while the stop box or the gone box shows too, to get the
// dialog out of the way; not while an input method is composing, and not again as a held key repeats.
document.addEventListener('keydown', e => {
  if (e.key !== 'Escape' || e.isComposing || e.keyCode === 229 || e.repeat) return;
  const d = shownDialog(); if (!d || !d.cancel) return;
  e.preventDefault(); d.cancel();
});
// #modal: its title, its parts, its buttons. A button closes it, then its action runs; the focus goes back to what
// opened it once the action is done, unless the action showed it again (its next step: the progress, Done). The button
// marked cancel (Cancel, Back) is the one Escape presses. from: as for openDialog.
function openModal(title, body, buttons, from) {
  const m = $('modal');
  let cancel = null;
  const els = buttons.map(b => {
    const el = h('button', { type: 'button', class: b.cls || '', text: b.label, onclick: async () => {
      stepDialog(m);
      try { if (b.action) await b.action(); } finally { if (m.hidden || !m.isConnected) closeDialog(m); }
    } });
    if (b.cancel) cancel = el;
    return el;
  });
  setKids($('modalBox'), h('h2', { id: 'modalTitle', text: title }), ...body.filter(Boolean), els.length ? h('div', { class: 'modal-actions' }, ...els) : null);
  openDialog(m, $('modalBox'), cancel && (() => cancel.click()), from);
}
function closeModal() { const m = $('modal'); if (m) closeDialog(m); }

/* ---------- removing ticked copies: the red button, its Final summary, the removal (both pages) ---------- */
// These take the page they work for as a removal page object (rp), which says what the page lists, shows and has
// ticked, and what it does around a removal:
//   rows()             the groups it lists                     filtersOn()      whether its filters hide any row
//   rowFilter()        { shown(g) } for the rows shown now     key(g, m)        a copy's key in the ticks
//   ticked(k), tick(k, on), keys()   its ticks                 tier()           its Tier filter ('All': none)
//   tierOf(g, m)       a copy's tier                           redraw()         draws its rows again
//   hiddenPlace()      where the ticks it does not count are   otherTab         the other tab, in its notices
//   current()          which of its pages is drawn now         selectionOf(p)   the ticked copies of its page p
//   sync(full)         reads the ticks again                   summary()        its line under the totals
//   useToDelete()      whether _to_delete is used              backLabel(p)     the end of "Back to ..."
//   back(p), scanAgain(p)   after a removal (scanAgain null: no scan from this page, Back only)
//   routes             { dedupe, status, removeEmpty }        otherTicks()     ticks in rows it does not show (optional)
//   sleepSwitch(), renderSleep(s), sleepState()   the Prevent sleep switch in the progress box
//   selected(hiddenOnly), confirm(changed), remove(sel, p)   the page's own names for selectedCopies, confirmRemoval
//                      and doRemoval, which these call, so a page (or a test) that puts its own in their place is used
function selectedCopies(rp, hiddenOnly, rowFilter) {
  const out = [];
  const f = rp.filtersOn() ? (rowFilter || rp.rowFilter()) : null;
  for (const g of rp.rows()) {
    const isShown = !f || f.shown(g);
    if (hiddenOnly ? isShown : !isShown) continue;
    const del = g.Members.filter(m => !m.Locked && rp.ticked(rp.key(g, m))); if (del.length) out.push({ group: g, members: del });
  }
  return out;
}
function freedBytes(s) { return s.group.Kind === 'contained' ? s.group.Size - s.group.DifferingBytes : s.members.reduce((a, m) => a + m.Size, 0); }
// Tick all: the suggested copies of the rows the filters show, on every page. Copies already ticked stay
// ticked, also in rows the filters hide. With the Tier filter on, only the copies of that tier. A locked copy is
// never ticked, and one copy of every group stays (the same rule as ticking by hand).
function tickAllCopies(rp) {
  const { shown } = rp.rowFilter();
  for (const g of rp.rows()) {
    if (!shown(g)) continue;
    for (const m of g.Members) {
      if (!m.Delete || m.Locked || ['container', 'pairA', 'pairB'].includes(m.Role)) continue;
      if (rp.tier() !== 'All' && rp.tierOf(g, m) !== rp.tier()) continue;
      if (g.Kind !== 'contained' && g.Members.every(x => x === m || (!x.Locked && rp.ticked(rp.key(g, x))))) continue;
      rp.tick(rp.key(g, m), true);
    }
  }
  rp.redraw();
}
// Untick all: every copy of the rows the filters show, on every page; with every filter on All and no size, everything
// (on a category page, every row of that category).
function untickAllCopies(rp) {
  if (!rp.filtersOn()) { for (const k of rp.keys()) rp.tick(k, false); }
  else { const { shown } = rp.rowFilter(); for (const g of rp.rows()) if (shown(g)) for (const m of g.Members) rp.tick(rp.key(g, m), false); }
  rp.redraw();
}
function hasPlainCopy(g) { return g.Relation === 'SAME_BOOK' && g.Members.some(m => !/\.zip$/i.test(m.Path || '')); }
// The ticks are read again first, so the summary lists exactly what is ticked now, in this tab or the other one; and
// again on Confirm: if they changed meanwhile (in the other tab), a new summary is shown instead of removing.
function selectionText(sel) { return sel.map(s => s.group.Id + '\u0001' + s.members.map(m => m.Path).join('\u0001')).join('\u0002'); }
async function confirmRemoval(rp, changed) {
  // The page this summary is for. Another page opened while the ticks were read: no summary, since it would be that
  // page's. The red button as pressed: reading the ticks may draw it again (the photo review does), and the summary's
  // Cancel gives the focus back to it as drawn then.
  const page = rp.current(), from = document.activeElement;
  await rp.sync(true);
  if (rp.current() !== page) return;
  const sel = rp.selected(); if (!sel.length) { rp.summary(); if (changed) notify('The ticks changed in ' + rp.otherTab + ': nothing is ticked now.', 'warn'); return; }
  const shownText = selectionText(sel);
  let hidden = 0; if (rp.filtersOn()) for (const s of rp.selected(true)) hidden += s.members.length;
  // Ticked copies in rows the page does not show at all (the photo review: the Duplicates tab's other rows).
  const other = rp.otherTicks ? rp.otherTicks() : 0;
  let n = 0, size = 0, lost = 0; const list = h('div', { class: 'modal-list' });
  for (const s of sel) {
    size += freedBytes(s);
    for (const m of s.members) {
      n++;
      let note = '';
      if (s.group.Kind === 'contained') { note = s.group.Full ? '  (all its files stay in “' + s.group.Members[1].Name + '”)' : '  (' + bytes(s.group.DifferingBytes) + ' of different files will be lost)'; if (!s.group.Full) lost += s.group.DifferingBytes; }
      else if (s.group.Relation === 'SAME_CONTENT') note = '  (same files, some under other names, stay in the kept copy)';
      else if (hasPlainCopy(s.group) && !/\.zip$/i.test(m.Path || '')) note = '  (the book stays only as a zip)';
      if (m.Note) note += '  ⚠ ' + m.Note;
      list.append(h('div', { class: 'path', text: (s.group.Kind === 'files' ? '📄 ' : '📁 ') + m.Path + note }));
    }
  }
  openModal('Final summary: move ' + plural(n, 'item') + ' to the Recycle Bin?', [
    h('p', { text: 'This frees about ' + bytes(size) + '. Items go to the Recycle Bin, so you can restore them' + (rp.useToDelete() ? ' (an item the Recycle Bin cannot take is moved to _to_delete on its own drive instead)' : '') + '. Each one and the copy that stays are hashed again first; anything that changed, is in use, is the same place on disk as its kept copy, or whose kept copy is missing is left alone. A log with how to undo each step and a CSV of every decision are saved in the Reports folder.' }),
    changed ? h('div', { class: 'amber-box', text: '⚠ The ticks changed in ' + rp.otherTab + ' since the last summary. This is the new list.' }) : null,
    lost ? h('div', { class: 'amber-box', text: '⚠ ' + bytes(lost) + ' of files that exist only in the selected “mostly duplicate” folders will go to the Recycle Bin with them.' }) : null,
    hidden ? h('p', { class: 'muted small', text: num(hidden) + ' more ticked ' + (hidden === 1 ? 'copy is' : 'copies are') + ' ' + rp.hiddenPlace() + ', and ' + (hidden === 1 ? 'is' : 'are') + ' not removed now.' }) : null,
    other ? h('p', { class: 'muted small', text: num(other) + ' more ticked ' + (other === 1 ? 'copy is' : 'copies are') + ' in rows this tab does not show (' + rp.otherTab + '), and ' + (other === 1 ? 'is' : 'are') + ' not removed now.' }) : null, list],
    [{ label: 'Cancel', cancel: true }, { label: 'Confirm: move to Recycle Bin', cls: 'danger-solid', action: async () => {
      await rp.sync(true);
      // Checked against the page the summary was for, also when another page opened since Confirm was pressed.
      if (selectionText(rp.selectionOf(page)) !== shownText) {
        if (rp.current() === page) return rp.confirm(true);
        notify('⚠ The ticks changed since the Final summary, so nothing was removed. Open it again to see the new list.', 'warn');
        return;
      }
      return rp.remove(sel, page);
    } }], from);
}
// The list the user confirmed is the list that is removed: it is passed on from the dialog, with the page it was
// confirmed on (null: the Duplicates page).
// The texts of the Done box, in one place.
const DONE_TEXT = {
  updated: ' The list is up to date: what went is no longer in it, and rows this removal changed are locked until the next scan.',
  stale: ' The list could not be brought up to date (the log says why), so scan again.',
  staleThere: ' The list could not be brought up to date (the log says why), so scan again on the organizer\'s page.'
};
async function doRemoval(rp, sel, page = null) {
  // The scan after it, or Back, opens the page it was removed from again (rp.scanAgain, rp.back). A page with no scan of
  // its own (the photo review) has Back only, and its Done box says to scan again on the organizer's page.
  const canScan = !!rp.scanAgain, staleText = canScan ? DONE_TEXT.stale : DONE_TEXT.staleThere;
  const again = () => canScan ? rp.scanAgain(page) : rp.back(page), back = () => rp.back(page);
  const payload = { groups: sel.map(s => ({ id: s.group.Id, delete: s.members.map(m => m.Path) })) };
  const progress = h('p', { class: 'muted small path' });
  openModal('Removing duplicates…', [h('p', { text: 'Each item and the copy that stays are hashed again and checked to be separate items on disk, then the item goes to the Recycle Bin. Large folders can take a while.' }), h('div', { class: 'bar indeterminate' }, h('div')), progress, rp.sleepSwitch()], []);
  rp.renderSleep(rp.sleepState());
  try {
    // The server removes step by step; the page asks how far it is.
    let st = await api(rp.routes.dedupe, 'POST', payload);
    while (st && st.Phase === 'running') {
      progress.textContent = 'Done ' + num(st.Done) + ' of ' + num(st.Total) + ' · ' + plural(st.Hashed, 'file') + ' hashed again' + (st.Current ? ' · ' + st.Current : '');
      await new Promise(res => setTimeout(res, 500));
      st = await api(rp.routes.status);
      if (st) rp.renderSleep(st.PreventSleep);
    }
    const r = st && st.Result;
    if (!r) throw new Error('Removing stopped without a result. See the log file.');
    const empties = r.EmptyAfter || [];
    const ticks = empties.map(p => h('input', { type: 'checkbox', checked: true, 'data-path': p }));
    const emptyBox = empties.length ? h('div', { class: 'amber-box' },
      h('strong', { text: '📭 ' + plural(empties.length, 'folder') + ' left empty by this removal' }),
      h('div', { class: 'muted small', text: 'Nothing is left in them (apart from junk files such as Thumbs.db). Untick any you want to keep.' }),
      h('div', { class: 'modal-list', style: 'margin-top:6px' }, ...empties.map((p, i) => h('label', { class: 'path', style: 'display:flex;gap:6px' }, ticks[i], h('span', { text: p }))))) : null;
    // Back only when the organizer brought its list up to date; otherwise only a new scan shows what is left.
    const onward = ok => !canScan ? [{ label: 'Back to ' + rp.backLabel(page), cls: 'primary', action: back }]
      : ok ? [{ label: 'Back to ' + rp.backLabel(page), cls: 'primary', action: back }, { label: 'Scan again', action: () => again() }] : [{ label: 'Scan again', cls: 'primary', action: () => again() }];
    const removeEmpty = async () => {
      const paths = ticks.filter(t => t.checked).map(t => t.dataset.path);
      // None ticked: they are all kept, as Back or Scan again keeps them.
      if (!paths.length) return r.Updated ? back() : again();
      try {
        const e = await api(rp.routes.removeEmpty, 'POST', { paths });
        openModal('Empty folders', [h('p', { text: e.Removed + ' moved to the Recycle Bin, ' + e.LeftAlone + ' left alone.' + (r.Updated && !e.Updated ? staleText : '') }), h('div', { class: 'modal-list' }, ...e.Lines.map(l => h('div', { text: l }))),
          e.CsvPath ? h('p', { class: 'muted small', text: 'Decisions CSV: ' + e.CsvPath }) : null],
          onward(r.Updated && e.Updated));
      } catch (err) { notify(err.message, 'error'); }
    };
    openModal('Done', [h('p', { text: r.Recycled + ' moved to the Recycle Bin, ' + (r.Parked ? r.Parked + ' moved to _to_delete on their own drive, ' : '') + r.LeftAlone + ' left alone.' + (r.Updated ? DONE_TEXT.updated : staleText) }),
      r.Halted ? h('div', { class: 'warn-box', text: '⛔ Stopped: ' + r.Halted }) : null,
      emptyBox,
      h('p', { class: 'muted small', text: [r.ReportPath && 'Report: ' + r.ReportPath, r.CsvPath && 'Decisions CSV: ' + r.CsvPath].filter(Boolean).join(' · ') }),
      h('div', { class: 'modal-list' }, ...r.Lines.map(l => h('div', { text: l })))],
      onward(r.Updated).concat(empties.length ? [{ label: 'Move ticked empty folders to Recycle Bin', cls: 'danger-solid', action: removeEmpty }] : []));
  } catch (e) { closeModal(); notify(e.message, 'error'); }
}

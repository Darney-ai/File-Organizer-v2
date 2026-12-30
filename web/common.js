// The page helpers both pages share (web\index.html and web\review.html). The server puts this text into each page's
// script at its marker as it reads the pages (Read-PageText, src\Server.ps1), so each page stays one file and its
// security policy (scripts inside the page only) stays as it is. The first helpers need nothing of a page; the requests,
// the notices and the stop box use what both pages have: base, closed, $, noticeTimer, #notice and #fatalBox.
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
function bytes(v) { let n = Number(v || 0), u = ['B','KB','MB','GB','TB'], i = 0; while (n >= 1024 && i < u.length - 1) { n /= 1024; i++; } return (i ? n.toFixed(n >= 100 ? 0 : 1) : n.toFixed(0)) + ' ' + u[i]; }
function num(v) { return Number(v || 0).toLocaleString(); }
function hms(s) { s = Math.max(0, Math.floor(Number(s || 0))); const p = n => String(n).padStart(2, '0'); return p(Math.floor(s / 3600)) + ':' + p(Math.floor(s / 60) % 60) + ':' + p(s % 60); }
function plural(n, word) { return num(n) + ' ' + word + (Number(n) === 1 ? '' : 's'); }
function leaf(p) { const parts = String(p).replace(/\\+$/, '').split('\\'); return parts[parts.length - 1] || p; }
async function api(route, method = 'GET', payload = null) {
  // After Quit, or once the organizer is gone, the page asks nothing more (a removal still waiting for its status stops too).
  if (closed && route !== '/api/quit') throw new Error('The organizer is closed.');
  const opts = { method, headers: {}, cache: 'no-store' };
  if (payload !== null) { opts.headers['Content-Type'] = 'application/json'; opts.body = JSON.stringify(payload); }
  const response = await fetch(base + route, opts);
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

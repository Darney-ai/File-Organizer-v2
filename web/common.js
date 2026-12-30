// The page helpers both pages share (web\index.html and web\review.html): they need nothing of a page. The server puts
// this text into each page's script at its marker as it reads the pages (Read-PageText, src\Server.ps1), so each page
// stays one file and its security policy (scripts inside the page only) stays as it is.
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

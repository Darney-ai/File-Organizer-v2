// The DOM stand-in the page tests share (page-test.js for web\index.html, review-test.js for web\review.html): just
// enough of an element for the pages' own code, with listeners recorded and run only by a check.
'use strict';
class El {
  constructor(tag) { this.tagName = String(tag).toUpperCase(); this.children = []; this.parent = null; this.attrs = {}; this.listeners = {}; this._text = ''; this.className = ''; this.style = {}; this.dataset = {}; this.hidden = false; this.value = ''; this.checked = false; this.disabled = false; this.id = ''; }
  get childNodes() { return this.children; }
  // In the page: inside one of the page's own elements (marked inPage by the test's document: those getElementById
  // gives, and the body). An element the page's code has just made is not, until it is appended there.
  get isConnected() { let e = this; while (e.parent) e = e.parent; return e.inPage === true; }
  get firstChild() { return this.children[0] || null; }
  get lastChild() { return this.children[this.children.length - 1] || null; }
  get textContent() { return this._text + this.children.map(c => c.textContent).join(''); }
  set textContent(v) { this._detachAll(); this._text = String(v); }
  _detachAll() { for (const c of this.children) c.parent = null; this.children = []; }
  get classList() { const el = this; return { toggle(c, on) { const s = new Set(el.className.split(' ').filter(Boolean)); if (on === undefined ? !s.has(c) : on) s.add(c); else s.delete(c); el.className = [...s].join(' '); }, add(c) { this.toggle(c, true); }, remove(c) { this.toggle(c, false); }, contains(c) { return el.className.split(' ').includes(c); } }; }
  setAttribute(k, v) { this.attrs[k] = String(v); if (k === 'id') this.id = String(v); if (k.startsWith('data-')) this.dataset[k.slice(5)] = String(v); }
  getAttribute(k) { return this.attrs[k]; }
  addEventListener(t, f) { (this.listeners[t] = this.listeners[t] || []).push(f); }
  dispatch(t, e = {}) { for (const f of this.listeners[t] || []) f(Object.assign({ target: this, preventDefault() {} }, e)); }
  click() { this.dispatch('click'); }
  // A browser shows null or undefined given as a child as the text "null" or "undefined", and so does this stand-in;
  // each one given is also recorded (El.strayKids: the element it went into), for the checks that none was.
  _adopt(n) { if (n === null || n === undefined) El.strayKids.push(this.tagName.toLowerCase() + (this.id ? '#' + this.id : '') + (this.className ? '.' + this.className.trim().split(/\s+/).join('.') : '')); if (!(n instanceof El)) { const t = new El('#text'); t._text = String(n); n = t; } if (n.parent) n.parent.children.splice(n.parent.children.indexOf(n), 1); n.parent = this; return n; }
  append(...ns) { for (const n of ns) this.children.push(this._adopt(n)); }
  appendChild(n) { this.append(n); return n; }
  replaceChildren(...ns) { this._detachAll(); this.append(...ns); }
  after(...ns) { const p = this.parent; let i = p.children.indexOf(this); for (const n of ns) { const a = p._adopt(n); i = p.children.indexOf(this) + 1 + ns.indexOf(n); p.children.splice(i, 0, a); } }
  remove() { if (this.parent) { this.parent.children.splice(this.parent.children.indexOf(this), 1); this.parent = null; } }
  replaceWith(...ns) { const p = this.parent; const i = p.children.indexOf(this); this.remove(); const adopted = ns.map(n => p._adopt(n)); p.children.splice(i, 0, ...adopted); }
  get parentElement() { return this.parent; }
  contains(n) { for (let e = n; e; e = e.parent) if (e === this) return true; return false; }
  closest(sel) { let e = this; const tag = sel.toUpperCase(); while (e) { if (e.tagName === tag) return e; e = e.parent; } return null; }
  // Simple selectors ('tag', '.class', 'tag.class'), and several of them for descendants ('.modal-actions button.primary').
  querySelectorAll(sel) {
    const out = [];
    const parts = sel.trim().split(/\s+/).map(p => { const [tag, ...cls] = p.split('.'); return e => (!tag || e.tagName === tag.toUpperCase()) && cls.every(c => e.className.split(' ').includes(c)); });
    const want = parts[parts.length - 1], above = parts.slice(0, -1);
    const fits = e => { let i = above.length - 1; for (let a = e.parent; a && i >= 0; a = a.parent) if (above[i](a)) i--; return i < 0; };
    const walk = e => { for (const c of e.children) { if (want(c) && fits(c)) out.push(c); walk(c); } }; walk(this); return out;
  }
  querySelector(sel) { return this.querySelectorAll(sel)[0] || null; }
  scrollIntoView() {} focus() {} select() {}
}
El.strayKids = [];
// The focus as a browser keeps it, for the dialog checks: focus() moves it there and runs the document's focusin
// listeners, and once the element with the focus leaves the page (drawn again, say), the focus is on the body. Returns
// the function that puts the stand-in's own focus() back.
function trackFocus(document) {
  const own = El.prototype.focus; let focused = null;
  El.prototype.focus = function () { focused = this; for (const f of document.listeners.focusin || []) f({ target: this }); };
  Object.defineProperty(document, 'activeElement', { configurable: true, get: () => focused && focused.isConnected ? focused : document.body || null, set: v => { focused = v; } });
  return () => { El.prototype.focus = own; delete document.activeElement; };
}
// A page as the organizer serves it, as Read-PageText (src\Server.ps1) makes it: what both pages share, next to the
// page, put in at its markers: the styles (web\common.css) where its stylesheet says /*__COMMON_CSS__*/, then the page
// helpers (web\common.js) where its script says __COMMON__.
function servedPage(file) {
  const fs = require('fs'), path = require('path'), dir = path.dirname(file);
  return fs.readFileSync(file, 'utf8').split('/*__COMMON_CSS__*/').join(fs.readFileSync(path.join(dir, 'common.css'), 'utf8'))
    .split('__COMMON__').join(fs.readFileSync(path.join(dir, 'common.js'), 'utf8'));
}
module.exports = { El, servedPage, trackFocus };

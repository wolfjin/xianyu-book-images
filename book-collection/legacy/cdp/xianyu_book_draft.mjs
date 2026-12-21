#!/usr/bin/env node
// Save book listings to Xianyu drafts using an already logged-in Chrome via CDP.
// Usage:
//   1) Start Chrome with --remote-debugging-port=9222 and log in to goofish.com
//   2) node xianyu_book_draft.mjs books.json --dry-run
//   3) node xianyu_book_draft.mjs books.json --save-draft
// books.json: [{ images:["cover.jpg"], title:"...", isbn:"...", category:"童书育儿", country:"中国大陆", condition:"全新", description:"..." }]
import fs from 'node:fs';
import path from 'node:path';

const PORT = Number(process.env.CDP_PORT || 9222);
const args = process.argv.slice(2);
const specFile = args.find(a => !a.startsWith('--'));
const DRY = args.includes('--dry-run');
const SAVE = args.includes('--save-draft');
if (!specFile) { console.error('用法: node xianyu_book_draft.mjs books.json [--dry-run|--save-draft]'); process.exit(1); }

const sleep = ms => new Promise(r => setTimeout(r, ms));
const books = JSON.parse(fs.readFileSync(specFile, 'utf8'));
const baseDir = path.dirname(path.resolve(specFile));

class CDP {
  constructor(wsUrl) { this.ws = new WebSocket(wsUrl); this.id = 0; this.pending = new Map(); }
  async open() {
    await new Promise((res, rej) => { this.ws.onopen = res; this.ws.onerror = rej; });
    this.ws.onmessage = e => {
      const m = JSON.parse(e.data);
      if (m.id && this.pending.has(m.id)) {
        const { resolve, reject } = this.pending.get(m.id); this.pending.delete(m.id);
        m.error ? reject(new Error(JSON.stringify(m.error))) : resolve(m.result);
      }
    };
  }
  send(method, params = {}) {
    return new Promise((resolve, reject) => {
      const id = ++this.id; this.pending.set(id, { resolve, reject });
      this.ws.send(JSON.stringify({ id, method, params }));
    });
  }
  async eval(expr) {
    const r = await this.send('Runtime.evaluate', { expression: expr, awaitPromise: true, returnByValue: true });
    if (r.exceptionDetails) throw new Error(r.exceptionDetails.text || 'eval error');
    return r.result?.value;
  }
  close() { this.ws.close(); }
}

async function getPage() {
  const list = await (await fetch(`http://127.0.0.1:${PORT}/json`)).json();
  let t = list.find(x => x.type === 'page' && x.url.includes('goofish.com'));
  if (!t) {
    const r = await fetch(`http://127.0.0.1:${PORT}/json/new?${encodeURIComponent('https://www.goofish.com/publish')}`, { method: 'PUT' });
    t = await r.json();
  }
  const cdp = new CDP(t.webSocketDebuggerUrl); await cdp.open();
  await cdp.send('Page.enable'); await cdp.send('Runtime.enable'); await cdp.send('DOM.enable');
  return cdp;
}

async function navigate(cdp) {
  await cdp.send('Page.navigate', { url: 'https://www.goofish.com/publish' });
  await sleep(4000);
  // wait up to 15s for form
  for (let i = 0; i < 15; i++) {
    if (await cdp.eval(`!!document.querySelector('[contenteditable=true]') || !!document.querySelector('input[type=file]')`)) return;
    await sleep(1000);
  }
}

async function uploadFiles(cdp, files) {
  const abs = files.map(f => path.resolve(baseDir, f));
  const r = await cdp.send('Runtime.evaluate', { expression: `document.querySelector('input[type=file]')` });
  const objectId = r.result?.objectId;
  if (!objectId) return { ok: false, reason: 'no file input' };
  await cdp.send('DOM.setFileInputFiles', { files: abs, objectId });
  await sleep(2500);
  return { ok: true, count: abs.length };
}

async function fillDescription(cdp, desc) {
  const d = JSON.stringify(desc);
  return cdp.eval(`(() => {
    const el = document.querySelector('[contenteditable=true]');
    if (!el) return {ok:false, reason:'no desc'};
    el.focus();
    const range = document.createRange(); range.selectNodeContents(el);
    const sel = window.getSelection(); sel.removeAllRanges(); sel.addRange(range);
    document.execCommand('insertText', false, ${d});
    el.dispatchEvent(new InputEvent('input', {bubbles:true, inputType:'insertText', data:${d}}));
    return {ok:true, len:(el.innerText||'').length};
  })()`);
}

async function selectOption(cdp, labelHint, optionText) {
  return cdp.eval(`(async () => {
    const hint = ${JSON.stringify(labelHint)}, opt = ${JSON.stringify(optionText)};
    const all = [...document.querySelectorAll('*')];
    let host = all.find(e => (e.children || []).length === 0 && (e.innerText||'').trim() === hint);
    let sel = null;
    if (host) {
      let p = host; for (let k=0; k<4 && p; k++) { sel = p.querySelector?.('.ant-select-selector'); if (sel) break; p = p.parentElement; }
    }
    if (!sel) sel = document.querySelector('.ant-select-selector');
    if (!sel) return {ok:false, reason:'no select for ' + hint};
    sel.scrollIntoView({block:'center'});
    ['mousedown','mouseup','click'].forEach(t => sel.dispatchEvent(new MouseEvent(t,{bubbles:true,cancelable:true,view:window})));
    await new Promise(r => setTimeout(r, 700));
    const opts = [...document.querySelectorAll('.ant-select-item-option')];
    const o = opts.find(e => (e.innerText||'').trim() === opt) || opts.find(e => (e.innerText||'').trim().includes(opt));
    if (!o) return {ok:false, reason:'no option ' + opt, seen: opts.map(e => (e.innerText||'').trim())};
    ['mousedown','mouseup','click'].forEach(t => o.dispatchEvent(new MouseEvent(t,{bubbles:true,cancelable:true,view:window})));
    await new Promise(r => setTimeout(r, 600));
    return {ok:true};
  })()`);
}

async function fillInputByHint(cdp, hint, value) {
  return cdp.eval(`(() => {
    const hint = ${JSON.stringify(hint)}, value = ${JSON.stringify(value)};
    const inputs = [...document.querySelectorAll('input')];
    const el = inputs.find(i => (i.placeholder||'').includes(hint) || (i.getAttribute('aria-label')||'').includes(hint) ||
      (i.parentElement?.parentElement?.innerText || '').includes(hint) || (i.closest('div')?.innerText || '').includes(hint));
    if (!el) return {ok:false, reason:'no input for ' + hint};
    el.focus();
    const setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set;
    setter.call(el, value);
    el.dispatchEvent(new Event('input', {bubbles:true}));
    el.dispatchEvent(new Event('change', {bubbles:true}));
    el.blur();
    return {ok:true, value: el.value};
  })()`);
}

async function clickText(cdp, text) {
  return cdp.eval(`(() => {
    const text = ${JSON.stringify(text)};
    const els = [...document.querySelectorAll('div,span,label,button,a')];
    const el = els.filter(e => (e.innerText||'').trim() === text).sort((a,b) => (a.innerText||'').length - (b.innerText||'').length)[0];
    if (!el) return {ok:false, reason:'no text ' + text};
    el.scrollIntoView({block:'center'});
    ['mousedown','mouseup','click'].forEach(t => el.dispatchEvent(new MouseEvent(t,{bubbles:true,cancelable:true,view:window})));
    return {ok:true};
  })()`);
}

async function saveDraft(cdp) {
  return cdp.eval(`(() => {
    const bs = [...document.querySelectorAll('button,div,span')].filter(e => /^存草稿$/.test((e.innerText||'').trim()));
    if (!bs.length) return {ok:false, reason:'no 存草稿 button'};
    const el = bs[0]; el.scrollIntoView({block:'center'});
    ['mousedown','mouseup','click'].forEach(t => el.dispatchEvent(new MouseEvent(t,{bubbles:true,cancelable:true,view:window})));
    return {ok:true};
  })()`);
}

function autoDescription(b) {
  return b.description || `${b.title}${b.isbn ? '（ISBN：' + b.isbn + '）' : ''}，${b.condition || '全新'}，正版图书，实拍如图，需要的可以直接拍。`;
}

const cdp = await getPage();
const results = [];
for (const b of books) {
  try {
    await navigate(cdp);
    const report = { title: b.title, isbn: b.isbn };
    if (b.images?.length) report.upload = await uploadFiles(cdp, b.images);
    report.desc = await fillDescription(cdp, autoDescription(b));
    if (b.category) report.category = await selectOption(cdp, '分类', b.category);
    if (b.isbn) report.isbnField = await fillInputByHint(cdp, 'ISBN', b.isbn);
    if (b.country) report.country = await selectOption(cdp, '出版国家', b.country);
    if (b.condition) report.condition = await clickText(cdp, b.condition);
    await sleep(1000);
    if (SAVE && !DRY) { report.saveDraft = await saveDraft(cdp); await sleep(2000); }
    report.url = await cdp.eval('location.href');
    results.push(report);
  } catch (e) {
    results.push({ title: b.title, error: String(e) });
  }
}
console.log(JSON.stringify(results, null, 2));
cdp.close();

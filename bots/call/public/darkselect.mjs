// Dark option list for <select>: Rune's browser draws the native popup white and ignores option CSS.
// The <select> stays the source of truth (value, options, 'change' events); only its popup is replaced.
let open = null; // { sel, list, cleanup }

function close() {
  if (!open) return;
  const o = open; open = null;
  o.cleanup();
  o.list.remove();
  o.sel.setAttribute('aria-expanded', 'false');
  o.sel.focus({ preventScroll: true });
}

function choose(sel, value) {
  if (sel.value !== value) {
    sel.value = value;
    sel.dispatchEvent(new Event('input', { bubbles: true }));
    sel.dispatchEvent(new Event('change', { bubbles: true }));
  }
  close();
}

function show(sel) {
  if (open?.sel === sel) { close(); return; }
  close();
  if (sel.disabled || sel.options.length === 0) return;
  const list = document.createElement('div');
  list.className = 'dsel-list';
  list.setAttribute('role', 'listbox');
  let active = Math.max(0, sel.selectedIndex);
  const items = [...sel.options].map((opt, i) => {
    const it = document.createElement('div');
    it.className = 'dsel-item';
    it.setAttribute('role', 'option');
    it.textContent = opt.textContent;
    if (opt.disabled) it.setAttribute('aria-disabled', 'true');
    if (i === sel.selectedIndex) it.setAttribute('aria-selected', 'true');
    it.addEventListener('mousedown', (e) => e.preventDefault());
    it.addEventListener('click', () => { if (!opt.disabled) choose(sel, opt.value); });
    it.addEventListener('mousemove', () => mark(i));
    list.appendChild(it);
    return it;
  });
  function mark(i) {
    items[active]?.classList.remove('active');
    active = i; items[active]?.classList.add('active');
  }
  mark(active);
  document.body.appendChild(list);

  // Place it under the select, or above when there is more room there.
  const r = sel.getBoundingClientRect(), vh = innerHeight, gap = 4;
  const below = vh - r.bottom - gap - 8, above = r.top - gap - 8;
  const up = below < 200 && above > below;
  list.style.left = `${r.left}px`;
  list.style.width = `${r.width}px`;
  list.style.maxHeight = `${Math.max(120, Math.min(320, up ? above : below))}px`;
  if (up) list.style.bottom = `${vh - r.top + gap}px`; else list.style.top = `${r.bottom + gap}px`;
  items[active]?.scrollIntoView({ block: 'nearest' });
  sel.setAttribute('aria-expanded', 'true');

  const onDoc = (e) => { if (!list.contains(e.target) && e.target !== sel) close(); };
  const onKey = (e) => {
    if (e.key === 'Escape' || e.key === 'Tab') { e.preventDefault(); close(); return; }
    if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
      e.preventDefault();
      const step = e.key === 'ArrowDown' ? 1 : -1;
      let i = active;
      do { i = Math.min(items.length - 1, Math.max(0, i + step)); } while (sel.options[i].disabled && i > 0 && i < items.length - 1);
      mark(i); items[i].scrollIntoView({ block: 'nearest' });
      return;
    }
    if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); if (!sel.options[active].disabled) choose(sel, sel.options[active].value); }
  };
  const onMove = (e) => { if (!list.contains(e.target)) close(); };
  document.addEventListener('mousedown', onDoc, true);
  document.addEventListener('keydown', onKey, true);
  document.addEventListener('scroll', onMove, true);
  addEventListener('resize', close);
  open = { sel, list, cleanup() {
    document.removeEventListener('mousedown', onDoc, true);
    document.removeEventListener('keydown', onKey, true);
    document.removeEventListener('scroll', onMove, true);
    removeEventListener('resize', close);
  } };
}

export function darkSelect(sel) {
  if (sel.dataset.dsel) return;
  sel.dataset.dsel = '1';
  sel.setAttribute('aria-haspopup', 'listbox');
  sel.addEventListener('mousedown', (e) => { if (e.button !== 0) return; e.preventDefault(); sel.focus({ preventScroll: true }); show(sel); });
  sel.addEventListener('keydown', (e) => {
    if (open?.sel === sel) return; // handled by the open list
    if (e.key === 'Enter' || e.key === ' ' || e.key === 'ArrowDown' || e.key === 'ArrowUp' || (e.altKey && e.key === 'ArrowDown')) { e.preventDefault(); show(sel); }
  });
}

export function darkSelectAll(root = document) { root.querySelectorAll('select').forEach(darkSelect); }
export const closeDarkSelect = close;

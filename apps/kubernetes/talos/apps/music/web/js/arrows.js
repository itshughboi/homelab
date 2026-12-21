// Moving with the arrow keys, as on a TV remote: to the nearest thing in that direction.
const SEL = 'a[href], button:not(:disabled), input:not(:disabled), [tabindex="0"]';
export function arrows(e, root) {
  const dir = e.key.slice(5), from = root.contains(document.activeElement) && document.activeElement !== document.body ? document.activeElement : null;
  // The page first; the bar and the menu only when the page ends in that direction.
  const page = root === document.body && document.activeElement.closest('main');
  if (page && !e.whole && document.activeElement !== page && arrows({ key: e.key }, page)) return true;
  const all = [...root.querySelectorAll(SEL)].filter((x) => x.tabIndex >= 0 && !x.matches('.thin') && x.checkVisibility({ visibilityProperty: true }) && !x.closest('[hidden]'));
  if (!from) { const first = all.find((x) => x.getBoundingClientRect().top >= 0 && !x.closest('.nav')) || all[0]; first?.focus(); return !!first; }
  if (from.type === 'radio') from.blur();
  const a = from.getBoundingClientRect(), across = dir === 'Left' || dir === 'Right', sign = dir === 'Right' || dir === 'Down' ? 1 : -1;
  let best = null, score = Infinity;
  for (const x of all) {
    if (x === from || from.contains(x)) continue;
    const b = x.getBoundingClientRect();
    if (!b.width) continue;
    const gap = across ? (sign > 0 ? b.left - a.right : a.left - b.right) : (sign > 0 ? b.top - a.bottom : a.top - b.bottom);
    const edge = across ? (sign > 0 ? b.left - a.left : a.right - b.right) : (sign > 0 ? b.top - a.top : a.bottom - b.bottom);
    if (edge <= 2 || gap < -Math.min(across ? a.width : a.height, across ? b.width : b.height) / 2) continue;
    // How far to the side: none when the two overlap.
    const off = across ? Math.max(0, Math.max(a.top, b.top) - Math.min(a.bottom, b.bottom)) : Math.max(0, Math.max(a.left, b.left) - Math.min(a.right, b.right));
    const mid = across ? Math.abs((a.top + a.bottom - b.top - b.bottom) / 2) : Math.abs((a.left + a.right - b.left - b.right) / 2);
    const s = Math.max(0, gap) + off * (across ? 8 : 3) + mid * (across ? 0.3 : 0.15);
    if (s < score) { score = s; best = x; }
  }
  if (!best) return false;
  best.focus({ preventScroll: true });
  best.scrollIntoView({ block: 'center', inline: 'center', behavior: document.documentElement.classList.contains('still') ? 'auto' : 'smooth' });
  return true;
}

// A few helpers instead of a framework.
export function h(tag, props, ...kids) {
  const [name, ...classes] = tag.split('.'), el = document.createElement(name || 'div');
  if (classes.length) el.className = classes.join(' ');
  for (const [k, v] of Object.entries(props || {})) {
    if (v === undefined || v === null || v === false) continue;
    if (k.startsWith('on')) el.addEventListener(k.slice(2), v);
    else if (k === 'style') for (const [p, x] of Object.entries(v)) el.style.setProperty(p, x);
    else if (k in el && typeof v !== 'string') el[k] = v;
    else el.setAttribute(k, v === true ? '' : v);
  }
  el.append(...kids.flat(9).filter((x) => x !== null && x !== undefined && x !== false));
  return el;
}
const ICONS = {
  play: 'M7 4.5v15l12.5-7.5z', pause: 'M6.5 4.5h4v15h-4zM13.5 4.5h4v15h-4z', next: 'M5 4.5v15l10.5-7.5zM16.5 4.5h3v15h-3z', back: 'M19 4.5v15L8.500 12zM4.500 4.500h3v15h-3z',
  shuffle: '~M3 7h3.500c5 0 6 10 11 10H21M18 14l3 3-3 3M3 17h3.500c1.800 0 3-1.300 4-3M13.500 10c1-1.700 2.200-3 4-3H21M18 4l3 3-3 3', repeat: '~M4 11V9a3 3 0 0 1 3-3h13M17 3l3 3-3 3M20 13v2a3 3 0 0 1-3 3H4M7 21l-3-3 3-3',
  home: '~M4 11l8-7 8 7v9h-5.500v-6h-5v6H4z', artists: '~M12 12a4 4 0 1 0 0-8 4 4 0 0 0 0 8zM4.500 20.500c.8-4 3.700-5.500 7.500-5.500s6.700 1.500 7.500 5.500', search: '~M10.500 17a6.500 6.500 0 1 0 0-13 6.500 6.500 0 0 0 0 13zM15.500 15.500L20.500 20.500', library: '~M5 4v16M10 4v16M14.500 4.500l5 15',
  heart: '~M12 20S4 15.300 4 9.500A4.300 4.300 0 0 1 12 7.300 4.300 4.300 0 0 1 20 9.500C20 15.300 12 20 12 20z', queue: '~M4 6h16M4 12h10M4 18h10M18 12v7M18 12l3 1.500', gear: '~M5 7h8M17 7h2M5 17h2M11 17h8M15 9.500a2.500 2.500 0 1 0 0-5 2.500 2.500 0 0 0 0 5zM9 19.500a2.500 2.500 0 1 0 0-5 2.500 2.500 0 0 0 0 5z',
  down: '~M5 9l7 7 7-7', left: '~M15 5l-7 7 7 7', right: '~M9 5l7 7-7 7', more: 'M12 7.500a1.700 1.700 0 1 0 0-3.400 1.700 1.700 0 0 0 0 3.400zM12 13.700a1.700 1.700 0 1 0 0-3.400 1.700 1.700 0 0 0 0 3.400zM12 19.900a1.700 1.700 0 1 0 0-3.400 1.700 1.700 0 0 0 0 3.400z',
  close: '~M6 6l12 12M18 6L6 18', plus: '~M12 5v14M5 12h14', video: '~M3.500 6.500h11v11h-11zM14.500 10.500l6-3v9l-6-3', moon: '~M19.500 14A8 8 0 0 1 10 4.500 8 8 0 1 0 19.500 14z', volume: '~M4 9.500v5h3.500L12 18.500v-13L7.500 9.500zM15.500 9a4.500 4.500 0 0 1 0 6M18 6.500a8 8 0 0 1 0 11', mute: '~M4 9.500v5h3.500L12 18.500v-13L7.500 9.500zM16 9.500l5 5M21 9.500l-5 5',
  check: '~M5 12.500l4.500 4.500L19 7.500', grip: '~M5 9h14M5 15h14', trash: '~M5 7h14M9.500 7V4.500h5V7M7 7l1 13h8l1-13', versions: '~M4 5h16M4 10h16M4 15h9M4 20h9M17 14v6M14 17h6',
};
export function icon(name) {
  const line = ICONS[name][0] === '~', s = document.createElementNS('http://www.w3.org/2000/svg', 'svg'), p = document.createElementNS(s.namespaceURI, 'path');
  s.setAttribute('viewBox', '0 0 24 24'); s.setAttribute('class', 'i i-' + name + (line ? ' line' : '')); s.setAttribute('aria-hidden', 'true');
  p.setAttribute('d', line ? ICONS[name].slice(1) : ICONS[name]); s.append(p);
  return s;
}
export const button = (name, label, onclick, cls = '', props = {}) => h('button.icon' + (cls ? '.' + cls : ''), { type: 'button', 'aria-label': label, title: label, onclick, ...props }, icon(name));
export const debounce = (f, ms) => { let t; return (...a) => { clearTimeout(t); t = setTimeout(() => f(...a), ms); }; };

// The colour of a cover, for the light behind it: the strongest one that is neither black nor white.
const tints = new Map();
export function tint(url) {
  if (!tints.has(url)) tints.set(url, new Promise((ok) => {
    const img = new Image();
    img.onerror = () => ok(null);
    img.onload = () => {
      const c = document.createElement('canvas'), n = 24; c.width = c.height = n;
      const x = c.getContext('2d', { willReadFrequently: true }); x.drawImage(img, 0, 0, n, n);
      const d = x.getImageData(0, 0, n, n).data, bins = new Array(24).fill(0).map(() => [0, 0, 0]);
      for (let i = 0; i < d.length; i += 4) {
        const r = d[i] / 255, g = d[i + 1] / 255, b = d[i + 2] / 255, hi = Math.max(r, g, b), lo = Math.min(r, g, b), k = hi - lo, l = (hi + lo) / 2;
        if (k < 0.12 || l < 0.1 || l > 0.93) continue;
        const hue = (hi === r ? ((g - b) / k + 6) % 6 : hi === g ? (b - r) / k + 2 : (r - g) / k + 4) * 60, w = k * (1 - Math.abs(l - 0.5)), q = bins[Math.floor(hue / 15) % 24];
        q[0] += w; q[1] += hue * w; q[2] += k / (1 - Math.abs(2 * l - 1) || 1) * w;
      }
      const best = bins.sort((a, b) => b[0] - a[0])[0];
      ok(best[0] > 1.5 ? { h: Math.round(best[1] / best[0]), s: Math.round(Math.min(0.85, Math.max(0.35, best[2] / best[0])) * 100) } : null);
    };
    img.src = url;
  }));
  return tints.get(url);
}

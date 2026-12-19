// What this device remembers: settings and the queue (localStorage), the shelf (IndexedDB: too big).
const read = (k, d) => { try { return JSON.parse(localStorage.getItem('music.' + k)) ?? d; } catch { return d; } };
const write = (k, v) => { try { localStorage.setItem('music.' + k, JSON.stringify(v)); } catch { /* full or private: it works without */ } };

const db = () => new Promise((ok, no) => { const r = indexedDB.open('music', 1); r.onupgradeneeded = () => r.result.createObjectStore('big'); r.onsuccess = () => ok(r.result); r.onerror = () => no(r.error); });

export const DEFAULTS = { wifi: 'lossless', mobile: 'normal', auto: true, theme: 'dark', tv: 'auto', motion: true, simple: false, tint: true, remaining: false };
export const store = {
  read, write,
  settings: { ...DEFAULTS, ...read('settings', {}) },
  set(k, v) { this.settings[k] = v; write('settings', this.settings); dispatchEvent(new CustomEvent('setting', { detail: k })); },
  async big(k, v) {
    try {
      const d = await db(), t = d.transaction('big', v === undefined ? 'readonly' : 'readwrite').objectStore('big'), r = v === undefined ? t.get(k) : t.put(v, k);
      return await new Promise((ok, no) => { r.onsuccess = () => ok(r.result); r.onerror = () => no(r.error); });
    } catch { return undefined; }
  },
};

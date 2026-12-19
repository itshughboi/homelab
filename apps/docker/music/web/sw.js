/* eslint-env serviceworker */
// Lets the app open at once, and without a connection show what it last knew. Sound is never kept here.
const SHELL = 'shell-1', ART = 'art-1';
self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', (e) => e.waitUntil((async () => { for (const k of await caches.keys()) if (k !== SHELL && k !== ART) await caches.delete(k); await clients.claim(); })()));
self.addEventListener('fetch', (e) => {
  const u = new URL(e.request.url);
  if (e.request.method !== 'GET' || u.origin !== location.origin) return;
  if (u.pathname === '/rest/getCoverArt.view') {
    e.respondWith((async () => {
      const c = await caches.open(ART), hit = await c.match(e.request);
      if (hit) return hit;
      const r = await fetch(e.request);
      if (r.ok && /^image/.test(r.headers.get('content-type') || '')) { c.put(e.request, r.clone()); if (Math.random() < 0.02) c.keys().then((k) => k.slice(0, Math.max(0, k.length - 1500)).forEach((x) => c.delete(x))); }
      return r;
    })());
  } else if (!/^\/(rest|extra|ping)/.test(u.pathname)) {
    // The newest when there is a connection, the last one seen when there is not.
    e.respondWith((async () => {
      const c = await caches.open(SHELL);
      try { const r = await fetch(e.request); if (r.ok && r.type === 'basic' && !r.redirected) c.put(e.request, r.clone()); return r; } catch (x) { const hit = await c.match(e.request, { ignoreSearch: true }) || e.request.mode === 'navigate' && await c.match('/'); if (hit) return hit; throw x; }
    })());
  }
});

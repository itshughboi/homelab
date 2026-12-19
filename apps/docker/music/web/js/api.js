// Everything the player asks: Navidrome (the Subsonic API under /rest) and what the show archive
// knows (/extra). No password here: nginx says who is listening, after the Pocket ID sign-in.
import { store } from './store.js';

const BASE = { v: '1.16.1', c: 'music', f: 'json' };
const query = (o) => { const p = new URLSearchParams(); for (const [k, v] of Object.entries({ ...BASE, ...o })) for (const x of [v].flat()) if (x !== undefined && x !== null) p.append(k, x); return p; };

export async function ask(name, params = {}, post = false) {
  const r = await fetch(`/rest/${name}.view${post ? '' : '?' + query(params)}`, post ? { method: 'POST', body: query(params) } : {});
  if (!/json/.test(r.headers.get('content-type') || '')) throw new Error(r.ok ? 'You are signed out. Reload the page to sign in.' : `The music server does not answer (${r.status}).`);
  const a = (await r.json())['subsonic-response'];
  if (a.status !== 'ok') throw new Error(a.error?.message || 'The music server refused this.');
  return a;
}
export const extra = async (path) => { const r = await fetch(`/extra/${path}`); if (!r.ok) throw new Error(r.status); return r.json(); };

export const cover = (id, size) => id ? `/rest/getCoverArt.view?${query({ id, size })}` : '';

// What a setting means on the wire. `raw`: the sound as it is in the file.
export const QUALITY = {
  lossless: { name: 'Lossless', about: 'The recording itself, bit for bit', kbps: 0 },
  high: { name: 'High', about: 'Opus 256: hard to tell apart', kbps: 256 },
  normal: { name: 'Normal', about: 'Opus 160: good on any connection', kbps: 160 },
  saver: { name: 'Data saver', about: 'Opus 96: about 45 MB an hour', kbps: 96 },
};
export function stream(song, quality, seconds) {
  const p = { id: song.id };
  if (quality.raw) p.format = song.suffix === 'flac' ? 'raw' : 'flac';
  else { p.format = 'opus'; p.maxBitRate = quality.kbps; if (seconds) p.timeOffset = Math.floor(seconds); }
  return `/rest/stream.view?${query(p)}`;
}

// ---- shows --------------------------------------------------------------------------------------
const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
export const day = (iso) => { const [y, m, d] = iso.split('-').map(Number); return { y, m, d, mon: MONTHS[m - 1], date: new Date(y, m - 1, d, 12) }; };
export const spoken = (iso) => day(iso).date.toLocaleDateString('en-US', { weekday: 'long', month: 'long', day: 'numeric', year: 'numeric' });

// "2025-07-15 Margaret Court Arena, Melbourne, AUS" or "2025/07/15 Melbourne, AUS"
export function asShow(a) {
  const m = /^(\d{4})[-/](\d\d)[-/](\d\d)\s*(.*)$/.exec(a.name || a.album || '');
  const ok = m && +m[2] >= 1 && +m[2] <= 12 && +m[3] >= 1 && +m[3] <= 31;
  const place = ok ? m[4] : '', bits = place.split(', ');
  return { id: a.id, name: a.name, artist: a.artist || 'Unknown', artistId: a.artistId, cover: a.coverArt, songs: a.songCount, duration: a.duration, created: a.created,
    plays: a.playCount || 0, played: a.played || '', starred: a.starred || '', year: ok ? +m[1] : a.year || 0, date: ok ? `${m[1]}-${m[2]}-${m[3]}` : '',
    venue: bits.length > 2 ? bits.slice(0, -2).join(', ') : bits[0] || a.name, city: bits.length > 2 ? bits.slice(-2).join(', ') : bits.slice(1).join(', ') };
}

// The whole shelf, kept in the browser: lists, years and "on this day" are then instant.
export const shelf = { shows: [], byId: new Map(), artists: [], facts: {} };
function put(shows) {
  shelf.shows = shows; shelf.byId = new Map(shows.map((s) => [s.id, s]));
  const by = new Map();
  for (const s of shows) { const a = by.get(s.artistId) || { id: s.artistId, name: s.artist, shows: [] }; a.shows.push(s); by.set(s.artistId, a); }
  shelf.artists = [...by.values()].sort((a, b) => a.name.replace(/^the /i, '').localeCompare(b.name.replace(/^the /i, '')));
  for (const a of shelf.artists) a.shows.sort((x, y) => (y.date || '').localeCompare(x.date || ''));
}
export async function loadShelf(changed) {
  const old = await store.big('shelf');
  if (old?.length) { put(old); changed(); }
  const all = [];
  for (let offset = 0; ; offset += 500) {
    const part = (await ask('getAlbumList2', { type: 'alphabeticalByArtist', size: 500, offset })).albumList2.album || [];
    all.push(...part.map(asShow));
    if (part.length < 500) break;
  }
  const fresh = JSON.stringify(all) !== JSON.stringify(old);
  put(all);
  if (fresh) { store.big('shelf', all); changed(); }
  extra('music').then((f) => { shelf.facts = f; changed(); }).catch(() => {});      // the archive may be down: the music plays on
}
export const facts = (s) => shelf.facts[`${s.artist}|${s.date}`] || null;

const kept = new Map();
export async function show(id) {
  if (!kept.has(id)) {
    const a = (await ask('getAlbum', { id })).album;
    if (kept.size > 60) kept.delete(kept.keys().next().value);
    kept.set(id, { ...asShow(a), songs: a.song || [] });
  }
  return kept.get(id);
}
export const forget = (id) => kept.delete(id);

// Song titles as people say them: "Meatstick >" and "Meatstick (Reprise)" are versions of Meatstick.
export const plain = (t) => t.toLowerCase().replace(/[’‘`]/g, "'").replace(/\s*[([].*?[)\]]/g, '').replace(/\s*(>|->|→|\*|#)+\s*$/g, '').replace(/\s+(reprise|jam)$/, '').trim();

// The setlist by set. The archive knows the sets; the files only know the order. Matched in order.
export function bySet(songs, sets) {
  const discs = [...new Set(songs.map((s) => s.discNumber || 1))];
  if (!sets?.length) return discs.length < 2 ? [{ name: '', songs }] : discs.map((d, i) => ({ name: `Set ${i + 1}`, songs: songs.filter((s) => (s.discNumber || 1) === d) }));
  const ends = [];
  let at = 0;
  for (const [, titles] of sets) {
    const left = titles.map(plain);
    let last = -1;
    for (let i = at; i < songs.length && i < at + left.length + 4; i++) if (left.includes(plain(songs[i].title))) last = i;
    if (last < 0) return [{ name: '', songs }];
    ends.push(last + 1); at = last + 1;
  }
  ends[ends.length - 1] = songs.length;
  return sets.map(([name], i) => ({ name: name === 'Setlist' ? '' : name, songs: songs.slice(i ? ends[i - 1] : 0, ends[i]) })).filter((s) => s.songs.length);
}

export const clock = (s) => { s = Math.max(0, Math.round(s || 0)); const h = Math.floor(s / 3600), m = Math.floor(s / 60) % 60; return (h ? h + ':' + String(m).padStart(2, '0') : m) + ':' + String(s % 60).padStart(2, '0'); };
export const long = (s) => { const h = Math.floor(s / 3600), m = Math.round(s / 60) % 60; return h ? `${h} h ${m} min` : `${m} min`; };

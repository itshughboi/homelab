// The pages and the player around them.
import { h, icon, button, debounce, tint } from './dom.js';
import { ask, cover, QUALITY, loadShelf, shelf, facts, show, forget, extra, bySet, plain, clock, long, day, spoken, asShow } from './api.js';
import { store } from './store.js';
import { player } from './player.js';
import { can } from './engine.js';
import { arrows } from './arrows.js';

const S = store.settings, root = document.body;
const go = (path) => { location.hash = '#/' + path; };
const link = (path) => '#/' + path;
const thumb = (id, size, cls = '', name = '') => h('span.art' + (cls && '.' + cls), { 'data-i': name ? name[0] : null }, id ? h('img', { src: cover(id, size), loading: 'lazy', decoding: 'async', alt: '', onerror: (e) => e.target.remove() }) : null);
const count = (n, one, many = one + 's') => `${n.toLocaleString('en-US')} ${n === 1 ? one : many}`;

// ---- small pieces ---------------------------------------------------------------------------------
function note(text, action, label) {
  const el = h('div.note', { role: 'status' }, h('span', {}, text), action && h('button', { type: 'button', onclick: () => { action(); el.remove(); } }, label));
  document.querySelectorAll('.note').forEach((x) => x.remove());
  root.append(el); setTimeout(() => el.remove(), action ? 9000 : 4000);
}
const oops = (e) => note(e.message || String(e));
const tryIt = (f) => async (...a) => { try { return await f(...a); } catch (e) { oops(e); } };

function sheet(title, rows) {
  const back = document.activeElement, d = h('dialog.sheet', { onclick: (e) => { if (e.target === d) d.close(); }, onclose: () => { d.remove(); back?.focus?.(); } },
    h('div.sheet-in', {}, title && h('h2', {}, title), rows.filter(Boolean).map((r) => r instanceof Node ? r
      : h('button.row', { type: 'button', 'aria-pressed': r.on === undefined ? undefined : String(!!r.on), onclick: () => { d.close(); r.run(); } }, r.icon && icon(r.icon), h('span', {}, r.name, r.about && h('small', {}, r.about)), r.on && icon('check')))));
  root.append(d); d.showModal();
  return d;
}

const dateBlock = (iso) => { if (!iso) return null; const d = day(iso); return h('span.date', { 'aria-label': spoken(iso) }, h('b', {}, `${d.mon} ${d.d}`), h('i', {}, d.y)); };
const badges = (s) => { const f = facts(s); return f ? [f.paid && h('span.badge', { title: 'You paid for this show' }, 'Purchased'), f.video && h('span.badge', {}, 'Video'), f.gone && h('span.badge.gone', { title: 'No longer offered where it came from' }, 'Only here')] : []; };

function card(s, { artist = true } = {}) {
  return h('a.card', { href: link('show/' + s.id), oncontextmenu: (e) => { e.preventDefault(); showMenu(s); } },
    h('span.art', { 'data-i': s.artist[0] }, s.cover && h('img', { src: cover(s.cover, 320), loading: 'lazy', decoding: 'async', alt: '', onerror: (e) => e.target.remove() }),
      h('span.quick', { role: 'button', tabindex: '-1', 'aria-label': 'Play ' + s.name, onclick: tryIt(async (e) => { e.preventDefault(); e.stopPropagation(); player.set((await show(s.id)).songs); }) }, icon('play'))),
    h('span.card-t', {}, dateBlock(s.date), h('strong', {}, artist ? s.artist : s.venue), h('small', {}, artist ? (s.date ? s.venue : s.name) : s.city || ' '), h('span.badges', {}, badges(s))));
}
const shelfRow = (title, shows, more, opts) => shows.length ? h('section.shelf', {}, h('header', {}, h('h2', {}, title), more && h('a.more', { href: link(more) }, 'All')), h('div.strip', {}, shows.map((s) => card(s, opts)))) : null;

function songRow(s, i, { list, number, where, onplay, remove, drag } = {}) {
  const on = player.song?.id === s.id;
  return h('div.song' + (on ? '.on' : ''), { 'data-song': s.id, oncontextmenu: (e) => { e.preventDefault(); songMenu(s, { remove }); } },
    h('button.song-go', { type: 'button', onclick: onplay || (() => player.set(list, i)), 'aria-label': `Play ${s.title}` },
      where ? thumb(s.coverArt, 96) : h('span.num', {}, number ?? i + 1), h('span.eq', { 'aria-hidden': 'true' }, h('i'), h('i'), h('i')),
      h('span.song-t', {}, h('strong', {}, s.title), where && h('small', {}, where)), h('time', {}, clock(s.duration))),
    heart(s), button('more', 'More for ' + s.title, () => songMenu(s, { remove }), 'dim'), drag);
}
function heart(s) {
  const b = button('heart', s.starred ? 'Remove from favourites' : 'Add to favourites', tryIt(async () => {
    const on = !s.starred; s.starred = on ? new Date().toISOString() : ''; mark();
    await ask(on ? 'star' : 'unstar', { id: s.id });
  }), 'heart');
  const mark = () => { b.classList.toggle('on', !!s.starred); b.setAttribute('aria-pressed', String(!!s.starred)); };
  mark(); return b;
}

function songMenu(s, { remove } = {}) {
  sheet(s.title, [
    { icon: 'next', name: 'Play next', run: () => { player.add([s], true); note('Plays next'); } },
    { icon: 'queue', name: 'Add to the queue', run: () => { player.add([s]); note('Added to the queue'); } },
    { icon: 'versions', name: 'Every version of this song', run: () => go('song/' + encodeURIComponent(s.title)) },
    { icon: 'plus', name: 'Add to a playlist', run: () => addTo([s]) },
    s.albumId && { icon: 'library', name: 'Go to the show', about: s.album, run: () => go('show/' + s.albumId) },
    remove && { icon: 'trash', name: 'Remove from this list', run: remove },
  ]);
}
function showMenu(s) {
  const f = facts(s), songs = async () => (await show(s.id)).songs;
  sheet(`${s.artist} · ${s.date ? `${day(s.date).mon} ${day(s.date).d}, ${s.year}` : s.name}`, [
    { icon: 'play', name: 'Play', run: tryIt(async () => player.set(await songs())) },
    { icon: 'next', name: 'Play next', run: tryIt(async () => { player.add(await songs(), true); note('The show plays next'); }) },
    { icon: 'queue', name: 'Add to the queue', run: tryIt(async () => { player.add(await songs()); note('Added to the queue'); }) },
    { icon: 'plus', name: 'Add to a playlist', run: tryIt(async () => addTo(await songs())) },
    f?.video && { icon: 'video', name: 'Watch in Jellyfin', run: () => window.open('/extra/open/' + f.id, '_blank', 'noopener') },
    { icon: 'artists', name: 'All shows of ' + s.artist, run: () => go('artist/' + s.artistId) },
  ]);
}
const addTo = tryIt(async (songs) => {
  const lists = ((await ask('getPlaylists')).playlists.playlist || []).filter((p) => !p.readonly);
  const put = async (p) => { await ask('updatePlaylist', { playlistId: p.id, songIdToAdd: songs.map((s) => s.id) }, true); note(`Added to ${p.name}`); };
  const name = h('input', { type: 'text', placeholder: 'A new playlist', 'aria-label': 'Name of a new playlist', maxlength: 100 });
  const d = sheet('Add to a playlist', [h('form.inline', { onsubmit: tryIt(async (e) => { e.preventDefault(); if (!name.value.trim()) return; d.close(); await ask('createPlaylist', { name: name.value.trim(), songId: songs.map((s) => s.id) }, true); note(`Made ${name.value.trim()}`); }) }, name, h('button.solid', {}, 'Make')),
    ...lists.map((p) => ({ icon: 'plus', name: p.name, about: count(p.songCount, 'song'), run: tryIt(() => put(p)) }))]);
});

// ---- pages ----------------------------------------------------------------------------------------
const empty = (title, text, action) => h('div.empty', {}, h('h2', {}, title), h('p', {}, text), action);
const today = () => { const d = new Date(); return `${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`; };
const onDay = (md) => shelf.shows.filter((s) => s.date.slice(5) === md).sort((a, b) => a.date.localeCompare(b.date));
let picks = null;
function pick() {            // the same handful all day, so going back to the page finds it again
  const key = new Date().toDateString() + shelf.shows.length;
  if (picks?.key !== key) { let n = [...key].reduce((a, c) => (a * 31 + c.charCodeAt(0)) >>> 0, 7); const r = () => (n = (n * 1103515245 + 12345) >>> 0) / 4294967296, l = [...shelf.shows]; picks = { key, list: Array.from({ length: Math.min(14, l.length) }, () => l.splice(Math.floor(r() * l.length), 1)[0]) }; }
  return picks.list;
}

const pages = {
  home() {
    if (!shelf.shows.length) return h('div', {}, h('h1.hello', {}, 'Encore'), shelf.loaded ? empty('No music yet', 'Navidrome looks for new shows every night. It has not found any so far.') : h('div.wait', {}, 'Opening the library…'));
    const md = today(), anniversary = onDay(md), recent = [...shelf.shows].sort((a, b) => b.created.localeCompare(a.created)), played = shelf.shows.filter((s) => s.played).sort((a, b) => b.played.localeCompare(a.played));
    const star = anniversary.at(-1) || [...shelf.shows].filter((s) => s.date).sort((a, b) => b.date.localeCompare(a.date))[0];
    const el = h('div.home', {}, star && hero(star, anniversary.length ? `On this day, ${new Date().getFullYear() - star.year === 0 ? 'this year' : count(new Date().getFullYear() - star.year, 'year') + ' ago'}` : 'Latest show'),
      shelfRow('Purchased', shelf.shows.filter((s) => facts(s)?.paid).sort((x, y) => y.date.localeCompare(x.date))), shelfRow('Played lately', played.slice(0, 14)), shelfRow('On this day', anniversary.length > 1 ? anniversary.slice(0, -1).reverse() : []),
      shelfRow('New in the library', recent.slice(0, 18), 'shows/new'), shelfRow('Picked for today', pick()),
      h('section.shelf', {}, h('header', {}, h('h2', {}, 'Artists'), h('a.more', { href: link('artists') }, 'All')), h('div.strip', {}, [...shelf.artists].sort((a, b) => b.shows.length - a.shows.length).slice(0, 14).map(artistCard))));
    return el;
  },

  artists() {
    return h('div', {}, h('h1', {}, 'Artists'), h('p.sub', {}, `${count(shelf.artists.length, 'artist')}, ${count(shelf.shows.length, 'show')}`), h('div.grid.faces', {}, shelf.artists.map(artistCard)));
  },

  artist(id, year) {
    const a = shelf.artists.find((x) => x.id === id);
    if (!a) return shelf.loaded ? empty('Not here', 'This artist is not in the library any more.') : h('div.wait', {}, 'Opening…');
    const years = [...new Set(a.shows.map((s) => s.year))].filter(Boolean).sort((x, y) => y - x);
    const list = h('div'), box = h('input', { type: 'search', placeholder: 'Find a venue, city or date', 'aria-label': `Find a show of ${a.name}`, oninput: () => draw() });
    let now = year ? +year : 0;
    const tabs = h('div.years', { role: 'group', 'aria-label': 'Year' }, [0, ...years].map((y) => h('button', { type: 'button', 'data-y': y, onclick: () => { now = y; history.replaceState(null, '', link(`artist/${id}${y ? '/' + y : ''}`)); draw(); } }, y || 'All', h('small', {}, y ? a.shows.filter((s) => s.year === y).length : a.shows.length))));
    const draw = () => {
      tabs.querySelectorAll('button').forEach((b) => b.setAttribute('aria-pressed', String(+b.dataset.y === now)));
      const q = box.value.trim().toLowerCase().split(/\s+/).filter(Boolean), hit = a.shows.filter((s) => (!now || s.year === now) && q.every((w) => `${s.name} ${s.date && spoken(s.date)}`.toLowerCase().includes(w)));
      const groups = now ? [[now, hit]] : years.map((y) => [y, hit.filter((s) => s.year === y)]).concat([['Other', hit.filter((s) => !s.year)]]);
      list.replaceChildren(...groups.filter(([, l]) => l.length).map(([y, l]) => h('section.year', {}, h('h2', {}, y, h('small', {}, count(l.length, 'show'))), h('div.grid', {}, l.map((s) => card(s, { artist: false }))))));
      if (!hit.length) list.replaceChildren(empty('No show like that', 'Try a city, a venue or a month.'));
    };
    draw();
    return h('div', {}, h('div.artist-top', {}, face(a.name, 'wide'), h('div', {}, h('h1', {}, a.name), h('p.sub', {}, `${count(a.shows.length, 'show')}${years.length ? `, ${years.at(-1)}${years.length > 1 ? ' to ' + years[0] : ''}` : ''}, ${long(a.shows.reduce((n, s) => n + s.duration, 0))}`),
      h('div.acts', {}, h('button.solid', { type: 'button', onclick: tryIt(async () => { const s = a.shows[Math.floor(Math.random() * a.shows.length)]; player.set((await show(s.id)).songs); go('show/' + s.id); }) }, icon('shuffle'), 'A random show'),
        h('button.ghost', { type: 'button', onclick: tryIt(async () => { const r = (await ask('getRandomSongs', { size: 500 })).randomSongs.song || [], mine = r.filter((s) => s.artistId === id).slice(0, 100); if (!mine.length) { const some = await Promise.all(a.shows.slice(0, 8).map((s) => show(s.id))); mine.push(...some.flatMap((s) => s.songs)); } player.set(mine, 0, { shuffle: true }); }) }, icon('play'), 'Shuffle songs')))), tabs, box, list);
  },

  async show(id) {
    const s = await show(id), f = facts(s), near = (shelf.artists.find((a) => a.id === s.artistId)?.shows || []).filter((x) => x.date), i = near.findIndex((x) => x.id === id);
    const best = s.songs[0], spec = best ? `${(best.suffix || '').toUpperCase()}${best.bitDepth ? ` ${best.bitDepth}-bit / ${+(best.samplingRate / 1000).toFixed(1)} kHz` : ''}` : '';
    const list = h('div.setlist'), draw = (sets) => { let n = 0; list.replaceChildren(...bySet(s.songs, sets).map((g) => h('section', {}, g.name && h('h2', {}, g.name, h('small', {}, long(g.songs.reduce((t, x) => t + x.duration, 0)))), g.songs.map((x) => { const at = n++; return songRow(x, at, { list: s.songs, number: at + 1 }); })))); };
    draw(null);
    if (f) extra('show/' + f.id).then((x) => draw(x.sets)).catch(() => {});
    const el = h('article.show', {}, h('header.show-top', {}, thumb(s.cover, 800, 'big', s.artist), h('div.show-t', {},
      s.date && h('p.when', {}, h('b', {}, `${day(s.date).mon} ${day(s.date).d}`), h('i', {}, s.year)), h('h1', {}, s.venue), h('p.sub', {}, h('a', { href: link('artist/' + s.artistId) }, s.artist), s.city && ` in ${s.city}`),
      h('p.facts', {}, h('span', {}, count(s.songs.length, 'song')), h('span', {}, long(s.duration)), spec && h('span', {}, spec), f?.paid && h('span', {}, 'Purchased'), f?.ok && h('span.ok', { title: 'Every file was read from start to end without an error' }, icon('check'), 'Verified'), f?.gone && h('span.badge.gone', { title: 'No longer offered where it came from' }, 'Only here')),
      h('div.acts', {}, h('button.solid', { type: 'button', autofocus: true, onclick: () => player.set(s.songs) }, icon('play'), 'Play'), h('button.ghost', { type: 'button', onclick: () => player.set(s.songs, 0, { shuffle: true }) }, icon('shuffle'), 'Shuffle'),
        f?.video && h('a.ghost', { href: '/extra/open/' + f.id, target: '_blank', rel: 'noopener' }, icon('video'), 'Watch'), heart(s), button('more', 'More for this show', () => showMenu(s))))),
    list, h('nav.near', {}, i >= 0 && near[i + 1] && h('a', { href: link('show/' + near[i + 1].id) }, icon('left'), h('span', {}, h('small', {}, 'The show before'), near[i + 1].venue)), i > 0 && h('a.r', { href: link('show/' + near[i - 1].id) }, h('span', {}, h('small', {}, 'The show after'), near[i - 1].venue), icon('right'))));
    glow(el, s.cover);
    return el;
  },

  async song(title) {
    title = decodeURIComponent(title);
    const want = plain(title), found = ((await ask('search3', { query: title.replace(/[^\p{L}\p{N}' ]+/gu, ' ').trim(), songCount: 500, albumCount: 0, artistCount: 0 })).searchResult3.song || []).filter((s) => plain(s.title) === want);
    const when = (s) => asShow({ name: s.album }).date;
    const by = { new: ['Newest', (a, b) => when(b).localeCompare(when(a))], old: ['Oldest', (a, b) => when(a).localeCompare(when(b))], long: ['Longest', (a, b) => b.duration - a.duration] };
    const list = h('div.setlist'), tabs = h('div.years', { role: 'group', 'aria-label': 'Order' }, Object.entries(by).map(([k, [n]]) => h('button', { type: 'button', 'data-k': k, onclick: () => draw(k) }, n)));
    const draw = (k) => { tabs.querySelectorAll('button').forEach((b) => b.setAttribute('aria-pressed', String(b.dataset.k === k))); const l = [...found].sort(by[k][1]), most = Math.max(...l.map((s) => s.duration)); list.replaceChildren(...l.map((s, i) => { const r = songRow(s, i, { list: l, where: `${s.artist} · ${s.album}` }); r.style.setProperty('--len', s.duration / most); r.classList.add('bar'); return r; })); };
    if (found.length) draw('long');
    const longest = found.length && found.reduce((a, b) => b.duration > a.duration ? b : a);
    return h('div', {}, h('h1', {}, title.replace(/\s*(>|->)+\s*$/, '')), h('p.sub', {}, found.length ? `${count(found.length, 'version')} here${found.length > 1 ? `. The longest runs ${clock(longest.duration)}` : ''}` : ''), found.length ? [tabs, list] : empty('No version found', 'Nothing in the library has this title.'));
  },

  search(q = '') {
    q = decodeURIComponent(q);
    const out = h('div'), box = h('input.big', { type: 'search', value: q, placeholder: 'Song, artist, venue, city or date', 'aria-label': 'Search', autofocus: true, enterkeyhint: 'search', oninput: () => run() });
    let turn = 0;
    const find = async () => {
      const t = ++turn, v = box.value.trim(); history.replaceState(null, '', link('search' + (v ? '/' + encodeURIComponent(v) : '')));
      if (!v) { out.replaceChildren(h('p.sub', {}, 'Try a town, "halloween 2025", or a song to hear every version of it.')); return; }
      const w = v.toLowerCase().replace(/\bhalloween\b/, 'october 31').split(/[\s,]+/).filter(Boolean);
      const shows = shelf.shows.filter((s) => { const t = `${s.artist} ${s.name} ${s.date} ${s.date && spoken(s.date)}`.toLowerCase(); return w.every((x) => t.includes(x)); }).sort((a, b) => b.date.localeCompare(a.date)), artists = shelf.artists.filter((a) => w.every((x) => a.name.toLowerCase().includes(x)));
      const draw = (songs) => {
        const names = new Map(); for (const s of songs || []) { const k = plain(s.title); names.set(k, { title: s.title.replace(/\s*(>|->)+\s*$/, ''), n: (names.get(k)?.n || 0) + 1 }); }
        out.replaceChildren(...[artists.length && h('section.shelf', {}, h('h2', {}, 'Artists'), h('div.strip', {}, artists.map(artistCard))),
          names.size && h('section', {}, h('h2', {}, 'Songs'), h('div.titles', {}, [...names.values()].slice(0, 12).map((x) => h('a', { href: link('song/' + encodeURIComponent(x.title)) }, h('strong', {}, x.title), h('small', {}, count(x.n, 'version')))))),
          shows.length && h('section', {}, h('h2', {}, 'Shows', h('small', {}, shows.length > 60 ? `the latest 60 of ${shows.length}` : count(shows.length, 'show'))), h('div.grid', {}, shows.slice(0, 60).map((s) => card(s)))),
          songs && !artists.length && !names.size && !shows.length && empty('Nothing found', `Nothing here is called "${v}".`)].filter(Boolean));
      };
      draw(null);
      try { const r = (await ask('search3', { query: v, songCount: 200, albumCount: 0, artistCount: 0 })).searchResult3.song || []; if (t === turn) draw(r); } catch (e) { if (t === turn) oops(e); }
    };
    const run = debounce(find, 180);
    find();
    return h('div', {}, box, out);
  },

  shows() { return h('div', {}, h('h1', {}, 'New in the library'), h('div.grid', {}, [...shelf.shows].sort((a, b) => b.created.localeCompare(a.created)).slice(0, 120).map((s) => card(s)))); },

  async library() {
    const [pl, st] = await Promise.all([ask('getPlaylists'), ask('getStarred2')]), lists = pl.playlists.playlist || [], fav = st.starred2;
    return h('div', {}, h('h1', {}, 'Library'), h('section', {}, h('h2', {}, 'Playlists'), lists.length ? h('div.titles', {}, lists.map((p) => h('a', { href: link('playlist/' + p.id) }, thumb(p.coverArt, 96), h('span', {}, h('strong', {}, p.name), h('small', {}, `${count(p.songCount, 'song')}, ${long(p.duration)}`))))) : h('p.sub', {}, 'None yet. "Add to a playlist" is in the menu of every song and show.')),
      shelfRow('Favourite shows', (fav.album || []).map(asShow)), h('section', {}, h('h2', {}, 'Favourite songs'), fav.song?.length ? h('div.setlist', {}, fav.song.map((s, i) => songRow(s, i, { list: fav.song, where: `${s.artist} · ${s.album}` }))) : h('p.sub', {}, 'Tap the heart next to a song to keep it here.')));
  },

  async playlist(id) {
    const p = (await ask('getPlaylist', { id })).playlist, songs = p.entry || [];
    const again = () => render();
    return h('div', {}, h('div.show-top', {}, thumb(p.coverArt, 400, 'big'), h('div.show-t', {}, h('h1', {}, p.name), h('p.sub', {}, `${count(songs.length, 'song')}, ${long(p.duration)}`), h('div.acts', {}, h('button.solid', { type: 'button', disabled: !songs.length, onclick: () => player.set(songs) }, icon('play'), 'Play'), h('button.ghost', { type: 'button', disabled: !songs.length, onclick: () => player.set(songs, 0, { shuffle: true }) }, icon('shuffle'), 'Shuffle'),
      !p.readonly && button('trash', 'Delete this playlist', () => sheet(`Delete ${p.name}?`, [{ icon: 'trash', name: 'Delete the playlist', about: 'The songs stay in the library', run: tryIt(async () => { await ask('deletePlaylist', { id }); go('library'); }) }, { icon: 'close', name: 'Keep it', run() {} }]))))),
    songs.length ? h('div.setlist', {}, songs.map((s, i) => songRow(s, i, { list: songs, where: `${s.artist} · ${s.album}`, remove: p.readonly ? undefined : tryIt(async () => { await ask('updatePlaylist', { playlistId: id, songIndexToRemove: i }); again(); }) }))) : empty('Empty so far', '"Add to a playlist" is in the menu of every song.'));
  },

  settings() {
    const choice = (key, label, about, options) => h('fieldset', {}, h('legend', {}, label), about && h('p.sub', {}, about), h('div.options', {}, options.map(([v, name, text]) => h('label', {}, h('input', { type: 'radio', name: key, checked: S[key] === v, onchange: () => { store.set(key, v); } }), h('span', {}, h('strong', {}, name), text && h('small', {}, text))))));
    const toggle = (key, label, about) => h('label.switch', {}, h('span', {}, h('strong', {}, label), h('small', {}, about)), h('input', { type: 'checkbox', role: 'switch', checked: S[key], onchange: (e) => store.set(key, e.target.checked) }));
    const levels = Object.entries(QUALITY).map(([k, q]) => [k, q.name, q.about]), live = h('p.sub.live');
    const tell = () => { const q = player.engine.now?.quality, v = player.engine.speed; live.textContent = [q && `Playing now: ${QUALITY[q.name].name}.`, v && `Measured: ${(v * 8 / 1e6).toFixed(1)} Mbit/s.`, player.engine.simple && 'Compatible playback is on.'].filter(Boolean).join(' '); };
    tell(); player.addEventListener('song', tell); player.addEventListener('quality', tell);
    return h('div.settings', {}, h('h1', {}, 'Settings'), live, choice('wifi', 'Sound quality', '', levels),
      choice('mobile', 'Sound quality on mobile data', navigator.connection?.type ? '' : 'This browser does not say when it is on mobile data, so the setting above is used. The speed check below works everywhere.', levels),
      toggle('auto', 'Step down when the connection is slow', 'Better a smaller copy than a pause. It goes back up by itself.'),
      choice('theme', 'Look', '', [['dark', 'Dark'], ['light', 'Light'], ['system', 'Like the device']]),
      choice('tv', 'TV mode', 'Bigger, and made for a remote: the arrow keys move between things.', [['auto', 'When this is a TV'], ['on', 'Always'], ['off', 'Never']]),
      toggle('tint', 'Colour from the cover', 'The light behind a show takes the colour of its cover.'), toggle('motion', 'Movement', 'Off: nothing slides or glows.'),
      toggle('simple', 'Compatible playback', `For AirPlay and old devices. Songs have a short gap between them.${can.flac ? '' : ' This browser can only play this way.'} Takes effect when the page is opened again.`),
      h('section.keys', {}, h('h2', {}, 'Keys'), h('dl', {}, [['Space', 'play or pause'], ['Shift and arrows', 'song before or after'], [', and .', '15 seconds back or on'], ['/', 'search'], ['Q', 'queue'], ['F', 'full screen player'], ['S', 'shuffle what comes'], ['M', 'sound off']].map(([k, v]) => [h('dt', {}, k), h('dd', {}, v)]))),
      h('p.sub', {}, `${count(shelf.shows.length, 'show')}, ${count(shelf.shows.reduce((n, s) => n + s.songs, 0), 'song')}. `, h('button.text', { type: 'button', onclick: tryIt(async () => { await ask('startScan'); note('Looking for new shows. This can take a few minutes.'); }) }, 'Look for new shows now')));
  },
};
// The artist's own picture (folder.jpg in the library); their initial where there is none, never a show's cover.
const face = (name, cls = '') => h('span.art' + (cls && '.' + cls), { 'data-i': name[0] }, h('img', { src: '/extra/art/' + encodeURIComponent(name), loading: 'lazy', decoding: 'async', alt: '', onerror: (e) => e.target.remove() }));
const artistCard = (a) => { return h('a.card.face', { href: link('artist/' + a.id) }, face(a.name), h('span.card-t', {}, h('strong', {}, a.name), h('small', {}, count(a.shows.length, 'show')))); };
function hero(s, line) {
  const el = h('section.hero', {}, h('a.hero-art', { href: link('show/' + s.id), tabindex: '-1', 'aria-hidden': 'true' }, thumb(s.cover, 800, '', s.artist)), h('div.hero-t', {}, h('p.eyebrow', {}, line), h('p.when', {}, h('b', {}, `${day(s.date).mon} ${day(s.date).d}`), h('i', {}, s.year)), h('h1', {}, h('a', { href: link('show/' + s.id) }, s.artist)), h('p.sub', {}, [s.venue, s.city].filter(Boolean).join(', ')),
    h('div.acts', {}, h('button.solid', { type: 'button', onclick: tryIt(async () => player.set((await show(s.id)).songs)) }, icon('play'), 'Play the show'), h('a.ghost', { href: link('show/' + s.id) }, 'Setlist'))));
  glow(el, s.cover); return el;
}
async function glow(el, art) { if (!S.tint || !art) return; const t = await tint(cover(art, 96)); if (t) { el.style.setProperty('--h', t.h); el.style.setProperty('--s', t.s + '%'); el.classList.add('lit'); } }

// ---- the frame: navigation, page, player ------------------------------------------------------------
const main = h('main', { tabindex: '-1' }), scrolls = new Map();
const tabs = [['', 'home', 'Home'], ['artists', 'artists', 'Artists'], ['search', 'search', 'Search'], ['library', 'library', 'Library'], ['settings', 'gear', 'Settings']];
const nav = h('nav.nav', { 'aria-label': 'Main' }, h('a.brand', { href: '#/' }, 'Encore'), tabs.map(([p, i, n]) => h('a', { href: '#/' + p, 'data-p': p }, icon(i), h('span', {}, n))));
let here = '', turn = 0;
async function render(keep = true) {
  const path = location.hash.replace(/^#\//, ''), [name, ...args] = path.split('/'), page = Object.hasOwn(pages, name || 'home') ? pages[name || 'home'] : pages.home, t = ++turn, same = path === here;
  if (!same) scrolls.set(here, scrollY);
  here = path;
  const tab = { artist: 'artists', song: 'search', playlist: 'library', show: 'artists', shows: '' }[name] ?? name;
  nav.querySelectorAll('a[data-p]').forEach((a) => a.dataset.p === tab ? a.setAttribute('aria-current', 'page') : a.removeAttribute('aria-current'));
  let el;
  try {
    const r = page(...args);
    if (r instanceof Promise && !same) main.replaceChildren(h('div.wait', {}, 'Opening…'));
    el = await r;
  } catch (e) { el = empty('That did not work', e.message, h('button.solid', { type: 'button', onclick: () => render() }, 'Try again')); }
  if (t !== turn) return;
  const y = same ? scrollY : keep && back ? scrolls.get(path) || 0 : 0;
  main.replaceChildren(el); document.title = (main.querySelector('h1')?.textContent || 'Encore') + (player.song ? ` · ${player.song.title}` : '');
  scrollTo(0, y); back = false;
  if (!same) (tv() ? ['[autofocus]', '.solid', 'a, button'].reduce((hit, q) => hit || main.querySelector(q), null) : main.querySelector('input[autofocus]'))?.focus({ preventScroll: true });
}
let back = false;
addEventListener('popstate', () => { back = true; });
addEventListener('hashchange', () => { closeNow(); render(); });

// ---- the player bar and the full player
const bits = {};
const progress = (cls) => {
  const r = h('input.seek' + (cls ? '.' + cls : ''), { type: 'range', min: 0, max: 1000, step: 1, value: 0, 'aria-label': 'Position', oninput: () => { r.busy = true; r.style.setProperty('--p', r.value / 10 + '%'); bits.at && (bits.at.textContent = clock(r.value / 1000 * (player.song?.duration || 0))); }, onchange: () => { r.busy = false; player.seek(r.value / 1000 * (player.song?.duration || 0)); },
    onkeydown: (e) => { if (e.key === 'ArrowLeft' || e.key === 'ArrowRight') { e.preventDefault(); e.stopPropagation(); player.seek(player.position + (e.key === 'ArrowLeft' ? -10 : 10)); } } });
  return r;
};
const playButton = () => button('play', 'Play', () => player.toggle(), 'pp');
const bar = h('footer.bar', { hidden: true, 'aria-label': 'Player' }, bits.line = progress('thin'),
  h('button.bar-song', { type: 'button', 'aria-label': 'Open the player', onclick: () => openNow() }, bits.art = h('span.art'), h('span', {}, bits.title = h('strong'), bits.sub = h('small'))),
  h('div.bar-mid', {}, button('back', 'Song before', () => player.back(), 'wide-only'), bits.pp = playButton(), button('next', 'Next song', () => player.skip())),
  h('div.bar-end', {}, bits.q = h('button.pill', { type: 'button', onclick: () => qualityMenu() }), bits.vol = h('input.vol', { type: 'range', min: 0, max: 1, step: 0.01, 'aria-label': 'Volume', oninput: (e) => player.volume(+e.target.value) }), button('queue', 'Queue', () => openNow('queue')), button('down', 'Open the player', () => openNow(), 'up')));
const now = h('section.now', { hidden: true, 'aria-label': 'Now playing' }, bits.back = h('div.now-back'), h('div.now-in', {},
  h('header', {}, button('down', 'Close the player', () => closeNow()), h('div.switch2', { role: 'group' }, bits.tabSong = h('button', { type: 'button', onclick: () => side('song') }, 'Playing'), bits.tabQueue = h('button', { type: 'button', onclick: () => side('queue') }, 'Up next')), bits.nowMore = button('more', 'More', () => player.song && songMenu(player.song))),
  h('div.now-body', {}, h('div.now-song', {}, bits.bigArt = h('span.art.big'), h('div.now-t', {}, h('div', {}, bits.nTitle = h('h2'), bits.nSub = h('p')), bits.heart = h('span')),
    h('div.now-seek', {}, bits.seek = progress(), h('div.times', {}, bits.at = h('time'), bits.q2 = h('button.pill', { type: 'button', onclick: () => qualityMenu() }), bits.left = h('button.text', { type: 'button', 'aria-label': 'Length or time left', onclick: () => { store.set('remaining', !S.remaining); time(); } }))),
    h('div.now-acts', {}, bits.shuffle = button('shuffle', 'Shuffle what comes', () => { player.shuffle(); note('Shuffled what comes next'); }), button('back', 'Song before', () => player.back(), 'l'), bits.pp2 = playButton(), button('next', 'Next song', () => player.skip(), 'l'), bits.repeat = button('repeat', 'Repeat', () => player.loop())),
    h('div.now-more', {}, bits.sleep = h('button.text', { type: 'button', onclick: () => sleepMenu() }, icon('moon'), h('span', {}, 'Sleep timer')), h('button.text', { type: 'button', onclick: () => { const s = player.song; if (s) go('song/' + encodeURIComponent(s.title)); } }, icon('versions'), h('span', {}, 'Every version')))),
  bits.queue = h('div.now-queue'))));
function side(which) { now.dataset.side = which; bits.tabSong.setAttribute('aria-pressed', String(which === 'song')); bits.tabQueue.setAttribute('aria-pressed', String(which === 'queue')); if (which === 'queue') bits.queue.querySelector('.on')?.scrollIntoView({ block: 'center' }); }
function openNow(which = 'song') { if (!player.song || !now.hidden) { if (!now.hidden) side(which); return; } now.hidden = false; root.classList.add('full'); side(which); drawQueue(); now.querySelector(which === 'queue' ? '.on .song-go' : '.pp')?.focus({ preventScroll: true }); }
function closeNow() { if (now.hidden) return; now.hidden = true; root.classList.remove('full'); bar.querySelector('.bar-song').focus({ preventScroll: true }); }
{ let y0 = null; now.addEventListener('touchstart', (e) => { y0 = e.target.closest('input,.now-queue') ? null : e.touches[0].clientY; }, { passive: true }); now.addEventListener('touchend', (e) => { if (y0 !== null && e.changedTouches[0].clientY - y0 > 90) closeNow(); }); }

function qualityMenu() {
  const key = player.chosen === S.mobile && navigator.connection?.type === 'cellular' ? 'mobile' : 'wifi', q = player.engine.now?.quality;
  sheet('Sound quality', [...Object.entries(QUALITY).map(([k, v]) => ({ name: v.name, about: v.about, on: S[key] === k, run: () => store.set(key, k) })), q && q.name !== S[key] && h('p.sub', {}, `The connection is too slow for ${QUALITY[S[key]].name} at the moment, so this plays in ${QUALITY[q.name].name}.`)]);
}
function sleepMenu() { const t = player.sleepAt || player.sleepAfter; sheet('Stop the music', [[15, 'In 15 minutes'], [30, 'In 30 minutes'], [60, 'In an hour'], [120, 'In two hours'], ['song', 'After this song']].map(([v, name]) => ({ icon: 'moon', name, run: () => player.sleep(v) })).concat(t ? [{ icon: 'close', name: 'Keep playing', run: () => player.sleep(0) }] : [])); }

function drawQueue() {
  if (now.hidden) return;
  const left = player.queue.slice(player.at).reduce((n, q) => n + (q.song.duration || 0), 0) - player.position, from = Math.max(0, player.at - 30);
  bits.queue.replaceChildren(h('header', {}, h('p.sub', {}, `${count(player.queue.length - player.at - 1, 'song')} to come, ${long(Math.max(0, left))}`), h('button.text', { type: 'button', onclick: () => addTo(player.queue.map((q) => q.song)) }, 'Keep as playlist'), h('button.text', { type: 'button', onclick: () => { closeNow(); player.clear(); } }, 'Clear')),
    ...player.queue.slice(from, from + 300).map((q, k) => { const i = from + k, r = songRow(q.song, i, { where: q.song.album, onplay: () => player.jump(i), remove: () => player.remove(i), drag: grip(i) }); r.classList.toggle('on', i === player.at); r.classList.toggle('past', i < player.at); r.dataset.i = i; return r; }));
}
function grip(i) {
  const b = button('grip', 'Move. Use the arrow keys, or drag', () => {}, 'grip', { onkeydown: (e) => { const d = { ArrowUp: -1, ArrowDown: 1 }[e.key]; if (!d) return; e.preventDefault(); e.stopPropagation(); player.move(i, i + d); bits.queue.querySelector(`[data-i="${i + d}"] .grip`)?.focus(); } });
  b.addEventListener('pointerdown', (e) => {
    e.preventDefault(); b.setPointerCapture(e.pointerId);
    const row = b.closest('.song'), y = e.clientY; let to = i; row.classList.add('drag');
    const moveTo = (ev) => { row.style.transform = `translateY(${ev.clientY - y}px)`; const over = document.elementsFromPoint(innerWidth / 2 > row.getBoundingClientRect().left ? Math.max(row.getBoundingClientRect().left + 30, 1) : 30, ev.clientY).map((x) => x.closest?.('.now-queue .song')).find((x) => x && x !== row); bits.queue.querySelectorAll('.drop').forEach((x) => x.classList.remove('drop')); if (over) { to = +over.dataset.i; over.classList.add('drop'); } };
    const done = () => { b.removeEventListener('pointermove', moveTo); row.style.transform = ''; row.classList.remove('drag'); if (to !== i) player.move(i, to); else drawQueue(); };
    b.addEventListener('pointermove', moveTo); b.addEventListener('pointerup', done, { once: true }); b.addEventListener('pointercancel', done, { once: true });
  });
  return b;
}

function song() {
  const s = player.song;
  bar.hidden = !s; root.classList.toggle('playing', !!s);
  if (!s) { closeNow(); return; }
  for (const [el, size] of [[bits.art, 96], [bits.bigArt, 800]]) el.replaceChildren(h('img', { src: cover(s.coverArt, size), alt: '', onerror: (e) => e.target.remove() }));
  const w = asShow({ name: s.album });
  bits.title.textContent = bits.nTitle.textContent = s.title; bits.sub.textContent = `${s.artist} · ${w.date ? `${day(w.date).mon} ${day(w.date).d}, ${w.year}` : s.album}`;
  bits.nSub.replaceChildren(h('a', { href: link('show/' + s.albumId) }, s.artist, h('br'), s.album)); bits.heart.replaceChildren(heart(s));
  document.querySelectorAll('[data-song]').forEach((r) => { if (!r.dataset.i) r.classList.toggle('on', r.dataset.song === s.id); });
  glow(now, s.coverArt); glow(bar, s.coverArt); drawQueue(); state(); time(); quality();
  document.title = `${s.title} · ${s.artist}`;
}
function state() {
  const on = player.playing || player.engine.wanted;
  for (const b of [bits.pp, bits.pp2]) { b.replaceChildren(icon(on ? 'pause' : 'play')); b.setAttribute('aria-label', on ? 'Pause' : 'Play'); b.title = on ? 'Pause' : 'Play'; }
  root.classList.toggle('sounding', player.playing && !player.waiting); root.classList.toggle('loading', on && player.waiting);
  bits.repeat.classList.toggle('on', player.repeat !== 'off'); bits.repeat.dataset.one = player.repeat === 'one' ? '1' : ''; bits.repeat.setAttribute('aria-label', { off: 'Repeat: off', all: 'Repeat: the queue', one: 'Repeat: this song' }[player.repeat]);
  bits.vol.value = store.read('volume', 1); bits.vol.style.setProperty('--p', bits.vol.value * 100 + '%');
}
function time() {
  const d = player.song?.duration || 0, p = Math.min(player.position, d);
  for (const r of [bits.line, bits.seek]) if (!r.busy) { const v = d ? p / d * 1000 : 0; r.value = v; r.style.setProperty('--p', v / 10 + '%'); r.setAttribute('aria-valuetext', `${clock(p)} of ${clock(d)}`); }
  if (!bits.seek.busy) bits.at.textContent = clock(p);
  bits.left.textContent = S.remaining ? '-' + clock(d - p) : clock(d);
  const was = root.classList.contains('loading'), is = player.engine.wanted && player.waiting; if (was !== is) state();
  if (player.sleepAt) bits.sleep.lastChild.textContent = `Stops in ${clock((player.sleepAt - Date.now()) / 1000)}`;
}
function quality() {
  const q = player.engine.now?.quality || (player.song && player.quality(player.song)), s = player.song;
  if (!q || !s) return;
  const t = q.raw ? (s.bitDepth > 16 || s.samplingRate > 48000 ? `${s.bitDepth}/${+(s.samplingRate / 1000).toFixed(1)}` : 'Lossless') : QUALITY[q.name].name;
  for (const b of [bits.q, bits.q2]) { b.textContent = t; b.classList.toggle('full', q.raw); b.setAttribute('aria-label', `Sound quality: ${t}`); }
}
player.addEventListener('song', song); player.addEventListener('state', state); player.addEventListener('time', time); player.addEventListener('queue', drawQueue); player.addEventListener('quality', () => setTimeout(quality, 50)); player.addEventListener('volume', state);
player.addEventListener('error', (e) => note(e.detail)); player.addEventListener('sleep', () => { bits.sleep.lastChild.textContent = player.sleepAfter ? 'Stops after this song' : player.sleepAt ? '' : 'Sleep timer'; time(); });

// ---- keys, look, start ------------------------------------------------------------------------------
const tv = () => S.tv === 'on' || S.tv === 'auto' && /\b(TV|SmartTV|SMART-TV|Tizen|Web0S|webOS|BRAVIA|AFT\w|GoogleTV|CrKey)\b/i.test(navigator.userAgent);
let loud = 1;
addEventListener('keydown', (e) => {
  if (e.ctrlKey || e.metaKey || e.altKey) return;
  const typing = /^(INPUT|TEXTAREA|SELECT)$/.test(e.target.tagName) && !['range', 'radio', 'checkbox'].includes(e.target.type), open = document.querySelector('dialog[open]');
  if (e.key === 'Escape' || e.key === 'GoBack' || e.key === 'XF86Back') { if (!open && !now.hidden) { e.preventDefault(); closeNow(); } else if (!open && e.key !== 'Escape') { e.preventDefault(); history.back(); } return; }
  if (typing) { if (e.key === 'ArrowDown' && arrows(e, open || main)) e.preventDefault(); return; }
  const key = { MediaPlayPause: 'toggle', ' ': 'toggle', MediaTrackNext: 'skip', MediaTrackPrevious: 'back' }[e.key];
  if (key && !(e.key === ' ' && /^(BUTTON|A|INPUT)$/.test(e.target.tagName) && e.target.matches(':focus-visible'))) { e.preventDefault(); player[key](); return; }
  if (e.shiftKey && e.key === 'ArrowRight') { e.preventDefault(); player.skip(); return; }
  if (e.shiftKey && e.key === 'ArrowLeft') { e.preventDefault(); player.back(); return; }
  if (e.key.startsWith('Arrow')) { if (arrows(e, open || (now.hidden ? root : now))) e.preventDefault(); return; }
  if (open) return;
  const f = { '/': () => go('search'), q: () => now.hidden ? openNow('queue') : side(now.dataset.side === 'queue' ? 'song' : 'queue'), f: () => now.hidden ? openNow() : closeNow(), s: () => player.shuffle(), m: () => { const v = store.read('volume', 1); if (v) loud = v; player.volume(v ? 0 : loud); }, ',': () => player.seek(player.position - 15), '.': () => player.seek(player.position + 15) }[e.key.toLowerCase()];
  if (f) { e.preventDefault(); f(); }
});
function look() {
  const light = S.theme === 'light' || S.theme === 'system' && matchMedia('(prefers-color-scheme: light)').matches;
  document.documentElement.dataset.theme = light ? 'light' : 'dark'; document.documentElement.classList.toggle('tv', tv()); document.documentElement.classList.toggle('still', !S.motion);
  document.querySelector('meta[name=theme-color]').content = light ? '#f6f1e8' : '#100d0b';
}
addEventListener('setting', (e) => { look(); if (e.detail === 'tint') { document.querySelectorAll('.lit').forEach((x) => x.classList.remove('lit')); } });
matchMedia('(prefers-color-scheme: light)').addEventListener('change', look);
look(); root.append(nav, main, bar, now);
render(); if (player.song) song();
loadShelf(() => { shelf.loaded = true; if (!/^(search|settings|song|library|playlist)/.test(here)) render(); }).then(() => { if (!shelf.loaded) { shelf.loaded = true; render(); } }).catch((e) => { shelf.loaded = true; if (!shelf.shows.length) main.replaceChildren(empty('The music server does not answer', e.message, h('button.solid', { type: 'button', onclick: () => location.reload() }, 'Try again'))); else note('Offline: this is the library as it was last seen.'); });
player.elsewhere().then((q) => { if (!q) return; if (!player.song) player.adopt(q, false); else note(`Go on with ${q.song.title} from your other device?`, () => player.adopt(q, true), 'Play'); }).catch(() => {});
if ('serviceWorker' in navigator && location.protocol === 'https:') navigator.serviceWorker.register('/sw.js').catch(() => {});
globalThis.encore = { player, forget };      // for the tests

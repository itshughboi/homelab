// The queue and everything around the sound: quality, shuffle, repeat, sleep timer, media keys,
// play counts, and the queue kept on the server so another device can go on where this one stopped.
import { Engine } from './engine.js';
import { ask, stream, cover, QUALITY } from './api.js';
import { store } from './store.js';

const S = store.settings;
let keys = Date.now();
const entry = (song) => ({ key: ++keys, song });

class Player extends EventTarget {
  constructor() {
    super();
    const was = store.read('queue', null);
    this.queue = (was?.songs || []).map(entry); this.at = was ? Math.min(was.at, this.queue.length - 1) : -1;
    this.start = was?.position || 0; this.repeat = store.read('repeat', 'off'); this.shuffled = false; this.step = 0; this.good = 0;
    const host = { url: stream, quality: (song) => this.quality(song), next: (key) => this.next(key) };
    const e = this.engine = new Engine(host, { simple: S.simple });
    e.setVolume(store.read('volume', 1));
    e.addEventListener('song', (x) => this.moved(x.detail));
    e.addEventListener('time', () => this.tick());
    e.addEventListener('state', () => this.say('state'));
    e.addEventListener('end', () => { e.pause(); this.say('state'); });
    e.addEventListener('stall', () => this.slower());
    e.addEventListener('blocked', () => this.say('state'));
    e.addEventListener('error', (x) => this.broken(x.detail));
    addEventListener('setting', (x) => { if (['wifi', 'mobile', 'auto'].includes(x.detail)) { this.step = 0; if (this.loaded) this.again(); this.say('quality'); } });
    addEventListener('pagehide', () => this.remember(true));
    document.addEventListener('visibilitychange', () => document.hidden && this.remember(true));
    this.mediaKeys();
  }
  say(type, detail) { this.dispatchEvent(new CustomEvent(type, { detail })); }

  get current() { return this.queue[this.at] || null; }
  get song() { return this.current?.song || null; }
  get position() { return this.loaded ? this.engine.position : this.start; }
  get playing() { return this.engine.playing; }
  get waiting() { return this.engine.waiting; }

  // ---- quality: what you chose for this kind of connection, one or more steps down while it can't keep up
  get chosen() { const c = navigator.connection; return c && (c.type === 'cellular' || c.saveData) ? S.mobile : S.wifi; }
  quality(song) {
    const names = Object.keys(QUALITY);
    let i = names.indexOf(this.chosen);
    if (S.auto) {
      i = Math.min(names.length - 1, i + this.step);
      const need = (n) => n === 'lossless' ? (song.size || 0) / (song.duration || 1) : QUALITY[n].kbps * 125;
      while (this.engine.speed && i < names.length - 1 && need(names[i]) * 1.2 > this.engine.speed) i++;
    }
    return { name: names[i], raw: names[i] === 'lossless', kbps: QUALITY[names[i]].kbps };
  }
  slower() { if (S.auto && this.step < 3) { this.step++; this.good = 0; this.again(); this.say('quality'); } }
  again() { const c = this.current; if (c) this.engine.load(c.key, c.song, this.position, this.engine.wanted); }

  // ---- the queue
  next(key) {
    const i = this.queue.findIndex((q) => q.key === key);
    if (i < 0) return null;
    if (this.repeat === 'one') { const q = this.queue[i]; q.again ||= entry(q.song); return { key: q.again.key, song: q.song, of: q.key }; }
    return this.queue[i + 1] || (this.repeat === 'all' && this.queue.length > 1 ? this.queue[0] : null);
  }
  index(key) { const i = this.queue.findIndex((q) => q.key === key); return i; }
  moved({ key }) {
    let i = this.index(key);
    if (i < 0) { i = this.queue.findIndex((q) => q.again?.key === key); if (i >= 0) { this.queue[i].key = key; this.queue[i].again = null; } }
    if (i < 0) return;
    this.at = i; this.counted = false; this.heard = 0; this.lastTick = null;
    if (this.sleepAfter) { this.sleepAfter = false; this.engine.pause(); this.say('sleep'); }
    ask('scrobble', { id: this.song.id, submission: false }).catch(() => {});
    this.remember(); this.metadata(); this.say('song'); this.warm();
  }
  warm() {
    clearTimeout(this.warming);                 // after the song that plays has its own start
    this.warming = setTimeout(() => this.engine.warm([this.queue[this.at + 1], this.queue[this.at - 1]].filter(Boolean).map((q) => q.song)), 1500);
  }
  tick() {
    const p = this.position, now = Date.now();
    if (this.playing && this.lastTick) this.heard += Math.min(2, (now - this.lastTick) / 1000);
    this.lastTick = now;
    // Counted as played like every other player does it: half of it, or four minutes.
    if (!this.counted && this.song && this.heard > Math.min(240, (this.song.duration || 1e9) / 2)) { this.counted = true; ask('scrobble', { id: this.song.id, submission: true }).catch(() => {}); }
    if (this.step && this.heard > 60 && this.engine.ahead > 30) { this.step--; this.heard = 0; this.say('quality'); }   // steady again: a step back up, from the next song
    if (now - (this.saved || 0) > 15000) this.remember();
    if (this.sleepAt) { const left = this.sleepAt - now; if (left < 12000) this.engine.setVolume(Math.max(0, left / 12000) * store.read('volume', 1)); if (left <= 0) { this.engine.pause(); this.sleep(0); } }
    this.say('time');
  }
  broken({ message, key }) {
    this.say('error', message);
    // One bad file must not end the evening: on to the next, unless everything fails.
    this.bad = (this.bad || 0) + 1;
    if (this.bad < 4 && !/signed/.test(message) && key === this.current?.key && this.queue[this.at + 1]) setTimeout(() => this.jump(this.at + 1), 1500);
    else { this.engine.pause(); this.bad = 0; }
  }

  set(songs, at = 0, { shuffle = false } = {}) {
    if (!songs.length) return;
    this.queue = songs.map(entry); this.shuffled = shuffle;
    if (shuffle) { this.mix(this.queue, 0); at = 0; }
    this.jump(at); this.say('queue');
  }
  jump(i, at = 0) {
    const q = this.queue[i];
    if (!q) return;
    this.at = i; this.loaded = true; this.start = 0; this.bad = 0;
    this.engine.load(q.key, q.song, at, true);
    this.say('song');
  }
  add(songs, next = false) {
    const more = songs.map(entry);
    if (!this.queue.length) { this.queue = more; this.at = 0; this.say('song'); } else this.queue.splice(next ? this.at + 1 : this.queue.length, 0, ...more);
    this.edited();
  }
  remove(i) {
    if (i === this.at) { if (this.queue.length === 1) return this.clear(); this.queue.splice(i, 1); if (this.at >= this.queue.length) this.at = 0; if (this.playing) this.jump(this.at); else { this.loaded = false; this.start = 0; this.engine.pause(); this.say('song'); } } else { this.queue.splice(i, 1); if (i < this.at) this.at--; }
    this.edited();
  }
  move(from, to) {
    if (from === to || to < 0 || to >= this.queue.length) return;
    const c = this.current, [q] = this.queue.splice(from, 1);
    this.queue.splice(to, 0, q); this.at = this.queue.indexOf(c);
    this.edited();
  }
  clear() { this.engine.pause(); this.queue = []; this.at = -1; this.loaded = false; this.start = 0; this.say('song'); this.edited(); }
  edited() { this.remember(); if (this.loaded) { this.engine.changed(); this.warm(); } this.say('queue'); }
  mix(list, from) { for (let i = list.length - 1; i > from; i--) { const j = from + Math.floor(Math.random() * (i - from + 1)); [list[i], list[j]] = [list[j], list[i]]; } }
  shuffle() { this.shuffled = true; this.mix(this.queue, this.at + 1); this.edited(); }
  loop() { this.repeat = { off: 'all', all: 'one', one: 'off' }[this.repeat]; store.write('repeat', this.repeat); this.edited(); this.say('state'); }

  // ---- the buttons
  toggle() { this.playing || this.engine.wanted ? this.engine.pause() : this.play(); }
  play() { if (!this.current) return; if (!this.loaded) this.jump(this.at, this.start); else this.engine.play(); }
  skip() { if (this.queue[this.at + 1]) this.jump(this.at + 1); else if (this.repeat === 'all') this.jump(0); }
  back() { if (this.position > 4 || !this.queue[this.at - 1]) this.seek(0); else this.jump(this.at - 1); }
  seek(p) { if (this.loaded) this.engine.seek(p); else this.start = p; this.say('time'); this.placed(); }
  volume(v) { v = Math.min(1, Math.max(0, v)); store.write('volume', v); this.engine.setVolume(v); this.say('volume'); }
  sleep(minutes) {
    if (this.sleepAt) this.engine.setVolume(store.read('volume', 1));
    this.sleepAfter = minutes === 'song'; this.sleepAt = minutes && minutes !== 'song' ? Date.now() + minutes * 60000 : 0;
    this.say('sleep');
  }

  // ---- remembered here, and on the server for the other devices
  remember(now = false) {
    this.saved = Date.now();
    const songs = this.queue.map((q) => q.song), position = this.position;
    store.write('queue', { songs: songs.slice(0, 1500), at: this.at, position });
    clearTimeout(this.saving);
    const send = () => { if (!this.loaded || !songs.length) return; ask('savePlayQueueByIndex', { id: songs.slice(0, 1000).map((s) => s.id), currentIndex: Math.max(0, this.at), position: Math.floor(position * 1000) }, true).catch(() => {}); };
    if (now) send(); else this.saving = setTimeout(send, 3000);
  }
  // Another device played something since: {songs, at, position, by, when}
  async elsewhere() {
    const q = (await ask('getPlayQueueByIndex')).playQueueByIndex;
    if (!q?.entry?.length) return null;
    const song = q.entry[q.currentIndex || 0];
    if (!song || this.playing || (this.song?.id === song.id && this.queue.length === q.entry.length)) return null;
    return { songs: q.entry, at: q.currentIndex || 0, position: (q.position || 0) / 1000, song };
  }
  adopt(q, play) { this.queue = q.songs.map(entry); this.at = q.at; this.start = q.position; this.loaded = false; if (play) this.jump(q.at, q.position); else this.say('song'); this.say('queue'); }

  // ---- the lock screen, headphones, the keyboard's media keys
  mediaKeys() {
    const m = navigator.mediaSession;
    if (!m) return;
    const on = (a, f) => { try { m.setActionHandler(a, f); } catch { /* not known here */ } };
    on('play', () => this.play()); on('pause', () => this.engine.pause());
    on('nexttrack', () => this.skip()); on('previoustrack', () => this.back());
    on('seekto', (d) => this.seek(d.seekTime)); on('stop', () => this.engine.pause());
    this.addEventListener('state', () => { m.playbackState = this.playing ? 'playing' : 'paused'; this.placed(); });
  }
  metadata() {
    const s = this.song;
    if (!s || !navigator.mediaSession) return;
    navigator.mediaSession.metadata = new MediaMetadata({ title: s.title, artist: s.artist, album: s.album, artwork: [256, 512].map((n) => ({ src: new URL(cover(s.coverArt, n), location).href, sizes: `${n}x${n}`, type: 'image/jpeg' })) });
    this.placed();
  }
  placed() { const s = this.song; try { if (s?.duration) navigator.mediaSession?.setPositionState({ duration: s.duration, position: Math.min(this.position, s.duration), playbackRate: 1 }); } catch { /* old browsers */ } }
}
export const player = new Player();

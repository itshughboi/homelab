// Plays one endless stream made of the queue's songs (mux.js), so there is nothing between two of
// them. It knows songs only through `host`: url(song, quality, seconds), next(key), quality(song).
// Where a browser can't do that (no Media Source, or the "compatible" setting), it falls back to an
// ordinary <audio> element with the next song preloaded: a short gap, but AirPlay and old devices work.
import { Flac, Opus, mediaSegment } from './mux.js';

const FLAC = 'audio/mp4; codecs="flac"', OPUS = 'audio/mp4; codecs="opus"';
const MS = globalThis.ManagedMediaSource || globalThis.MediaSource;
const CHUNK = 1 << 20;                    // a FLAC file is read in pieces: a lost connection costs one
const HEAD = 1 << 18;                     // the first piece is small, so that the sound starts soon
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

export const can = { flac: !!MS?.isTypeSupported(FLAC), opus: !!MS?.isTypeSupported(OPUS) };

export class Engine extends EventTarget {
  constructor(host, { simple = false } = {}) {
    super();
    this.host = host; this.simple = simple || !can.opus || !can.flac;
    this.line = []; this.heads = new Map(); this.run = 0; this.speed = 0; this.last = null; this.wanted = false; this.volume = 1;
    const a = this.audio = this.makeAudio();
    if (this.simple) { this.spare = this.makeAudio(); return; }
    a.disableRemotePlayback = true;       // Safari's ManagedMediaSource asks for it
    this.ready = new Promise((ok) => { this.ms = new MS(); this.ms.addEventListener('sourceopen', ok, { once: true }); a.src = URL.createObjectURL(this.ms); })
      .then(() => { this.mime = FLAC; this.sb = this.ms.addSourceBuffer(FLAC); this.sb.mode = 'segments'; });
    setInterval(() => this.look(), 250);
  }

  makeAudio() {
    const a = new Audio();
    a.preload = 'auto'; a.setAttribute('playsinline', '');
    for (const e of ['playing', 'pause', 'waiting', 'timeupdate', 'ended', 'error']) a.addEventListener(e, () => a === this.audio && this.heard(e));
    return a;
  }
  say(type, detail) { this.dispatchEvent(new CustomEvent(type, { detail })); }
  heard(e) {
    if (e === 'playing') { this.stalled = 0; this.say('state'); }
    if (e === 'pause') this.say('state');
    if (e === 'waiting') { if (!this.stalled) this.stalled = Date.now(); this.say('state'); }
    if (e === 'timeupdate') this.look();
    if (e === 'ended') this.simple ? this.simpleNext() : this.look();
    if (e === 'error' && this.audio.error) this.fail(new Error(this.audio.error.message || 'the browser could not play this'));
  }
  fail(err) { this.say('error', { message: err.message, key: this.now?.key }); }

  // ---- what is heard now
  get now() {
    if (this.simple) return this.solo || null;
    const t = this.audio.currentTime + 0.02;
    let hit = this.line[0] || null;
    for (const i of this.line) if (i.t0 <= t) hit = i;
    return hit;
  }
  get position() { const n = this.now; return !n ? 0 : this.simple ? n.from + this.audio.currentTime : Math.max(0, this.audio.currentTime - n.t0 + n.from); }
  get playing() { return this.wanted && !this.audio.paused; }
  get waiting() { return this.wanted && (this.audio.readyState < 3 || this.audio.seeking); }
  get ahead() {                            // seconds already in the browser, the next song included
    if (this.simple) return 0;
    const b = this.audio.buffered, t = this.audio.currentTime;
    for (let i = 0; i < b.length; i++) if (b.start(i) <= t + 0.1 && b.end(i) > t) return b.end(i) - t;
    return 0;
  }

  look() {
    const n = this.now;
    if (n && n !== this.last) { this.last = n; this.say('song', { key: n.key, song: n.song, quality: n.quality }); }
    if (!n) return;
    this.say('time');
    if (this.simple) return;
    const tail = this.line.at(-1);
    if (this.wanted && tail.done && !tail.next && this.audio.currentTime >= tail.t0 + tail.length - 0.15) { if (!this.over) { this.over = true; this.say('end'); } }
    if (this.wanted && this.stalled && Date.now() - this.stalled > 4000 && !this.over) { this.stalled = Date.now(); this.say('stall'); }
    this.wake?.();
  }

  // ---- what the player asks for
  play() { this.wanted = true; this.audio.play().catch((e) => { if (e.name === 'NotAllowedError') { this.wanted = false; this.say('blocked'); } }); this.say('state'); }
  pause() { this.wanted = false; this.audio.pause(); this.say('state'); }
  setVolume(v) { this.volume = v; this.audio.volume = v; if (this.spare) this.spare.volume = v; }

  async load(key, song, at = 0, play = true) {
    this.wanted = play; this.over = false; this.stalled = 0;
    if (play) this.audio.play().catch(() => {});          // inside the tap that asked for it, or phones refuse
    if (this.simple) return this.simpleLoad(key, song, at, play);
    const run = ++this.run;
    this.stop?.abort(); this.wake?.();
    const stop = this.stop = new AbortController();
    this.line = [{ key, song, t0: this.audio.currentTime, from: at, length: Math.max(0.1, (song.duration || 0) - at), quality: this.host.quality(song), starting: true }];
    this.last = null; this.look();
    try {
      await this.ready;
      await this.free(); if (run !== this.run) return;
      if (this.ms.readyState === 'ended') this.sb.timestampOffset = this.sb.timestampOffset;   // opens it again
      if (this.sb.buffered.length) await this.erase(0, Infinity);
      if (run !== this.run) return;
      // The new song goes where the clock already stands. Winding the clock back instead does not
      // work: with everything erased nothing can be sought, and the browser drops the request.
      this.line[0].t0 = this.audio.currentTime;
      if (play) this.play();
      await this.fill(run, stop.signal);
    } catch (e) { if (run === this.run && e.name !== 'AbortError') this.fail(e); }
  }

  seek(p) {
    const n = this.now;
    if (!n) return;
    p = Math.min(Math.max(0, p), Math.max(0, (n.song.duration || 0) - 0.5));
    if (this.simple) { if (n.quality.raw) this.audio.currentTime = p; else this.simpleLoad(n.key, n.song, p, this.wanted); return; }
    const t = p - n.from + n.t0, b = this.audio.buffered;
    this.over = false;
    if (t >= n.t0) for (let i = 0; i < b.length; i++) if (t >= b.start(i) && t < b.end(i) - 0.2) { this.audio.currentTime = t; this.look(); return; }
    this.load(n.key, n.song, p, this.wanted);
  }

  // The next song changed (queue edited, shuffle, repeat): what was prepared of the old one goes.
  async changed() {
    if (this.simple) { this.prepared = null; return; }
    const n = this.now, i = this.line.indexOf(n);
    if (!n || n.starting) return;
    const want = this.host.next(n.key), have = this.line[i + 1];
    if ((want?.key || null) === (have?.key || null)) { if (!have && want && n.done) { n.next = null; this.over = false; this.wake?.(); } return; }
    if (!have) return;                     // not reached yet: it will ask for the right one
    const p = this.position;
    if (!n.done) return;
    // Drop it and go on from the end of this song.
    const run = ++this.run; this.stop.abort(); this.wake?.();
    const stop = this.stop = new AbortController();
    this.line = this.line.slice(0, i + 1); n.next = null;
    try {
      await this.free(); if (run !== this.run) return;
      if (p < n.from + n.length - 1) await this.erase(n.t0 + n.length, Infinity);
      if (run === this.run) await this.fill(run, stop.signal);
    } catch (e) { if (run === this.run && e.name !== 'AbortError') this.fail(e); }
  }

  // ---- the source buffer, one thing at a time
  free() { return this.sb.updating ? new Promise((ok) => this.sb.addEventListener('updateend', ok, { once: true })) : Promise.resolve(); }
  async erase(from, to) { await this.free(); this.sb.remove(from, to); await this.free(); }
  async append(data, run) {
    for (;;) {
      await this.free();
      if (run !== this.run) throw new DOMException('', 'AbortError');
      try { this.sb.appendBuffer(data); await this.free(); return; } catch (e) {
        if (e.name !== 'QuotaExceededError') throw e;
        const t = this.audio.currentTime;                   // full: what has been heard goes first
        if (this.sb.buffered.length && this.sb.buffered.start(0) < t - 3) await this.erase(0, t - 2);
        else await this.rest(1000);
      }
    }
  }
  rest(ms) { return new Promise((ok) => { const t = setTimeout(done, ms), me = this; function done() { clearTimeout(t); if (me.wake === done) me.wake = null; ok(); } if (ms > 900) return; this.wake = done; }); }

  // ---- from the server into the buffer, song after song
  async fill(run, signal) {
    for (;;) {
      const item = this.line.at(-1);
      if (!item.done) await this.song(item, run, signal);
      if (run !== this.run) return;
      let next = null;
      while (!(next = this.host.next(item.key))) {            // the end of the queue, until something is added
        if (this.ms.readyState === 'open' && !this.sb.updating && !item.ended) { item.ended = true; this.ms.endOfStream(); }
        await sleep(400);
        if (run !== this.run) return;
      }
      item.next = next.key; this.over = false;
      this.line.push({ key: next.key, song: next.song, t0: item.t0 + item.length, from: 0, length: next.song.duration || 0, quality: this.host.quality(next.song) });
      if (this.line.length > 12 && this.line.indexOf(this.now) > 4) this.line.shift();
    }
  }

  async song(item, run, signal) {
    const raw = item.quality.raw, mime = raw ? FLAC : OPUS;
    let seq = 1, held = [], first = null, tries = 0, got = 0;
    const put = async (frames, init, rate) => {
      if (!frames.length) return;
      if (init) {
        await this.free();
        if (run !== this.run) return;
        if (this.mime !== mime) { this.sb.changeType(mime); this.mime = mime; }
        this.sb.appendWindowStart = 0; this.sb.appendWindowEnd = Infinity;
        this.sb.timestampOffset = item.t0 - init.zero / rate;
        this.sb.appendWindowStart = item.t0;
        await this.append(init.data, run);
      }
      await this.append(mediaSegment(seq++, frames[0].ts, frames), run);
      item.starting = false;
      // Enough for now: a minute and a half, less for big files (browsers hold about 12 MB of sound).
      const rateNow = (item.song.size || 0) / (item.song.duration || 1) || 130000, most = raw ? Math.min(90, 7e6 / rateNow) : 150;
      while (this.ahead > most && run === this.run) await this.rest(800);
      const t = this.audio.currentTime;
      if (this.sb.buffered.length && this.sb.buffered.start(0) < t - 40) await this.erase(0, t - 20);
    };

    for (;;) {
      try {
        if (raw) await this.flac(item, signal, async (frames, info) => {
          tries = 0;
          const start = first === null ? (first = frames[0].ts) : 0;
          // Asked for a point inside a frame: begin with the frame it is in.
          await put(frames, held && start !== null && got === 0 ? { data: info.init, zero: frames[0].ts } : null, info.rate);
          if (!got) item.from = frames[0].ts / info.rate;
          got = frames.at(-1).ts + frames.at(-1).dur;
          item.length = (got - first) / info.rate;
        }, () => got);
        else await this.opus(item, signal, async (frames, d, over) => {
          // The last packets wait until the stream's true length is known, then are cut to it.
          held.push(...frames);
          const send = over ? held : held.slice(0, -4);
          held = over ? [] : held.slice(-4);
          if (over && d.length !== null) { item.length = d.length / 48000; await this.free(); if (run === this.run) this.sb.appendWindowEnd = item.t0 + item.length; }
          const begin = got === 0;
          if (send.length) { got = 1; await put(send, begin ? { data: d.info.init, zero: d.info.skip } : null, 48000); }
        });
        break;
      } catch (e) {
        if (e.name === 'AbortError' || run !== this.run) throw new DOMException('', 'AbortError');
        if (++tries > 6 || /^(lost|not)/.test(e.message)) throw e;
        this.say('retry');
        await sleep(Math.min(8000, 400 * 2 ** tries));
        if (run !== this.run) throw new DOMException('', 'AbortError');
        if (!raw && got) throw new Error('the connection was lost');
        held = []; got = raw ? got : 0;
      }
    }
    await this.free();
    if (run !== this.run) return;
    this.sb.appendWindowEnd = Infinity;
    item.done = true;
  }

  async read(url, headers, signal) {
    const r = await fetch(url, { headers, signal, cache: 'no-store' });
    if (r.status === 401 || r.redirected && !/audio|octet/.test(r.headers.get('content-type') || '')) throw new Error('not signed in any more: reload the page');
    if (!r.ok) throw new Error(`the server said ${r.status}`);
    if (/json|xml|html/.test(r.headers.get('content-type') || '')) throw new Error('not a sound file: the server refused this song');
    return r;
  }
  // The first piece of the songs that may be asked for next, so that a skip starts at once.
  warm(songs) {
    if (this.simple) return;
    const urls = songs.map((song) => [this.host.quality(song), song]).filter(([q]) => q.raw).map(([q, song]) => this.host.url(song, q, 0));
    for (const url of this.heads.keys()) if (!urls.includes(url)) this.heads.delete(url);
    for (const url of urls) {
      if (this.heads.has(url)) continue;
      const got = this.read(url, { Range: `bytes=0-${HEAD - 1}` })
        .then(async (r) => ({ total: +(/\/(\d+)$/.exec(r.headers.get('content-range') || '')?.[1] || 0), bytes: new Uint8Array(await r.arrayBuffer()) }));
      got.catch(() => this.heads.delete(url));
      this.heads.set(url, got);
    }
  }

  measure(n, ms) { if (n > 100000 && ms > 5) { const v = n / ms * 1000; this.speed = this.speed ? this.speed * 0.6 + v * 0.4 : v; } }

  // The file as it is, in ranges; the next one is fetched while this one is being used.
  async flac(item, signal, give, done) {
    const url = this.host.url(item.song, item.quality, 0), size = { all: item.song.size || Infinity };
    const part = async (from, length = CHUNK) => {
      const t = performance.now(), r = await this.read(url, { Range: `bytes=${from}-${from + length - 1}` }, signal);
      const m = /\/(\d+)$/.exec(r.headers.get('content-range') || '');
      if (m) size.all = +m[1];
      const b = new Uint8Array(await r.arrayBuffer());
      this.measure(b.length, performance.now() - t);
      if (r.status === 200) size.all = b.length;
      return b;
    };
    const ready = await this.heads.get(url)?.catch(() => null);
    if (ready?.total) size.all = ready.total;
    if (signal.aborted) throw new DOMException('', 'AbortError');
    let first = ready?.total ? ready.bytes : await part(0, HEAD), info = Flac.head(first);
    while (info?.need || !info) {                             // a big picture sits in front of the sound
      if (first.length >= size.all) throw new Error('not a whole FLAC file');
      const more = await part(first.length), b = new Uint8Array(first.length + more.length);
      b.set(first); b.set(more, first.length); first = b; info = Flac.head(first);
    }
    const resume = done(), want = resume || Math.floor(item.from * info.rate);
    let at = info.start, d = new Flac(info);
    if (want) at = Math.max(info.start, info.start + Math.floor((size.all - info.start) * Math.max(0, want / info.total)) - 65536);
    if (at === info.start) d.seeking = false;
    let here = at < first.length ? Promise.resolve(first.subarray(at)) : part(at), close = !want, hops = 0;
    for (;;) {
      const b = await here, from = at;
      at += b.length;
      const end = at >= size.all;
      here = end ? null : part(at);
      here?.catch(() => {});
      let frames = d.push(b, end);
      if (!close && frames.length) {
        // FLAC is not evenly packed: step closer until the wanted frame is in reach.
        const f = frames[0], last = frames.at(-1);
        if (f.ts > want && from > info.start && hops < 12) {
          at = Math.max(info.start, from - Math.max(200000, Math.floor((f.ts - want) / info.total * (size.all - info.start) * 1.3)));
          d = new Flac(info); d.seeking = at !== info.start; here = part(at); hops++; continue;
        }
        if (last.ts + last.dur <= want) {
          const far = (want - last.ts) / info.total * (size.all - info.start);
          if (far > 3 * CHUNK && hops < 12 && here) { at = Math.min(size.all - CHUNK, at + Math.floor(far * 0.8)); d = new Flac(info); here = part(at); hops++; }
          if (here) continue;
        }
        frames = frames.filter((x) => x.ts + x.dur > want); close = true;
      }
      for (let i = 0; i < frames.length; i += 24) await give(frames.slice(i, i + 24), info);
      if (end) return;
    }
  }

  // A smaller copy, made by the server as it goes: read without pause, so nothing times out.
  async opus(item, signal, give) {
    const r = await this.read(this.host.url(item.song, item.quality, item.from), {}, signal), d = new Opus(), reader = r.body.getReader();
    const queue = []; let over = false, bad = null, bell = null, n = 0;
    const t = performance.now();
    (async () => { try { for (;;) { const x = await reader.read(); if (x.done) break; n += x.value.length; queue.push(x.value); bell?.(); } if (n > 300000) this.measure(n, performance.now() - t); } catch (e) { bad = e; } over = true; bell?.(); })();
    for (;;) {
      if (!queue.length && !over) await new Promise((ok) => { bell = ok; });
      if (signal.aborted) throw new DOMException('', 'AbortError');
      if (!queue.length) { if (bad) throw bad; await give([], d, true); return; }
      const frames = [];
      while (queue.length && frames.length < 100) frames.push(...d.push(queue.shift()));
      if (frames.length) await give(frames, d, false);
    }
  }

  // ---- the fallback: one element plays, the other has the next song ready
  simpleLoad(key, song, at, play) {
    const quality = this.host.quality(song), a = this.audio;
    this.solo = { key, song, from: quality.raw ? 0 : at, quality, t0: 0 }; this.prepared = null; this.last = null;
    a.src = this.host.url(song, quality, quality.raw ? 0 : at);
    if (quality.raw && at) a.addEventListener('loadedmetadata', () => { a.currentTime = at; }, { once: true });
    if (play) this.play();
    this.look(); this.prepare();
  }
  prepare() {
    clearTimeout(this.preparing);
    this.preparing = setTimeout(() => {
      const next = this.solo && this.host.next(this.solo.key);
      if (!next) return;
      const quality = this.host.quality(next.song);
      this.prepared = { key: next.key, song: next.song, from: 0, t0: 0, quality };
      this.spare.src = this.host.url(next.song, quality, 0); this.spare.load();
    }, 6000);
  }
  simpleNext() {
    const next = this.host.next(this.solo.key);
    if (!next) { this.say('end'); return; }
    if (this.prepared?.key !== next.key) return this.simpleLoad(next.key, next.song, 0, true);
    [this.audio, this.spare] = [this.spare, this.audio];
    this.solo = this.prepared; this.prepared = null; this.last = null;
    this.audio.volume = this.volume; this.play(); this.look(); this.prepare();
  }
}

// Gapless sound in a browser: an <audio> element stops between two files, however well the next one
// is preloaded. So the files are taken apart into their frames here and put back together as one
// endless MP4 stream for Media Source Extensions. FLAC frames go through untouched (bit for bit the
// file on disk); Opus, for the smaller qualities, loses its start-up padding on the way.

// ---- MP4 boxes ----------------------------------------------------------------------------------
const bytes = (...parts) => {
  const all = parts.map((p) => typeof p === 'string' ? Uint8Array.from(p, (c) => c.charCodeAt(0)) : p instanceof Uint8Array ? p : Uint8Array.from(p));
  const out = new Uint8Array(all.reduce((n, p) => n + p.length, 0));
  let at = 0;
  for (const p of all) { out.set(p, at); at += p.length; }
  return out;
};
const u16 = (n) => [(n >> 8) & 255, n & 255];
const u32 = (n) => [(n >>> 24) & 255, (n >>> 16) & 255, (n >>> 8) & 255, n & 255];
const u64 = (n) => [...u32(Math.floor(n / 4294967296)), ...u32(n >>> 0)];
const box = (name, ...parts) => { const b = bytes(...parts); return bytes(u32(b.length + 8), name, b); };
const full = (name, version, flags, ...parts) => box(name, [version, (flags >> 16) & 255, (flags >> 8) & 255, flags & 255], ...parts);
const MATRIX = [1, 0, 0, 0, 1, 0, 0, 0, 0x4000].flatMap((v, i) => i === 8 ? u32(0x40000000) : u32(v ? 0x10000 : 0));

export function initSegment({ rate, channels, bits, entry }) {
  const sound = box(entry.name, [0, 0, 0, 0, 0, 0], u16(1), u32(0), u32(0), u16(channels), u16(bits), u32(0), u16(rate > 65535 ? 0 : rate), u16(0), entry.config);
  const table = box('stbl', full('stsd', 0, 0, u32(1), sound), full('stts', 0, 0, u32(0)), full('stsc', 0, 0, u32(0)), full('stsz', 0, 0, u32(0), u32(0)), full('stco', 0, 0, u32(0)));
  const media = box('mdia', full('mdhd', 0, 0, u32(0), u32(0), u32(rate), u32(0), u16(0x55c4), u16(0)), full('hdlr', 0, 0, u32(0), 'soun', u32(0), u32(0), u32(0), 'sound\0'),
    box('minf', full('smhd', 0, 0, u32(0)), box('dinf', full('dref', 0, 0, u32(1), full('url ', 0, 1))), table));
  return bytes(box('ftyp', 'iso5', u32(512), 'iso5iso6mp41'),
    box('moov', full('mvhd', 0, 0, u32(0), u32(0), u32(rate), u32(0), u32(0x10000), u16(0x100), u16(0), u32(0), u32(0), MATRIX, new Uint8Array(24), u32(2)),
      box('trak', full('tkhd', 0, 3, u32(0), u32(0), u32(1), u32(0), u32(0), u32(0), u32(0), u16(0), u16(0), u16(0x100), u16(0), MATRIX, u32(0), u32(0)), media),
      box('mvex', full('trex', 0, 0, u32(1), u32(1), u32(0), u32(0), u32(0)))));
}

// frames: [{data, dur}] in a row, the first at `ts` (in samples from the start of the stream)
export function mediaSegment(seq, ts, frames) {
  const size = frames.reduce((n, f) => n + f.data.length, 0);
  const traf = (offset) => box('traf', full('tfhd', 0, 0x020000, u32(1)), full('tfdt', 1, 0, u64(ts)),
    full('trun', 0, 0x000301, u32(frames.length), u32(offset), frames.flatMap((f) => [...u32(f.dur), ...u32(f.data.length)])));
  const moof = (offset) => box('moof', full('mfhd', 0, 0, u32(seq)), traf(offset));
  const head = moof(moof(0).length + 8);
  const out = new Uint8Array(head.length + 8 + size);
  out.set(head); out.set(u32(size + 8), head.length); out.set([109, 100, 97, 116], head.length + 4);
  let at = head.length + 8;
  for (const f of frames) { out.set(f.data, at); at += f.data.length; }
  return out;
}

// ---- bytes that arrive in pieces ----------------------------------------------------------------
class Pile {
  constructor() { this.buf = new Uint8Array(0); }
  push(chunk) {
    if (!this.buf.length) { this.buf = chunk; return; }
    const b = new Uint8Array(this.buf.length + chunk.length);
    b.set(this.buf); b.set(chunk, this.buf.length); this.buf = b;
  }
  drop(n) { this.buf = this.buf.subarray(n); }
}

// ---- FLAC ---------------------------------------------------------------------------------------
const CRC8 = new Uint8Array(256).map((_, i) => { for (let k = 0; k < 8; k++) i = i & 128 ? (i << 1) ^ 7 : i << 1; return i & 255; });
const BLOCKS = [0, 192, 576, 1152, 2304, 4608, 0, 0, 256, 512, 1024, 2048, 4096, 8192, 16384, 32768];

// The header of a FLAC frame at b[i], or null: {number, size (samples), variable}. `short` = the
// bytes end before the header does.
function frameHeader(b, i) {
  if (b[i] !== 0xff || (b[i + 1] & 0xfe) !== 0xf8) return null;
  const size = b[i + 2] >> 4, rate = b[i + 2] & 15;
  if (!size || rate === 15 || b[i + 3] >> 4 > 10 || ((b[i + 3] >> 1) & 7) === 3 || b[i + 3] & 1) return null;
  let p = i + 4, first = b[p++], more = 0, number = first;
  if (first >= 0x80) {
    if (first < 0xc0 || first === 0xff) return null;
    more = first >= 0xfe ? 6 : first >= 0xfc ? 5 : first >= 0xf8 ? 4 : first >= 0xf0 ? 3 : first >= 0xe0 ? 2 : 1;
    number = more === 6 ? 0 : first & (0x3f >> more);
    for (let k = 0; k < more; k++) { if ((b[p] & 0xc0) !== 0x80) return null; number = number * 64 + (b[p++] & 0x3f); }
  }
  let samples = BLOCKS[size];
  if (size === 6) samples = b[p++] + 1;
  if (size === 7) { samples = b[p] * 256 + b[p + 1] + 1; p += 2; }
  if (rate === 12) p++;
  if (rate === 13 || rate === 14) p += 2;
  let crc = 0;
  for (let k = i; k < p; k++) crc = CRC8[crc ^ b[k]];
  return crc === b[p] ? { number, samples, variable: b[i + 1] & 1 } : null;
}

const HEADER = 18;     // the longest a frame header can be, and a little
const SHORTEST = 10;   // the shortest a whole frame can be: silence packs into about 14 bytes

export class Flac {
  constructor(info) { this.pile = new Pile(); this.info = info || null; this.next = null; this.seeking = !!info; }

  // The file's start: {rate, channels, bits, total, start, init}; null while there is too little of it.
  static head(b) {
    if (b.length < 46) return null;
    let at = 0;
    if (b[0] === 0x49 && b[1] === 0x44 && b[2] === 0x33) at = 10 + (b[6] << 21 | b[7] << 14 | b[8] << 7 | b[9]);   // an ID3 tag somebody put in front
    if (String.fromCharCode(...b.subarray(at, at + 4)) !== 'fLaC') { if (b.length > at + 4) throw new Error('not a FLAC file'); return null; }
    const si = b.slice(at + 8, at + 42), v = new DataView(si.buffer);
    for (at += 4; ;) {
      if (b.length < at + 4) return { need: at + 4 };
      const last = b[at] & 128, n = b[at + 1] << 16 | b[at + 2] << 8 | b[at + 3];
      at += 4 + n;
      if (last) break;
    }
    const rate = v.getUint32(10) >>> 12, channels = ((si[12] >> 1) & 7) + 1, bits = ((si[12] & 1) << 4 | si[13] >> 4) + 1;
    const total = (si[13] & 15) * 4294967296 + v.getUint32(14);
    const init = initSegment({ rate, channels, bits, entry: { name: 'fLaC', config: full('dfLa', 0, 0, [0x80], [0, 0, 34], si) } });
    return { rate, channels, bits, total, start: at, init, block: v.getUint16(2), least: v.getUint32(3) >>> 8 };
  }

  // bytes in, whole frames out: [{data, dur, ts}]
  push(chunk, end = false) {
    this.pile.push(chunk);
    const out = [], info = this.info;
    for (;;) {
      const b = this.pile.buf;
      if (this.seeking) {            // dropped somewhere into the file: the first real frame from here
        let i = -1, h = null;
        while ((i = b.indexOf(0xff, i + 1)) >= 0 && i + (end ? SHORTEST : HEADER) <= b.length) if ((h = frameHeader(b, i)) && this.confirmed(b, i, h)) break; else h = null;
        if (!h) { if (b.length > HEADER && i < 0) this.pile.drop(b.length - HEADER); return out; }
        this.pile.drop(i); this.seeking = false; this.here = h; continue;
      }
      if (b.length < (end ? SHORTEST : HEADER)) break;
      const h = this.here || frameHeader(b, 0);
      if (!h) throw new Error('lost in a FLAC file');
      const want = h.variable ? h.number + h.samples : h.number + 1;
      // info.least is the smallest frame the file says it has (0 = not said).
      let i = Math.max(SHORTEST, info.least) - 1, n = null;
      while ((i = b.indexOf(0xff, i + 1)) >= 0 && i + (end ? SHORTEST : HEADER) <= b.length) if ((n = frameHeader(b, i)) && n.number === want) break; else n = null;
      if (!n && !end) { this.here = h; break; }
      out.push(this.frame(h, b.slice(0, n ? i : b.length)));
      this.here = n;
      this.pile.drop(n ? i : b.length);
      if (!n) break;
    }
    return out;
  }

  // A chance match inside sound data is told from a frame by the frame after it.
  confirmed(b, i, h) {
    const want = h.variable ? h.number + h.samples : h.number + 1, from = h.variable ? h.number : h.number * this.info.block;
    if (from >= this.info.total && this.info.total) return false;
    for (let k = i + SHORTEST; (k = b.indexOf(0xff, k)) >= 0 && k + SHORTEST <= b.length; k++) { const n = frameHeader(b, k); if (n && n.number === want) return true; }
    return from + h.samples === this.info.total;
  }

  frame(h, data) { return { data, dur: h.samples, ts: h.variable ? h.number : h.number * this.info.block }; }
}

// ---- Opus in Ogg --------------------------------------------------------------------------------
const opusSamples = (p) => {
  const c = p[0] >> 3, n = p[0] & 3, len = c < 12 ? [480, 960, 1920, 2880][c & 3] : c < 16 ? [480, 960][c & 1] : [120, 240, 480, 960][c & 3];
  return len * (n === 0 ? 1 : n < 3 ? 2 : p[1] & 63);
};

export class Opus {
  constructor() { this.pile = new Pile(); this.part = []; this.seen = 0; this.ts = 0; this.end = null; this.info = null; }

  push(chunk) {
    this.pile.push(chunk);
    const out = [];
    for (;;) {
      const b = this.pile.buf;
      if (b.length < 27) break;
      if (b[0] !== 79 || b[1] !== 103 || b[2] !== 103 || b[3] !== 83) throw new Error('not an Ogg stream');
      const segs = b[26];
      if (b.length < 27 + segs) break;
      const lace = b.subarray(27, 27 + segs), size = lace.reduce((x, y) => x + y, 0);
      if (b.length < 27 + segs + size) break;
      let at = 27 + segs;
      for (const l of lace) {
        this.part.push(b.slice(at, at + l)); at += l;
        if (l < 255) { const p = bytes(...this.part); this.part = []; this.packet(p, out); }
      }
      const v = new DataView(b.buffer, b.byteOffset + 6, 8);
      if (this.info && b[5] & 4) this.end = v.getUint32(0, true) + v.getUint32(4, true) * 4294967296;
      this.pile.drop(at);
    }
    return out;
  }

  packet(p, out) {
    if (this.seen++ === 0) {
      const skip = p[10] | p[11] << 8, channels = p[9];
      this.info = { rate: 48000, channels, skip, init: initSegment({ rate: 48000, channels, bits: 16, entry: { name: 'Opus', config: box('dOps', [0, channels], u16(skip), [p[15], p[14], p[13], p[12]], [p[17], p[16]], [0]) } }) };
    } else if (this.seen > 2 && p.length) { const dur = opusSamples(p); out.push({ data: p, dur, ts: this.ts }); this.ts += dur; }
  }

  // how long the sound is, in samples, once the last page is in
  get length() { return this.end === null ? null : this.end - this.info.skip; }
}

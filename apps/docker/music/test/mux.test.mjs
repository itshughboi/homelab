// node --test apps/docker/music/test   (needs FLAC=<file.flac> and OPUS=<file.opus>; WRITE=<folder> keeps the MP4s)
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, writeFileSync } from 'node:fs';
import { Flac, Opus, mediaSegment } from '../web/js/mux.js';

const feed = (d, b, step, last) => { const out = []; for (let i = 0; i < b.length; i += step) out.push(...d.push(b.subarray(i, i + step), last && i + step >= b.length)); return out; };
const mp4 = (init, frames) => { const p = [init]; for (let i = 0, s = 1; i < frames.length; i += 50) p.push(mediaSegment(s++, frames[i].ts, frames.slice(i, i + 50))); return Buffer.concat(p); };

test('FLAC: every sample, in order, in pieces of any size', { skip: !process.env.FLAC }, () => {
  const b = new Uint8Array(readFileSync(process.env.FLAC)), info = Flac.head(b);
  for (const step of [65536, 4099, 1 << 21]) {
    const frames = feed(new Flac2(info), b.subarray(info.start), step, true);
    assert.equal(frames.reduce((n, f) => n + f.dur, 0), info.total);
    assert.equal(frames.reduce((n, f) => n + f.data.length, 0), b.length - info.start);
    frames.reduce((ts, f) => (assert.equal(f.ts, ts), ts + f.dur), 0);
    if (process.env.WRITE && step === 65536) writeFileSync(process.env.WRITE + '/flac.mp4', mp4(info.init, frames));
  }
});
class Flac2 extends Flac { constructor(i) { super(i); this.seeking = false; } }

test('FLAC: dropped into the middle, it finds a true frame', { skip: !process.env.FLAC }, () => {
  const b = new Uint8Array(readFileSync(process.env.FLAC)), info = Flac.head(b);
  const all = new Map(feed(new Flac2(info), b.subarray(info.start), 65536, true).map((f) => [f.ts, f.data.length]));
  for (let k = 1; k < 40; k++) {
    const at = info.start + Math.floor((b.length - info.start) * k / 41), got = new Flac(info).push(b.subarray(at, at + 400000));
    assert.ok(got.length > 3, `nothing found at ${k}/41`);
    for (const f of got) assert.equal(all.get(f.ts), f.data.length);
  }
});

test('Opus: packets and length', { skip: !process.env.OPUS }, () => {
  const b = new Uint8Array(readFileSync(process.env.OPUS));
  for (const step of [65536, 1000]) {
    const d = new Opus(), frames = feed(d, b, step);
    assert.ok(frames.length > 10 && d.length > 0);
    const total = frames.reduce((n, f) => n + f.dur, 0);
    assert.ok(total - d.info.skip >= d.length && total - d.info.skip - d.length < 2880, `${total} ${d.length}`);
    if (process.env.WRITE && step === 65536) { writeFileSync(process.env.WRITE + '/opus.mp4', mp4(d.info.init, frames)); console.log('samples', d.length, 'skip', d.info.skip); }
  }
});

// Digital silence packs into frames of about 14 bytes, shorter than a header can be at its longest.
// Made here byte by byte, so this one needs no file.
function silence(count) {
  const crc8 = (a) => a.reduce((c, x) => { c ^= x; for (let k = 0; k < 8; k++) c = c & 128 ? ((c << 1) ^ 7) & 255 : (c << 1) & 255; return c; }, 0);
  const frames = Array.from({ length: count }, (_, n) => { const h = [0xff, 0xf8, 0xc9, 0x18, n]; return [...h, crc8(h), 0, 0, 0, 0, 0, 0, 0x12, 0x34]; });
  const total = count * 4096, si = new Uint8Array(34), v = new DataView(si.buffer);
  v.setUint16(0, 4096); v.setUint16(2, 4096);
  v.setUint32(10, (44100 << 12) | (1 << 9) | (15 << 4)); v.setUint32(14, total);
  return { total, bytes: Uint8Array.from([0x66, 0x4c, 0x61, 0x43, 0x80, 0, 0, 34, ...si, ...frames.flat()]) };
}

test('FLAC: silent frames are told apart, to the last one', () => {
  const { total, bytes } = silence(100), info = Flac.head(bytes);
  for (const step of [1 << 20, 64, 7]) {
    const frames = feed(new Flac2(info), bytes.subarray(info.start), step, true);
    assert.equal(frames.length, 100, `in pieces of ${step}`);
    assert.equal(frames.reduce((n, f) => n + f.dur, 0), total);
  }
  const got = new Flac(info).push(bytes.subarray(info.start + 14 * 50 + 3), true);
  assert.equal(got[0].ts, 51 * 4096);
  assert.equal(got.length, 49);
});

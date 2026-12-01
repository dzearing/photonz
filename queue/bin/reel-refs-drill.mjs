#!/usr/bin/env node
// Drills queue/bin/reel-refs.mjs: the picture measure and the originality bar.
//   node queue/bin/reel-refs-drill.mjs
import assert from 'node:assert/strict';
import { measureSources, sharedLines, originality } from './reel-refs.mjs';

const canvas = { width: 1920, height: 1080 };
const full = { x: 0, y: 0, width: 1920, height: 1080 };
const clip = (name, a, b, frame = full) => ({ kind: 'clip', name, time: { inSeconds: a, outSeconds: b }, frame });
let n = 0;
const check = (what, fn) => { fn(); n++; console.log(`ok  ${what}`); };

check('a full-frame reference shot for 4 of 10 s is 40% reference, the rest ours', () => {
  const doc = { canvas, durationSeconds: 10, layers: [clip('ref', 0, 4)] };
  const m = measureSources(doc, { ref: { kind: 'reference', film: 'abc', what: 'their shot' } });
  assert.equal(m.share.reference, 0.4);
  assert.equal(m.share.ours, 0.6);
  assert.equal(m.slices.length, 2);
  assert.deepEqual([m.slices[0].from, m.slices[0].to, m.slices[0].kind], [0, 4, 'reference']);
});

check('the topmost clip wins, and a half-width inset over our backdrop counts half', () => {
  const doc = { canvas, durationSeconds: 2, layers: [
    clip('top', 0, 1),
    clip('under', 0, 1),
    clip('inset', 1, 2, { x: 0, y: 0, width: 960, height: 1080 }),
  ] };
  const m = measureSources(doc, { top: { kind: 'page' }, under: { kind: 'brand' }, inset: { kind: 'brand' } });
  assert.equal(m.share.page, 0.5);
  assert.equal(m.share.brand, 0.25);
  assert.equal(m.share.ours, 0.25);
});

check('type over a brand shot does not make the shot ours', () => {
  const doc = { canvas, durationSeconds: 1, layers: [{ kind: 'text', name: 'Line', time: { inSeconds: 0, outSeconds: 1 }, frame: full }, clip('b', 0, 1)] };
  const m = measureSources(doc, { b: { kind: 'brand' } });
  assert.equal(m.share.brand, 1);
});

check('a clip with no kind is refused, never guessed', () => {
  assert.throws(() => measureSources({ canvas, durationSeconds: 1, layers: [clip('x', 0, 1)] }, {}), /no kind for clip/);
});

check('shared lines match case and punctuation aside, and a line cut out of theirs counts', () => {
  const r = sharedLines(['Describe it.', 'Design it.', 'Your big ideas, realized', 'Bloom on cue.'], ['If you can describe it, you can design it.', 'Your big ideas, realized.']);
  assert.equal(r.of, 4);
  assert.equal(r.same, 3);
});

check('a line said twice counts once, and the product name is not a line', () => {
  const r = sharedLines(['Copilot+ PC', 'Copilot+ PC', 'More is possible', 'More is possible'], ['Copilot+ PC lockup', 'More is possible'], ['Copilot+ PC']);
  assert.equal(r.of, 1);
  assert.equal(r.same, 1);
});

check('a short line cut from theirs counts, a shared single word does not', () => {
  const r = sharedLines(['Tap less.', 'Do more.', 'More.', 'Every color'], ['Tap less. Do more.', 'Ask more of your phone.']);
  assert.equal(r.same, 2);
});

check('the originality bar: half ours, a quarter theirs at most, own story, order and lines', () => {
  const own = [{ aspect: 'story', follows: 'no' }, { aspect: 'order', follows: 'no' }, { aspect: 'lines', follows: 'no' }];
  assert.equal(originality({ ours: 0.6, reference: 0.2 }, own).pass, true);
  assert.equal(originality({ ours: 0.4, reference: 0.2 }, own).pass, false);
  assert.equal(originality({ ours: 0.6, reference: 0.3 }, own).pass, false);
  assert.equal(originality({ ours: 0.9, reference: 0 }, [{ aspect: 'story', follows: 'partly' }, ...own.slice(1)]).pass, false);
});

console.log(`${n} checks passed`);

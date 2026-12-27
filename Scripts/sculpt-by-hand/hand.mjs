#!/usr/bin/env node
// The hands of somebody sculpting from reference pictures (run.mjs beside it):
// the second look's pointer and keys (queue/bin/second-look-hand.mjs), the
// pictures on their desk, and a place to write down each time they got stuck.
import { mkdirSync, copyFileSync, existsSync, readdirSync } from 'node:fs';
import { join } from 'node:path';
import { ACTIONS, useApp, send, state, save, file, image, text, clock, left, serve } from '../../queue/bin/second-look-hand.mjs';

const REFS = process.env.SECOND_LOOK_REFS || '';
const names = () => readdirSync(REFS).filter((f) => f.endsWith('.png')).map((f) => f.replace(/\.png$/, ''));
state.stuck = []; state.stages = []; state.finished = null;
let frame = 0;

// A person drags a picture from the Finder onto the window.
const more = (line, scale) => {
  const m = line.trim().match(/^drop\s+(\S+)\s+([\d.]+)\s+([\d.]+)$/i);
  if (!m) return null;
  if (!names().includes(m[1])) throw new Error(`the pictures on your desk are ${names().join(', ')}`);
  return [{ do: 'dropImage', file: join(REFS, `${m[1]}.png`), at: [m[2] * scale, m[3] * scale], space: 'window' }];
};
// One picture of the window for each thing done, for the film.
async function after() {
  frame += 1;
  const name = `frame-${String(frame).padStart(5, '0')}`;
  await send([{ do: 'snapshot', name }]);
  const real = file('out', `${name}-sc.png`), drawn = file('out', `${name}.png`);
  mkdirSync(file('frames'), { recursive: true });
  const from = existsSync(real) ? real : drawn;
  if (existsSync(from)) copyFileSync(from, file('frames', `${name}.png`));
}
const newest = () => Math.max(0, ...readdirSync(file('pictures')).map((f) => parseInt(f, 10) || 0));

const string = (description) => ({ type: 'string', description });
const TOOLS = [
  { name: 'use_app', description: `Use the app with a pointer and keys, then get a picture of its window. The window is 1440 by 900; places are counted from its top left corner and match the picture's pixels.\n${ACTIONS}\n  drop NAME X Y                  drags one of the pictures on your desk from the Finder and lets go of it at X Y`,
    inputSchema: { type: 'object', properties: { do: { type: 'array', items: { type: 'string' }, description: 'The actions, in order, at most 25' }, picture: { type: 'boolean', description: 'false to skip the picture' } }, required: ['do'] } },
  { name: 'reference', description: 'Look at one of the pictures on your desk.', inputSchema: { type: 'object', properties: { name: string('Its name') }, required: ['name'] } },
  { name: 'stuck', description: 'Write down one time you were stopped, guessed wrong, got something you did not expect, or needed an answer the window did not give. Write it when it happens.',
    inputSchema: { type: 'object', properties: { stage: string('The stage you were in'), wanted: string('What you wanted to do'), happened: string('What you tried and what happened instead'), way_round: string('How you got on, or that you gave up on it'), cost: { type: 'number', description: 'About how many actions it cost you' }, picture: { type: 'number', description: 'The picture that shows it' } }, required: ['stage', 'wanted', 'happened', 'way_round', 'cost', 'picture'] } },
  { name: 'stage_done', description: 'Call this when a stage is finished, with the pictures that show it from the front, the side and a corner.',
    inputSchema: { type: 'object', properties: { stage: string('Its name'), pictures: { type: 'array', items: { type: 'number' } }, beside_the_reference: string('Where it is still off, compared with the reference') }, required: ['stage', 'pictures', 'beside_the_reference'] } },
  { name: 'finish', description: 'Once, at the end.', inputSchema: { type: 'object', properties: { says: string('Two or three plain sentences: is it a head, and what was hardest'), steps: { type: 'array', items: { type: 'string' }, description: 'The steps you would tell the next person to follow, naming the tools as the window names them' } }, required: ['says', 'steps'] } },
];

async function call(name, a) {
  if (state.finished) return [text('You are finished. Stop here.')];
  if (name === 'use_app') return useApp(a, { more, after });
  if (name === 'reference') return names().includes(a.name) ? [image(join(REFS, `${a.name}.png`))] : [text(`They are ${names().join(', ')}.`)];
  if (name === 'stuck') { state.stuck.push({ ...a, at: Math.round(left()), actions: state.actions }); save(); return [text(`Written down (${state.stuck.length}). ${clock()}`)]; }
  if (name === 'stage_done') { state.stages.push({ ...a, last: newest(), at: Math.round(left()), actions: state.actions, frame }); save(); return [text(`Noted. ${clock()}`)]; }
  if (name === 'finish') { state.finished = a; state.answer = { says: a.says }; save(); return [text('Thank you. You are finished: stop here.')]; }
  throw new Error(`no tool ${name}`);
}
serve(TOOLS, call);

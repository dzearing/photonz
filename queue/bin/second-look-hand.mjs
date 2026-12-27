#!/usr/bin/env node
// The tester's hands: the one tool server a second look's agent is given
// (queue/bin/second-look.mjs). It has no shell, no files and no repository, so
// it cannot read what the builder wrote; it can only use the app and answer.
//
// Tools: `use_app` (pointer, keys, menus; answers with a picture of the
// window), `film_frames` (what a film caught, frame by frame), `found` (write
// a fault down, with its picture) and `answer` (the verdict).
//
// The app is a probe already up in live mode (Sources/PhotonzCore/
// PlaytestLive.swift): each use_app is one batch file in SESSION/live. A
// picture is handed over one pixel to the point, so a place seen at (x, y) is
// clicked at (x, y).
//
// Env: SECOND_LOOK_SESSION the session folder, SECOND_LOOK_MINUTES the clock.
import { readFileSync, writeFileSync, renameSync, existsSync, mkdirSync, readdirSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { execFileSync, spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { createInterface } from 'node:readline';
import { stepsThatNeedTheMac } from './walk-needs-the-mac.mjs';

const HERE = dirname(fileURLToPath(import.meta.url));

// ---- the words a tester writes, as the harness's steps ----------------------
const MODS = { cmd: 'command', command: 'command', shift: 'shift', option: 'option', alt: 'option', ctrl: 'control', control: 'control' };

export const ACTIONS = `One action per line:
  click X Y [double|triple] [shift] [command] [option]
  move X Y                       the pointer rests there, no button down
  drag X1 Y1 X2 Y2 [shift] [command] [option] [hold]     hold adds a picture taken with the button still down
  right-click X Y                lists the menu it opens
  right-click X Y > Row Title    picks a row of it; a dropdown is picked from the same way
  key K                          a letter, digit, return, escape, tab, space, delete, left, right, up, down; with modifiers: key command+z
  key option                     taps Option on its own, which in some tools changes what they make
  type 200mm                     one key after another, as fingers do
  scroll X Y DX DY               two fingers on the trackpad at X Y
  pinch X Y AMOUNT               0.5 opens the fingers by half, -0.3 closes them
  menu Edit                      lists a menu of the menu bar
  menu Edit > Undo               picks a row
  hover X Y                      rests there until a tooltip shows
  press "Words"                  clicks a control in the panel on the right by its words; press "Fixed" in "Width"
  wait SECONDS                   at most 5
  film start | film stop         films the window; up to 20 seconds
  new picture | new video        a fresh empty document
  open photo | open screenshot | open recording     something ready made to work on`;

const SHIFTED = { '"': "'", '+': '=', '*': '8', '(': '9', ')': '0', ':': ';', '%': '5', '?': '/', '!': '1', '#': '3', '&': '7', _: '-' };
const SAMPLES = {
  photo: 'Tests/PhotonzRenderTests/Fixtures/settings-pane-2x.png',
  screenshot: 'Tests/PhotonzRenderTests/Fixtures/settings-pane-2x.png',
};
const WINDOW = { width: 1440, height: 900 };

export function stepsFor(line, { repo = '', nth = 0, scale: by = 1 } = {}) {
  const words = line.trim().split(/\s+/);
  const verb = (words[0] || '').toLowerCase();
  const rest = line.trim().slice(words[0].length).trim();
  const flags = words.slice(1).filter((w) => !/^-?[\d.]+$/.test(w)).map((w) => w.toLowerCase());
  const nums = words.slice(1).filter((w) => /^-?[\d.]+$/.test(w)).map(Number);
  const modifiers = flags.filter((f) => MODS[f]).map((f) => MODS[f]);
  const need = (n) => { if (nums.length < n) throw new Error(`"${line}" needs ${n} numbers`); };
  const at = (i = 0) => [nums[i] * by, nums[i + 1] * by];
  const win = { space: 'window' };
  const mods = modifiers.length ? { modifiers } : {};
  switch (verb) {
    case 'click': {
      need(2);
      const count = flags.includes('triple') ? 3 : flags.includes('double') ? 2 : 1;
      return [{ do: 'move', at: at(), ...win }, { do: 'wait', seconds: 0.15 },
        { do: 'click', at: at(), ...win, ...(count > 1 ? { count } : {}), ...mods }];
    }
    case 'move': need(2); return [{ do: 'move', at: at(), ...win, ...mods }];
    case 'hover': need(2); return [{ do: 'hover', at: at(), ...win }];
    case 'drag': {
      need(4);
      return [{ do: 'drag', from: at(), to: at(2), ...win, ...mods, ...(flags.includes('hold') ? { hold: `held-${nth}` } : {}) }];
    }
    case 'right-click': {
      need(2);
      const choose = rest.includes('>') ? rest.slice(rest.indexOf('>') + 1).trim() : '';
      return [{ do: 'rightClick', at: at(), ...win, ...(choose ? { choose } : {}) }];
    }
    case 'key': {
      const parts = rest.split('+').map((p) => p.trim());
      const key = (rest.endsWith('+') ? '+' : parts.pop() || '').toLowerCase();
      const held = parts.filter(Boolean).map((p) => MODS[p.toLowerCase()] || (() => { throw new Error(`"${p}" is not a modifier`); })());
      if (!key) throw new Error('key needs a key');
      // A chord belongs to the menu bar; a bare key goes to the window.
      return [held.some((m) => m !== 'shift') ? { do: 'shortcut', key, modifiers: held } : { do: 'key', key, ...(held.length ? { modifiers: held } : {}) }];
    }
    case 'type':
      if (!rest) throw new Error('type needs something to type');
      return [...rest].map((c) => (c === ' ' ? { do: 'key', key: 'space' }
        : SHIFTED[c] ? { do: 'key', key: SHIFTED[c], modifiers: ['shift'] } : /[A-Z]/.test(c) ? { do: 'key', key: c.toLowerCase(), modifiers: ['shift'] } : { do: 'key', key: c }));
    case 'scroll': need(4); return [{ do: 'modelerGesture', gesture: 'scroll', at: at(), ...win, by: [nums[2], nums[3]], seconds: 0.5 }];
    case 'pinch': need(3); return [{ do: 'modelerGesture', gesture: 'pinch', at: at(), ...win, by: [nums[2]], seconds: 0.4 }];
    case 'menu': {
      const path = rest.split('>').map((p) => p.trim()).filter(Boolean);
      if (!path.length) throw new Error('menu needs a menu name');
      return [{ do: 'menus', stage: `menu-${nth}`, menu: path[0], ...(path.length > 1 ? { choose: path.join(' > ') } : {}) }];
    }
    case 'press': {
      const m = rest.match(/^"([^"]+)"(?:\s+in\s+"([^"]+)")?/);
      if (!m) throw new Error('press needs the words in quotes, press "Fixed" in "Width"');
      return [{ do: 'press', control: m[1], ...(m[2] ? { in: m[2] } : {}) }];
    }
    case 'wait': return [{ do: 'wait', seconds: Math.min(5, Math.max(0.1, nums[0] || 0.5)), onTheClock: true }];
    case 'film':
      if (flags[0] === 'start') return [{ do: 'filmStart', name: `film-${nth}`, scale: 1 }];
      if (flags[0] === 'stop') return [{ do: 'filmStop' }];
      throw new Error('film start or film stop');
    case 'new':
      if (flags[0] === 'video') return [{ do: 'blankVideo', ...WINDOW }];
      return [{ do: 'blank', canvasWidth: 1600, canvasHeight: 1000, ...WINDOW }];
    case 'open': {
      if (flags[0] === 'recording') return [{ do: 'action', action: 'openSampleRecording' }];
      const file = SAMPLES[flags[0]];
      if (!file) throw new Error('open photo, open screenshot or open recording');
      return [{ do: 'open', file: join(repo, file), ...WINDOW }];
    }
    default: throw new Error(`"${verb}" is not something the hand can do`);
  }
}

// ---- the session on disk ----------------------------------------------------
const SESSION = process.env.SECOND_LOOK_SESSION || '';
const MINUTES = Number(process.env.SECOND_LOOK_MINUTES) || 10;
const REPO = process.env.SECOND_LOOK_REPO || join(HERE, '..', '..');
export const file = (...p) => join(SESSION, ...p);
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const readJSON = (f, or) => { try { return JSON.parse(readFileSync(f, 'utf8')); } catch { return or; } };

const began = Date.now();
// Window points to a pixel of the picture: a recording opens a window of its
// own size, and a place is always given as it is seen in the last picture.
let scale = 1;
let batch = 0, picture = 0, films = 0, nth = 0, rolling = null, refusedWithoutFilm = false, askedForParts = 0;
export const state = { findings: [], answer: null, batches: 0, actions: 0, filmed: 0 };
export const save = () => { state.batches = batch; writeFileSync(file('look.json.part'), JSON.stringify(state, null, 2)); renameSync(file('look.json.part'), file('look.json')); };

export const left = () => MINUTES * 60 - (Date.now() - began) / 1000;
export const clock = () => {
  const s = Math.round(left());
  if (s <= 0) return 'Your time is up. Call answer now.';
  if (s < 100) return `${s} seconds left: write down what you have with found, then call answer.`;
  return `${Math.floor(s / 60)} min ${s % 60} s left.`;
};

export async function send(steps, seconds = 60) {
  batch += 1;
  const ask = file('live', `${batch}.json`), done = file('live', `${batch}.done.json`);
  writeFileSync(ask + '.part', JSON.stringify({ steps }));
  renameSync(ask + '.part', ask);
  const until = Date.now() + seconds * 1000;
  while (Date.now() < until) {
    if (existsSync(done)) return readJSON(done, { status: 'failed', error: 'unreadable answer', said: [] });
    if (existsSync(file('somebody-came-back'))) return { status: 'gone', error: 'somebody came back to this Mac, so the app was quit. Not a crash: stop here', said: [] };
    if (existsSync(file('out', 'done.json'))) return { status: 'gone', error: 'the app went away', said: [] };
    if (batch > 0 && !appIsUp()) return { status: 'gone', error: 'THE APP QUIT while doing this', said: [] };
    await sleep(40);
  }
  return { status: 'failed', error: `the app did not finish this in ${seconds} seconds`, said: [] };
}

let lastUp = 0;
function appIsUp() {
  if (process.env.SECOND_LOOK_APP_PID === undefined) return true;
  if (Date.now() - lastUp < 1000) return true;
  try { process.kill(Number(process.env.SECOND_LOOK_APP_PID), 0); lastUp = Date.now(); return true; } catch { return false; }
}

// A picture as the tester gets it: a pixel to the point, small enough to read.
export function handOver(name) {
  const real = file('out', `${name}-sc.png`), drawn = file('out', `${name}.png`);
  const from = existsSync(real) ? real : drawn;
  if (!existsSync(from)) return null;
  picture += 1;
  mkdirSync(file('pictures'), { recursive: true });
  const to = file('pictures', `${picture}.jpg`);
  execFileSync('/usr/bin/sips', ['-s', 'format', 'jpeg', '-s', 'formatOptions', '80', '--resampleWidth', String(WINDOW.width), from, '--out', to], { stdio: 'ignore' });
  return { number: picture, path: to };
}
export const image = (path) => ({ type: 'image', data: readFileSync(path).toString('base64'), mimeType: 'image/jpeg' });
export const text = (t) => ({ type: 'text', text: t });

// The harness writes for whoever debugs a walk. The tester needs what the app
// did: rows of a menu, what a click reached, and never a stopwatch reading.
const TELLING = /^(menus|rightClick|hover|press|filmStop)/;
const plain = (said) => said.filter((s) => TELLING.test(s))
  .map((s) => s.replace(/nothing in the probe has focus[^\n]*\n/, '\n').replace(/\n\s*(windows open:|one key each:)[^\n]*/g, '').replace(/; read without opening it|; picture: no picture asked for/g, '').slice(0, 2600));

// The app under test never takes the front, so the Mac builds its menu bar once
// and what is dimmed there is stale. The app's own list of commands says what a
// row would read and does what a click on it does, so a menu is answered by
// both: rows from the bar, dimmed or not from the list.
async function ask(tool, args = {}) {
  const r = await send([{ do: 'agentTool', tool, arguments: JSON.stringify({ ...args, ...(front ? { document: front } : {}) }) }]);
  if (r.status !== 'ok') return null;
  const newest = readdirSync(file('out')).filter((f) => f.startsWith('agent-') && f.endsWith(`-${tool}.json`))
    .sort((a, b) => parseInt(b.slice(6), 10) - parseInt(a.slice(6), 10))[0];
  return newest ? readJSON(file('out', newest), null) : null;
}
const listOf = (said, key) => (Array.isArray(said) ? said : (said || {})[key] || []);
const commands = async () => listOf(await ask('list_commands'), 'commands');
// The document in the window being used: the newest, since nothing here goes
// back to an older one. Left unsaid, a command could land in the first.
let front = '';
async function noteTheFront() {
  front = '';
  const ids = listOf(await ask('list_documents'), 'documents').map((d) => String(d.id || '')).filter((id) => /^d\d+$/.test(id));
  front = ids.sort((a, b) => b.slice(1) - a.slice(1))[0] || '';
}

// The command a menu path names, if the list has it: same title, same menu at
// the top. More than one in the same place is nobody's guess to make.
export function commandAt(list, path) {
  const title = path.at(-1);
  const hits = list.filter((c) => c.title === title && (c.menu || '').split(' > ')[0] === path[0]);
  const exact = hits.filter((c) => c.menu === path.slice(0, -1).join(' > '));
  return exact.length === 1 ? exact[0] : hits.length === 1 ? hits[0] : null;
}

async function menu(line, steps) {
  // Undo and Redo are in no list of commands; their keys always answer.
  const again = line.match(/>\s*(Undo|Redo)\s*$/i);
  if (again) return send(stepsFor(again[1].toLowerCase() === 'undo' ? 'key command+z' : 'key command+shift+z'));
  const path = line.trim().slice(4).split('>').map((p) => p.trim()).filter(Boolean);
  const list = await commands();
  if (path.length > 1) {
    const c = commandAt(list, path);
    if (c && !c.ready) return { status: 'failed', said: [], error: `that row is dimmed; it needs ${c.needs || 'something else first'}` };
    if (c && !(c.required || []).length) return send([{ do: 'agentTool', tool: 'run_command', arguments: JSON.stringify({ command: c.name, ...(front ? { document: front } : {}) }) }]);
    const r = await send(steps);
    if (r.status === 'failed' && /dimmed|no menu called/.test(r.error || '')) r.error = 'this row cannot be reached from here. That is a limit of this hand, not a fault in the app: use its key, a button or a right-click instead';
    return r;
  }
  const r = await send(steps);
  const mine = list.filter((c) => (c.menu || '').split(' > ')[0] === path[0]);
  if (r.status === 'failed' && mine.length) return { status: 'ok', said: [`menus: ${path[0]} (rows as the app lists them)\n` + mine.map((c) => `  ${[...c.menu.split(' > ').slice(1), c.title].join(' > ')}${c.ready ? '' : '  (dimmed)'}`).join('\n')] };
  const dimmed = mine.filter((c) => !c.ready).map((c) => c.title);
  if (r.status === 'ok' && dimmed.length) r.said.push(`menus: dimmed just now: ${dimmed.join(', ')}`);
  return r;
}

// `more` turns a line this hand does not know into steps (a longer job's own
// words); `after` runs once each action is done.
export async function useApp({ do: lines, picture: wantsPicture = true }, { more = () => null, after = null } = {}) {
  if (left() <= 0) return [text(clock())];
  const list = (Array.isArray(lines) ? lines : String(lines || '').split('\n')).map((l) => String(l).trim()).filter(Boolean);
  if (list.length > 25) return [text('At most 25 actions at a time. Look at the picture between them.')];
  const out = [], notes = [];
  let trouble = '';
  for (const line of list) {
    nth += 1;
    let steps;
    try { steps = more(line, scale) || stepsFor(line, { repo: REPO, nth, scale }); } catch (e) { trouble = `${e.message}. Nothing after it was done.`; break; }
    if (steps[0]?.do === 'filmStart') rolling = { name: steps[0].name, at: Date.now() };
    let r = steps[0]?.do === 'menus' ? await menu(line, steps) : await send(steps);
    // The canvas runs under the tool bar and the panel; a point covered by
    // one of those is reached by a click on the window itself, which takes
    // the front for a moment and so waits for a person to be away.
    if (r.status === 'failed' && steps.some((s) => s.do === 'click')) {
      const click = { ...steps.find((s) => s.do === 'click'), do: 'windowClick' };
      const away = spawnSync(join(HERE, 'person-at-mac.sh'), ['away', '60']).status === 0;
      const named = (String(r.error || '').match(/The control there is "(.+)"$/) || [])[1];
      // An open dropdown holds every key on the Mac, so it is read and picked
      // from without being opened.
      if (/It opens a menu$/.test(r.error || '')) {
        r = await send([{ do: 'rightClick', at: click.at, space: 'window' }]);
        r.said = [...(r.said || []), `press: that opens a menu. Pick from it with: ${line.replace(/^\s*click/, 'right-click')} > Row Title`];
      } else if (away || !stepsThatNeedTheMac({ steps: [click] }).length) r = await send([click]);
      else if (named) {
        r = await send([{ do: 'press', control: named }]);
        r.said = [...(r.said || []), `press: "${named}" was pressed by name, because somebody is using this Mac`];
      } else r = { status: 'failed', said: [], error: 'that spot is a button or panel, and somebody is using this Mac, so it cannot be clicked by place just now. Use its key, or press "its words"' };
    }
    // A chord no menu row carries just now may still be the window's own.
    if (r.status === 'failed' && steps[0]?.do === 'shortcut') r = await send([{ ...steps[0], do: 'appKey' }]);
    if (r.status === 'ok' && /^(new|open)\b/i.test(line)) await noteTheFront();
    state.actions += 1;
    notes.push(...plain(r.said || []));
    if (/\bhold\b/.test(line) && line.startsWith('drag')) {
      const held = handOver(`held-${nth}`);
      if (held) out.push(text(`Picture ${held.number}: the button still down in "${line}"`), image(held.path));
    }
    if (rolling && steps[0]?.do === 'filmStop') {
      films += 1; state.filmed = films;
      renameFilm(rolling.name, films);
      notes.push(`Film ${films} is ready. film_frames shows it frame by frame.`);
      rolling = null;
    }
    if (r.status === 'gone') { trouble = `"${line}": ${r.error}. If it was not told to quit, that is a crash: write it down with found.`; break; }
    if (r.status !== 'ok') { trouble = `"${line}" could not be done: ${String(r.error || '').slice(0, 700)}. Nothing after it was done.`; break; }
    if (after) await after(line);
  }
  if (wantsPicture !== false) {
    const name = `look-${batch + 1}`;
    const r = await send([{ do: 'wait', seconds: 0.4 }, { do: 'snapshot', name }]);
    const wide = (r.said || []).map((l) => l.match(/\.png (\d+)x\d+ pt/)).find(Boolean);
    if (wide) scale = Number(wide[1]) / WINDOW.width;
    const p = r.status === 'gone' ? null : handOver(name);
    if (p) out.push(text(`Picture ${p.number}: the window now`), image(p.path));
    else out.push(text('No picture could be taken.'));
  }
  save();
  return [text([trouble, ...notes, clock()].filter(Boolean).join('\n')), ...out];
}

function renameFilm(name, number) {
  const from = file('out', `${name}.mp4`);
  if (existsSync(from)) { mkdirSync(file('films'), { recursive: true }); renameSync(from, file('films', `${number}.mp4`)); }
}

// Frames side by side, consecutive unless told to skip, so a frame in which one
// thing has moved and another has not can be seen as one.
function filmFrames({ film = films, from = 0, count = 9, every = 1, region }) {
  const mp4 = file('films', `${film}.mp4`);
  if (!existsSync(mp4)) return [text('There is no such film. use_app "film start", move something, "film stop".')];
  const n = Math.max(1, Math.min(12, Math.round(count))), step = Math.max(1, Math.round(every));
  const total = Number(execFileSync('ffprobe', ['-v', 'error', '-select_streams', 'v', '-count_packets', '-show_entries', 'stream=nb_read_packets', '-of', 'csv=p=0', mp4]).toString().trim()) || 0;
  const cols = Math.min(3, n), cell = 640;
  const crop = Array.isArray(region) && region.length === 4 ? `crop=${region[2]}:${region[3]}:${region[0]}:${region[1]},` : '';
  picture += 1;
  mkdirSync(file('pictures'), { recursive: true });
  const to = file('pictures', `${picture}.jpg`);
  const r = spawnSync('ffmpeg', ['-v', 'error', '-y', '-i', mp4, '-vf',
    `select='gte(n\\,${from})*not(mod(n-${from}\\,${step}))',${crop}scale=${cell}:-2,tile=${cols}x${Math.ceil(n / cols)}:padding=6:color=red`,
    '-frames:v', '1', '-q:v', '4', to]);
  if (r.status !== 0 || !existsSync(to)) return [text(`Those frames could not be read. The film has ${total} frames.`)];
  save();
  return [text(`Picture ${picture}: film ${film}, frames ${from} to ${Math.min(total - 1, from + (n - 1) * step)}${step > 1 ? `, every ${step}` : ''}, left to right then down. It has ${total} frames, 60 a second.\n${clock()}`), image(to)];
}

function found({ what, expected, how, picture: number, kind = 'wrong' }) {
  const path = file('pictures', `${number}.jpg`);
  if (!what || !expected || !how) return [text('Say what is wrong, what you expected, and how to see it again.')];
  if (!existsSync(path)) return [text(`There is no picture ${number}. Name the picture that shows it.`)];
  state.findings.push({ what: String(what).trim(), expected: String(expected).trim(), how: String(how).trim(), picture: Number(number), kind: kind === 'rough' ? 'rough' : 'wrong' });
  save();
  return [text(`Written down (${state.findings.length}). ${clock()}`)];
}

// Each thing the goal names, accounted for. Two early testers stopped at half
// time with good faults in hand and one of the feature's tools never used on
// anything but a fresh shape, so an answer with time left says what was done
// with each part, and the gaps are read back once or twice.
const SKIPPED = /\bnot (tried|tapped|listed|looked|made|checked)\b|\bno (keys?|menus?|separate menu)\b/i;
export function gapsIn(parts, findings = []) {
  if (!Array.isArray(parts) || !parts.length) return ['Name each thing the goal says a person can do, one entry in parts for each.'];
  return parts.flatMap((p) => {
    const name = String(p.part || 'a part').trim();
    return [
      String(p.beside_a_change || '').trim() ? '' : `${name}: not used yet right where an earlier step had changed the thing.`,
      String(p.checked_against || '').trim() ? '' : `${name}: say what you compared the result with, and that it matched on every side.`,
      String(p.choices || '').trim() ? '' : `${name}: say what choices it has while it is in hand, and where the screen shows each.`,
      String(p.looked_in || '').trim() && !SKIPPED.test(p.looked_in) ? '' : `${name}: with it in hand, list the menu it belongs to and tap Option (key option), to find choices the window does not show. Then say in looked_in what turned up.`,
      /hidden/i.test(p.choices || '') && !findings.some((f) => /choice|choose|option|hidden|nowhere|offer|control/i.test(`${f.what} ${f.expected}`))
        ? `${name}: you call a choice hidden. Write it down with found, or say where the screen shows it.` : '',
    ].filter(Boolean);
  });
}

function answer({ verdict, says, worked_on: workedOn = '', moves = '', parts = [] }) {
  const wrong = state.findings.filter((f) => f.kind === 'wrong').length;
  if (!['works', 'sent_back', 'nothing_to_try'].includes(verdict)) return [text('verdict is works, sent_back or nothing_to_try')];
  if (verdict === 'sent_back' && !wrong) return [text('Sending it back needs at least one fault written down with found, kind wrong.')];
  if (verdict === 'works' && wrong) return [text('You wrote down something wrong, so the verdict is sent_back.')];
  if (verdict !== 'nothing_to_try' && !String(workedOn).trim() && left() > 60) return [text('Say what already worked on thing you tried it on (worked_on). If you only tried a fresh one, go and do that first.')];
  if (verdict === 'works' && !films && !String(moves).trim() && !refusedWithoutFilm && left() > 90) {
    refusedWithoutFilm = true;
    return [text('Nothing was filmed. If anything moves when this is used, film it and step through the frames first. If nothing does, answer again and say so in moves.')];
  }
  const gaps = verdict === 'nothing_to_try' ? [] : gapsIn(parts, state.findings);
  if (gaps.length && askedForParts < 3 && left() > MINUTES * 60 * 0.2) {
    askedForParts += 1;
    return [text(`Not yet: ${clock()} Do these first, then answer.\n${gaps.slice(0, 14).join('\n')}`)];
  }
  state.answer = { verdict, says: String(says || '').trim(), workedOn: String(workedOn).trim(), moves: String(moves).trim(), filmed: films, parts: Array.isArray(parts) ? parts : [] };
  save();
  return [text('Thank you. You are finished: stop here.')];
}

const TOOLS = [
  { name: 'use_app', description: `Use the app with a pointer and keys, then get a picture of its window. The window is ${WINDOW.width} by ${WINDOW.height}; places are counted from its top left corner and match the picture's pixels.\n${ACTIONS}`,
    inputSchema: { type: 'object', properties: { do: { type: 'array', items: { type: 'string' }, description: 'The actions, in order' }, picture: { type: 'boolean', description: 'false to skip the picture' } }, required: ['do'] } },
  { name: 'film_frames', description: 'Look at a film frame by frame, side by side. 60 frames are one second. Give a region to see a small part large.',
    inputSchema: { type: 'object', properties: { film: { type: 'number' }, from: { type: 'number', description: 'first frame' }, count: { type: 'number', description: 'up to 12' }, every: { type: 'number', description: '1 for consecutive frames' }, region: { type: 'array', items: { type: 'number' }, description: '[x, y, width, height] in window places' } } } },
  { name: 'found', description: 'Write down one fault as you find it. It is kept even if you run out of time. kind wrong: a person would be stopped, misled or annoyed, so it must be fixed. kind rough: worth knowing, not worth sending back.',
    inputSchema: { type: 'object', properties: { what: { type: 'string', description: 'What is wrong, one or two plain sentences' }, expected: { type: 'string', description: 'What a person would expect instead' }, how: { type: 'string', description: 'The steps that show it, short' }, picture: { type: 'number', description: 'The number of the picture that shows it' }, kind: { type: 'string', enum: ['wrong', 'rough'] } }, required: ['what', 'expected', 'how', 'picture', 'kind'] } },
  { name: 'answer', description: 'Your verdict, once, at the end.',
    inputSchema: { type: 'object', properties: { verdict: { type: 'string', enum: ['works', 'sent_back', 'nothing_to_try'] }, says: { type: 'string', description: 'One plain sentence a person reads' }, worked_on: { type: 'string', description: 'The already worked on thing you tried it on' }, moves: { type: 'string', description: 'What you filmed and saw, or that nothing in this moves' },
      parts: { type: 'array', description: 'One entry for each thing the goal says a person can do', items: { type: 'object', properties: {
        part: { type: 'string', description: 'The thing, in two or three words' },
        beside_a_change: { type: 'string', description: 'What you used it on, right where an earlier step had changed it' },
        checked_against: { type: 'string', description: 'What on the screen you compared the result with, and on which sides' },
        looked_in: { type: 'string', description: 'The menu you listed and the keys you tried with it in hand, to find choices the window does not show, and what turned up' },
        choices: { type: 'string', description: 'Every way it can come out differently, and where the screen shows that choice while it is in hand. Say none if there are none, and hidden if it takes a key or a menu to know' } },
        required: ['part', 'beside_a_change', 'checked_against', 'looked_in', 'choices'] } } }, required: ['verdict', 'says', 'parts'] } },
];

async function call(name, args) {
  if (state.answer) return [text('You have already answered. Stop here.')];
  if (name === 'use_app') return useApp(args);
  if (name === 'film_frames') return filmFrames(args);
  if (name === 'found') return found(args);
  if (name === 'answer') return answer(args);
  throw new Error(`no tool ${name}`);
}

// ---- the tool server --------------------------------------------------------
export function serve(tools, call) {
  // Batches already in the folder are the launcher's own check that the app answers.
  mkdirSync(file('live'), { recursive: true });
  batch = readdirSync(file('live')).filter((f) => /^\d+\.json$/.test(f)).length;
  const reply = (id, body) => process.stdout.write(JSON.stringify({ jsonrpc: '2.0', id, ...body }) + '\n');
  let queue = Promise.resolve();
  createInterface({ input: process.stdin }).on('line', (line) => {
    let m; try { m = JSON.parse(line); } catch { return; }
    if (m.id === undefined) return;
    if (m.method === 'initialize') return reply(m.id, { result: { protocolVersion: m.params?.protocolVersion || '2025-06-18', capabilities: { tools: {} }, serverInfo: { name: 'app', version: '1' } } });
    if (m.method === 'tools/list') return reply(m.id, { result: { tools } });
    if (m.method === 'ping') return reply(m.id, { result: {} });
    if (m.method !== 'tools/call') return reply(m.id, { error: { code: -32601, message: 'no such method' } });
    // One hand: calls sent side by side are done one after another.
    queue = queue.then(async () => {
      try { reply(m.id, { result: { content: await call(m.params.name, m.params.arguments || {}) } }); }
      catch (e) { reply(m.id, { result: { content: [text(`That did not work: ${e.message}`)], isError: true } }); }
    });
  });
}

if (import.meta.url === `file://${process.argv[1]}`) serve(TOOLS, call);

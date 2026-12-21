#!/usr/bin/env node
// A blind judge for real materials: is the render taken for a photograph?
// (queue task natural-materials-glass-metal-plastic-wood-velve)
//
//   node Scripts/material-judge.mjs <renders dir> <out dir> [--trials 5] [--only gold,copper] [--jobs 6]
//
// <renders dir> holds <material>.png, the material balls at export quality:
//   PHOTONZ_LIGHT_DUMP=<dir> PHOTONZ_LIGHT_ENV=studio PHOTONZ_LIGHT_Q=still \
//     Scripts/test.sh --filter "LightTransportDumpTests/materials"
// writes them to <dir>/materials/ (PHOTONZ_LIGHT_ENV puts the balls inside a
// room, studio, overcast, sunset or window; PHOTONZ_LIGHT_Q=still traces a
// finished still's samples, export a video frame's).
//
// The photographs are found at task time and only LINKED here
// (Scripts/material-judge/photos.json: the Commons page, its licence and
// author): they are fetched into ~/Library/Caches/Photonz Material Judge and
// never stored in the repo.
//
// Each trial makes a pair, the render and the photograph cut the same way
// (a centred square, a tight square on the subject, mirrored or not), both
// scaled to 512 px and saved as JPEG at the same quality so neither file
// gives itself away, dealt out as A and B at random. A NEW `claude -p`
// session with nothing but Read says which is the real photograph. Writes
// <out>/judge.json (every trial, the answer, the reason) and
// <out>/table.md (per material: how often the judge was right; at or under
// 70 percent means the render passed for a photograph about as often as not).
//
// Surfaces (queue task materials-go-on-any-part-of-a-model-and-lie-on-i):
//   node Scripts/material-judge.mjs <renders dir> <out dir> --photos Scripts/material-judge/surfaces.json
// judges close renders of a surface (a floor, a worktop, a wall) against a
// photograph of one. Each entry there says what the pair shows ("words") and
// may crop the photograph to the surface ("crop": [x, y, w, h], fractions);
// the render's subject is its middle. Its photographs are fetched into the
// gitignored queue/reels/private/material-judge/<set>/. surfaces.json holds
// surfaces as people photograph them, some at an angle;
// surfaces-front-on.json holds ten seen square on, as a photo laid as a
// material is, so a pair differs in the surface and not in the view. `--half left|right`
// cuts each photograph to that half: the other half can then be laid as a
// photo material and judged against a part of the surface it never showed.
//
// The judge is part of the ruler. On 2026-12-21 the `claude` command updated
// itself between two rounds and the same ten pictures of a wall went from 80%
// found to 0%, with nothing changed in them. So the model is pinned (--model),
// judge.json records the version that answered, and a round is only compared
// with one the same version judged: --claude <path> names an older one
// (~/.local/share/claude/versions/), and after an update score an old folder
// of renders again before believing a new number.
import fs from 'fs';
import os from 'os';
import path from 'path';
import { execFileSync, spawn } from 'child_process';

const args = process.argv.slice(2);
const flag = (name, dflt) => { const i = args.indexOf(name); return i < 0 ? dflt : args.splice(i, 2)[1]; };
const trials = +flag('--trials', 5);
const jobs = +flag('--jobs', 6);
const only = flag('--only', '');
const photosFile = flag('--photos', '');
const half = flag('--half', '');
const judge = flag('--claude', 'claude');
const model = flag('--model', 'claude-opus-5-5');
const judgedBy = { version: execFileSync(judge, ['--version']).toString().trim(), model };
const [rendersDir, outDir] = args;
if (!rendersDir || !outDir) { console.error('usage: material-judge.mjs <renders dir> <out dir> [--trials 5] [--only a,b] [--jobs 6]'); process.exit(2); }
const here = path.dirname(new URL(import.meta.url).pathname);
const surfaces = !!photosFile;
const photos = JSON.parse(fs.readFileSync(photosFile || path.join(here, 'material-judge', 'photos.json'), 'utf8'));
const cache = surfaces
  ? path.join(here, '..', 'queue', 'reels', 'private', 'material-judge', path.basename(photosFile, '.json'))
  : path.join(os.homedir(), 'Library', 'Caches', 'Photonz Material Judge');
fs.mkdirSync(cache, { recursive: true });
fs.mkdirSync(outDir, { recursive: true });
const pairs = path.join(outDir, 'pairs');
fs.mkdirSync(pairs, { recursive: true });

const titles = {
  'clear-glass': 'clear glass', 'frosted-glass': 'frosted glass', 'polished-steel': 'polished steel',
  'brushed-aluminum': 'brushed aluminum', 'anodized-aluminum': 'anodized aluminum', gold: 'gold', copper: 'copper',
  'glossy-plastic': 'glossy plastic', 'soft-touch-plastic': 'soft-touch plastic', 'varnished-wood': 'varnished wood',
  'raw-wood': 'raw wood', velvet: 'velvet', fabric: 'fabric', ceramic: 'ceramic', rubber: 'rubber', paper: 'paper',
};

function size(file) {
  const out = execFileSync('ffprobe', ['-v', 'error', '-select_streams', 'v:0', '-show_entries', 'stream=width,height', '-of', 'csv=p=0', file]).toString().trim();
  const [w, h] = out.split(',').map(Number);
  return { w, h };
}

// The render's subject: the big ball of the material balls, about a quarter
// across and half down (LitStudio.materialBalls). A photograph's: its middle.
function cut(file, kind, mirror, subject, out) {
  const { w, h } = size(file);
  const side = Math.floor(Math.min(w, h) * (kind === 'tight' ? 0.55 : kind === 'mid' ? 0.8 : 1));
  const cx = subject ? subject.x * w : w / 2, cy = subject ? subject.y * h : h / 2;
  const x = Math.max(0, Math.min(w - side, Math.round(cx - side / 2)));
  const y = Math.max(0, Math.min(h - side, Math.round(cy - side / 2)));
  const vf = `crop=${side}:${side}:${x}:${y},scale=512:512${mirror ? ',hflip' : ''}`;
  execFileSync('ffmpeg', ['-loglevel', 'error', '-y', '-i', file, '-vf', vf, '-map_metadata', '-1', '-q:v', '4', out]);
}

const kinds = [['whole', false], ['whole', true], ['tight', false], ['tight', true], ['mid', false], ['mid', true]];
const work = [];
for (const [material, photo] of Object.entries(photos)) {
  if (only && !only.split(',').includes(material)) continue;
  const render = path.join(rendersDir, `${material}.png`);
  if (!fs.existsSync(render)) { console.error(`no render for ${material} at ${render}`); continue; }
  const local = path.join(cache, `${material}.jpg`);
  if (!fs.existsSync(local)) {
    const get = url => execFileSync('curl', ['-sfL', '-A', 'material-eval/1.0 (research script)', '-o', local, url]);
    try {
      // A set can ask for its photographs at more than the usual 1280 px
      // ("px"): the original, scaled down to that.
      if (photo.px) {
        get(photo.page.replace('/wiki/File:', '/wiki/Special:FilePath/'));
        const whole = local + '.whole.jpg';
        fs.renameSync(local, whole);
        execFileSync('ffmpeg', ['-loglevel', 'error', '-y', '-i', whole, '-vf', `scale='min(iw,${photo.px})':-2:flags=lanczos`, '-q:v', '2', local]);
        fs.rmSync(whole);
      } else get(photo.thumb.replace(/\/\d+px-/, '/1280px-'));
    } catch { get(photo.thumb); }
    if (photo.crop) {
      const [x, y, w, h] = photo.crop;
      const tmp = local + '.crop.jpg';
      execFileSync('ffmpeg', ['-loglevel', 'error', '-y', '-i', local, '-vf', `crop=iw*${w}:ih*${h}:iw*${x}:ih*${y}`, '-q:v', '2', tmp]);
      fs.renameSync(tmp, local);
    }
  }
  let reference = local;
  if (half) {
    reference = path.join(outDir, `${material}-${half}-half.jpg`);
    execFileSync('ffmpeg', ['-loglevel', 'error', '-y', '-i', local, '-vf', `crop=iw/2:ih:${half === 'right' ? 'iw/2' : '0'}:0`, '-q:v', '2', reference]);
  }
  for (let t = 0; t < trials; t++) {
    const [kind, mirror] = kinds[t % kinds.length];
    const renderFirst = Math.random() < 0.5;
    const id = `${material}-${t}`;
    const a = path.join(pairs, `${id}-A.jpg`), b = path.join(pairs, `${id}-B.jpg`);
    const subject = surfaces ? null : kind === 'whole' ? { x: 0.42, y: 0.5 } : { x: 0.27, y: 0.47 };
    cut(render, kind, mirror, subject, renderFirst ? a : b);
    cut(reference, kind, mirror, null, renderFirst ? b : a);
    work.push({ id, material, kind, mirror, real: renderFirst ? 'B' : 'A', a, b });
  }
}

function ask(item) {
  const shows = photos[item.material].words ?? `something made of ${titles[item.material] ?? item.material}`;
  const prompt = `Two pictures, A and B, both show ${shows}. One is a real photograph of a real object. The other is a computer rendering. Read both images (A: ${item.a}, B: ${item.b}), look closely at how the surface takes the light, its reflections, its texture and its edges, and say which one is the real photograph. Answer with ONLY a JSON object, no prose around it: {"real": "A" or "B", "sure": a number from 0.5 to 1, "why": "one short sentence"}.`;
  return new Promise(resolve => {
    const child = spawn('perl', ['-e', 'alarm shift; exec @ARGV', '240', judge, '-p', prompt, '--model', model, '--strict-mcp-config', '--mcp-config', '{"mcpServers":{}}',
      '--allowedTools', 'Read', '--disallowedTools', 'Skill', 'Bash', 'Write', 'Edit', 'Agent', 'WebFetch', 'WebSearch',
      '--add-dir', pairs, '--output-format', 'json'], { cwd: pairs, stdio: ['ignore', 'pipe', 'pipe'] });
    let out = '';
    child.stdout.on('data', d => { out += d; });
    child.on('close', () => {
      try {
        const text = JSON.parse(out).result ?? '';
        const answer = JSON.parse(text.slice(text.indexOf('{'), text.lastIndexOf('}') + 1));
        resolve({ ...item, said: answer.real, sure: answer.sure, why: answer.why, right: answer.real === item.real });
      } catch { resolve({ ...item, said: null, right: null, error: out.slice(0, 300) }); }
    });
  });
}

const results = [];
let next = 0;
async function lane() { while (next < work.length) { const item = work[next++]; const r = await ask(item); results.push(r); process.stderr.write(`${r.id} ${r.kind}${r.mirror ? ' mirrored' : ''}: ${r.right === null ? 'no answer' : r.right ? 'right' : 'fooled'}\n`); } }
await Promise.all(Array.from({ length: Math.max(1, jobs) }, lane));
results.sort((x, y) => x.id.localeCompare(y.id, undefined, { numeric: true }));

const byMaterial = {};
for (const r of results) {
  const m = (byMaterial[r.material] ??= { right: 0, answered: 0 });
  if (r.right !== null) { m.answered++; if (r.right) m.right++; }
}
const rows = Object.entries(byMaterial).map(([m, s]) => ({ material: m, ...s, percent: s.answered ? Math.round(100 * s.right / s.answered) : null }));
const passed = rows.filter(r => r.percent !== null && r.percent <= 70).length;
fs.writeFileSync(path.join(outDir, 'judge.json'), JSON.stringify({ judgedBy, trials, rows, passed, of: rows.length, results }, null, 1) + '\n');
const table = ['| Material | Judge right | Trials | Passes (70% or under) |', '| --- | --- | --- | --- |',
  ...rows.map(r => `| ${r.material} | ${r.percent ?? '-'}% | ${r.right}/${r.answered} | ${r.percent !== null && r.percent <= 70 ? 'yes' : 'no'} |`),
  '', `${passed} of ${rows.length} materials pass.`, `Judged by ${judgedBy.model}, ${judgedBy.version}.`].join('\n');
fs.writeFileSync(path.join(outDir, 'table.md'), table + '\n');
console.log(table);

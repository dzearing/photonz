// Measures what one model-eval session built (Scripts/model-eval.sh runs it).
//
//   node Scripts/model-eval/measure.mjs <brief id> <brief out dir> <seconds> <exit>
//       reads <dir>/transcript.jsonl, measures the model from model_solid's own
//       answers, renders each part from the front, top, right and an iso view
//       through the probe, and writes <dir>/score.json
//   node Scripts/model-eval/measure.mjs --summary <run dir>
//       folds every brief's score.json into <run dir>/summary.json
//   node Scripts/model-eval/measure.mjs --nouns <skill folder>
//       greps the skill (and the probe's tool list) for every brief's nouns:
//       none may appear, so no brief is keyed into what an agent reads
import fs from 'node:fs';
import path from 'node:path';
import { briefs, overall } from './briefs.mjs';
import { connect } from './mcp-client.mjs';

const [mode, ...rest] = process.argv.slice(2);

function readTranscript(file) {
  const lines = fs.existsSync(file) ? fs.readFileSync(file, 'utf8').split('\n').filter(Boolean) : [];
  const uses = new Map();
  const results = [];
  let result = null;
  for (const l of lines) {
    let m; try { m = JSON.parse(l); } catch { continue; }
    if (m.type === 'assistant') for (const part of m.message?.content || []) {
      if (part.type === 'tool_use') uses.set(part.id, { name: part.name, input: part.input || {} });
    }
    if (m.type === 'user') for (const part of m.message?.content || []) {
      if (part.type !== 'tool_result') continue;
      const text = Array.isArray(part.content) ? part.content.map(c => c.text || '').join('\n') : String(part.content ?? '');
      results.push({ use: uses.get(part.tool_use_id), text, error: !!part.is_error });
    }
    if (m.type === 'result') result = m;
  }
  return { uses: [...uses.values()], results, result };
}

const parseJSON = t => { try { return JSON.parse(t); } catch { return null; } };

async function measureOne(id, dir, seconds, exit) {
  const brief = briefs.find(b => b.id === id);
  const { uses, results, result } = readTranscript(path.join(dir, 'transcript.jsonl'));
  const photonz = uses.filter(u => u.name.startsWith('mcp__photonz__'));
  const short = u => u.name.replace(/^mcp__photonz__/, '') + (u.input?.command ? ' ' + u.input.command : '');
  const calls = {};
  for (const u of photonz) calls[short(u)] = (calls[short(u)] || 0) + 1;
  const refusals = results.filter(r => r.error && r.use?.name?.startsWith('mcp__photonz__'))
    .map(r => `${short(r.use)}: ${r.text.slice(0, 240)}`);
  const read = [...new Set(uses.filter(u => u.name === 'Read').map(u => path.basename(u.input.file_path || '')))];

  // The last answer model_solid gave for each layer it made or changed.
  const last = new Map();
  const documents = new Set();
  for (const r of results) {
    if (r.error || !r.use) continue;
    const name = r.use.name.replace(/^mcp__photonz__/, '');
    if (r.use.input?.document) documents.add(r.use.input.document);
    if (name === 'new_picture' || name === 'new_video') {
      const a = parseJSON(r.text);
      const doc = a?.document || a?.id;
      if (doc) documents.add(doc);
    }
    if (name !== 'model_solid') continue;
    const a = parseJSON(r.text);
    if (!a?.layer || !a.body) continue;
    const kept = last.get(a.layer) || { partBodies: new Map() };
    // A model built from parts answers with the worked part's body and the
    // list of every part (where each stands now): keep both.
    if (a.part) kept.partBodies.set(a.part, a.body);
    last.set(a.layer, { ...kept, layer: a.layer, name: a.name, body: a.part ? kept.body : a.body,
                        list: a.parts || null, document: r.use.input?.document });
  }

  // One entry per thing measured: a layer's loose body, and each shown part
  // where it stands (its own last body when it has not moved since, else
  // its bounds and volume from the parts list, and what its sculpts last
  // said about their skin, which a move does not change).
  const near = (b, c) => b && c && [0, 1, 2].every(i => Math.abs(b.min[i] - c.min[i]) < 1e-6 && Math.abs(b.max[i] - c.max[i]) < 1e-6);
  const measuredParts = layers => layers.flatMap(l => {
    if (!l.list) return [l];
    const out = l.body && (l.body.faces || []).length ? [l] : [];
    for (const p of l.list) {
      if (p.hidden || !p.bounds) continue;
      const own = l.partBodies.get(p.name);
      out.push({ layer: l.layer, name: `${l.name}/${p.name}`, component: p.component, group: p.group, plant: p.plant, lamp: p.lamp,
                 body: near(own?.bounds, p.bounds) ? own : { bounds: p.bounds, volume: p.volume, faces: [], sculpts: own?.sculpts } });
    }
    return out;
  });

  let parts = [...last.values()];
  const renders = [];
  let mcp = null;
  try {
    mcp = await connect();
    // Only layers still in the document count: an undo can take one away.
    const docs = [...new Set(parts.map(p => p.document).filter(Boolean))];
    if (docs.length) {
      const texts = await Promise.all(docs.map(d => mcp.call('read_document', { document: d }).then(a => a.text)));
      const all = texts.join('\n');
      parts = parts.filter(p => all.includes(p.layer));
    }
    // A shell Extract lifts off is a part the agent may never work in, so no
    // answer says what it is made of: ask. Clearing its mask changes no
    // shape; a part with no sculpt refuses, and is measured by its bounds.
    for (const p of parts) for (const one of p.list || []) {
      if (one.hidden || p.partBodies.has(one.name)) continue;
      const args = p.document ? { document: p.document } : {};
      const told = await mcp.call('model_solid', { ...args, layer: p.layer, part: one.name, steps: [{ mask: 'clear' }] });
      const a = told.error ? null : parseJSON(told.text);
      if (a?.body) p.partBodies.set(one.name, a.body);
    }
    // Four views of each part, turned on the canvas (front, top, right, iso).
    const views = [['front', 0, 0], ['top', -90, 0], ['right', 0, -90], ['iso', -30, -40]];
    for (const [i, p] of parts.entries()) {
      for (const [view, tip, swing] of views) {
        const args = p.document ? { document: p.document } : {};
        const turned = await mcp.call('set_layer', { ...args, layer: p.layer, tip, swing });
        if (turned.error) { renders.push({ part: p.name, view, error: turned.text.slice(0, 200) }); continue; }
        const shot = await mcp.call('render_picture', { ...args, layer: p.layer, maxSize: 900 });
        const file = `${i + 1}-${view}.png`;
        if (shot.images[0]) { fs.writeFileSync(path.join(dir, file), Buffer.from(shot.images[0], 'base64')); renders.push({ part: p.name, view, file }); }
        else renders.push({ part: p.name, view, error: shot.text.slice(0, 200) });
      }
      const args = p.document ? { document: p.document } : {};
      await mcp.call('set_layer', { ...args, layer: p.layer, tip: 0, swing: 0 });
    }
  } catch (e) {
    renders.push({ error: String(e.message || e) });
  } finally { mcp?.close(); }

  let measured = { error: null, checks: [{ name: 'built a modelled solid', pass: false, detail: 'no model_solid answer survived' }] };
  const pieces = measuredParts(parts);
  if (pieces.length) {
    // What key_part answered, for a brief that animates parts.
    const keyed = results.filter(r => !r.error && r.use?.name === 'mcp__photonz__key_part')
      .map(r => ({ input: r.use.input, answer: parseJSON(r.text) })).filter(k => k.answer);
    // ...and what key_shape answered, for one that animates a shape value.
    const shaped = results.filter(r => !r.error && r.use?.name === 'mcp__photonz__key_shape')
      .map(r => ({ input: r.use.input, answer: parseJSON(r.text) })).filter(k => k.answer);
    // ...and what set_model was asked, for one that dresses the model in a
    // material and its pattern.
    const dressed = results.filter(r => !r.error && r.use?.name === 'mcp__photonz__set_model' && !/^error/i.test(r.text || ''))
      .map(r => ({ input: r.use.input, answer: r.text }));
    // ...and every call that went through, by its tool's own name.
    const calls = results.filter(r => !r.error && r.use?.name?.startsWith('mcp__photonz__') && !/^error/i.test(r.text || ''))
      .map(r => ({ tool: r.use.name.slice('mcp__photonz__'.length), input: r.use.input }));
    measured = brief.measure(pieces, { keyed, shaped, dressed, calls });
    measured.checks.unshift({ name: 'built a modelled solid', pass: true, detail: `${pieces.length} part(s): ${pieces.map(p => p.name).join(', ')}` });
  }
  const score = {
    brief: id, ask: brief.ask,
    built: parts.length > 0,
    pass: measured.checks.every(c => c.pass),
    sizeError: measured.error == null ? null : Number(measured.error.toFixed(4)),
    checks: measured.checks,
    bounds: pieces.length ? overall(pieces).extent.map(v => Number(v.toFixed(4))) : null,
    photonzCalls: photonz.length,
    modelSolidCalls: calls.model_solid || 0,
    calls, refusals, skillFilesRead: read,
    seconds: Number(seconds), exit: Number(exit), timedOut: Number(exit) === 142,
    costUSD: result?.total_cost_usd ?? null, turns: result?.num_turns ?? null,
    renders,
    finalWords: (result?.result || '').slice(-800),
  };
  fs.writeFileSync(path.join(dir, 'score.json'), JSON.stringify(score, null, 2) + '\n');
  const line = `${id.padEnd(16)} ${score.pass ? 'PASS' : score.built ? 'FAIL' : 'NONE'}  size error ${score.sizeError == null ? '-' : (score.sizeError * 100).toFixed(1) + '%'}  calls ${score.photonzCalls} (model_solid ${score.modelSolidCalls}, refused ${refusals.length})  ${score.seconds}s`;
  console.log(line);
  for (const c of score.checks) console.log(`    ${c.pass ? 'ok ' : 'NO '} ${c.name}: ${c.detail}`);
}

function summary(runDir) {
  const rows = [];
  for (const b of briefs) {
    const f = path.join(runDir, b.id, 'score.json');
    if (!fs.existsSync(f)) continue;
    const s = JSON.parse(fs.readFileSync(f, 'utf8'));
    rows.push({ brief: b.id, built: s.built, pass: s.pass, sizeError: s.sizeError, calls: s.photonzCalls,
                refused: s.refusals.length, seconds: s.seconds, costUSD: s.costUSD,
                failed: s.checks.filter(c => !c.pass).map(c => c.name) });
  }
  const errs = rows.filter(r => r.sizeError != null).map(r => r.sizeError);
  const out = {
    briefs: rows.length, passed: rows.filter(r => r.pass).length, built: rows.filter(r => r.built).length,
    medianSizeError: errs.length ? [...errs].sort((a, b) => a - b)[Math.floor(errs.length / 2)] : null,
    totalCalls: rows.reduce((s, r) => s + r.calls, 0),
    totalCostUSD: Number(rows.reduce((s, r) => s + (r.costUSD || 0), 0).toFixed(2)),
    rows,
  };
  fs.writeFileSync(path.join(runDir, 'summary.json'), JSON.stringify(out, null, 2) + '\n');
  console.log(JSON.stringify(out, null, 2));
}

async function nouns(skillFolder) {
  const files = [path.join(skillFolder, 'SKILL.md'),
    ...fs.readdirSync(path.join(skillFolder, 'recipes')).filter(f => f.endsWith('.md')).map(f => path.join(skillFolder, 'recipes', f))];
  const texts = files.map(f => ({ file: path.relative(skillFolder, f), text: fs.readFileSync(f, 'utf8').toLowerCase() }));
  let tools = '';
  try { const mcp = await connect(); await mcp.call('list_documents', {}); tools = JSON.stringify(await mcp.list()).toLowerCase(); mcp.close(); } catch {}
  const hits = [];
  for (const b of briefs) for (const n of b.nouns) {
    const re = new RegExp(`\\b${n}`, 'g');
    for (const t of texts) { const c = (t.text.match(re) || []).length; if (c) hits.push(`${b.id}: "${n}" x${c} in ${t.file}`); }
    const c = (tools.match(re) || []).length;
    if (c) hits.push(`${b.id}: "${n}" x${c} in the tool list`);
  }
  console.log(hits.length ? hits.join('\n') : 'No brief noun appears in the skill or the tool list.');
  process.exitCode = hits.length ? 1 : 0;
}

if (mode === '--summary') summary(rest[0]);
else if (mode === '--nouns') await nouns(rest[0]);
else await measureOne(mode, ...rest);

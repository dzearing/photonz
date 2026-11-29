#!/usr/bin/env node
// Formats a claude stream-json event stream into a readable live feed for the
// go-loop window: one line per tool action, assistant prose as prose. The raw
// JSON is NOT preserved here; go-loop tees this formatted output to loop.log.
import { createInterface } from 'node:readline';
import { appendFileSync, statSync, renameSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

// The dashboard's running card reads what the runner said and did, with the
// time of each, from this feed (queue/runner-feed.jsonl, gitignored): one JSON
// line per prose line or tool call. loop.log carries no times, so without it
// the card could not say how long a step took or when the runner last spoke
// (the user, 2026-11-29). Rotated at 4 MB; never allowed to break the pipe.
const FEED = join(process.env.PHOTONZ_QUEUE_DIR || join(dirname(fileURLToPath(import.meta.url)), '..'), 'runner-feed.jsonl');
function feed(ev) {
  try {
    try { if (statSync(FEED).size > 4e6) renameSync(FEED, FEED + '.1'); } catch {}
    appendFileSync(FEED, JSON.stringify({ t: new Date().toISOString(), ...ev }) + '\n');
  } catch {}
}

const dim = (s) => `\x1b[2m${s}\x1b[0m`;
const bold = (s) => `\x1b[1m${s}\x1b[0m`;
const cyan = (s) => `\x1b[36m${s}\x1b[0m`;
const clip = (s, n = 110) => {
  s = String(s || '').replace(/\s+/g, ' ').trim();
  return s.length > n ? s.slice(0, n - 1) + '…' : s;
};

// one-line summary of a tool call's most telling input.
// The ▸ is load-bearing beyond decoration: queue-lib.mjs reads it as proof the
// runner got to work, and so refuses to mistake a tool call that quotes "spend
// limit" for the CLI refusing to run. Change the marker there too.
function toolLine(name, input = {}) {
  const pick = input.command || input.file_path || input.path || input.pattern || input.url
    || input.prompt || input.description || input.query || '';
  return `  ${cyan('▸ ' + name)}  ${dim(clip(pick))}`;
}

const rl = createInterface({ input: process.stdin, terminal: false });
rl.on('line', (line) => {
  let ev;
  try { ev = JSON.parse(line); } catch { return; }
  try {
    if (ev.type === 'assistant') {
      for (const c of ev.message?.content || []) {
        if (c.type === 'tool_use') {
          console.log(toolLine(c.name, c.input));
          const i = c.input || {};
          feed({ kind: 'tool', name: c.name, detail: clip(i.command || i.file_path || i.path || i.pattern || i.url || i.description || i.prompt || i.query || '', 300) });
        } else if (c.type === 'text' && c.text?.trim()) {
          console.log(clip(c.text, 400));
          feed({ kind: 'say', text: clip(c.text, 1200) });
        }
      }
    } else if (ev.type === 'result') {
      feed({ kind: 'end', text: ev.subtype || 'ok' });
      console.log(bold(`■ runner finished (${ev.subtype || 'ok'})`) + (ev.result ? '\n' + clip(ev.result, 600) : ''));
    } else if (ev.type === 'system' && ev.subtype === 'init') {
      console.log(dim(`session ${clip(ev.session_id, 12)} started`));
      feed({ kind: 'start', session: ev.session_id });
    }
  } catch { /* never let formatting kill the pipe */ }
});
